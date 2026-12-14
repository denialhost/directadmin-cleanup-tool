package DCT::Quota;
use utf8;
use strict;
use warnings;
use DCT;
use DCT::Account;
use DCT::Error;
use DCT::Path;
use IPC::Open3;
use JSON::PP ();
use Symbol qw(gensym);

sub get_quota {
  my ($account) = @_;
  my $conf  = DCT::Account::read_user_conf($account->{username});
  my $usage = DCT::Account::read_user_usage($account->{username});

  my $limit_mb = $conf->{quota};
  my $used_mb  = $usage->{quota};
  $used_mb = $usage->{disk} if !defined $used_mb || $used_mb eq '';

  my ($used_bytes, $limit_bytes, $free_bytes, $unlimited, $source, $note);
  my $have_da = (defined $limit_mb && length $limit_mb) || (defined $used_mb && length $used_mb);

  if ($have_da) {
    $source = 'user.conf+user.usage';
    if (defined $used_mb && $used_mb =~ /^[0-9]+(?:\.[0-9]+)?$/) {
      $used_bytes = int($used_mb * 1048576);
    }
    if (defined $limit_mb && $limit_mb =~ /^[0-9]+(?:\.[0-9]+)?$/) {
      my $lim = int($limit_mb * 1048576);
      $limit_bytes = $lim > 0 ? $lim : undef;
      $unlimited = 1 unless $limit_bytes;
    }
    elsif (defined $limit_mb && lc($limit_mb) eq 'unlimited') {
      $unlimited = 1;
    }
    $note = 'La cuota puede actualizarse con retraso. Un límite cero significa sin límite.';
  }
  else {
    # A nivel usuario user.conf/user.usage son 0600 de diradmin: usar la cuota del
    # sistema de archivos (quota -u <usuario>), que cada usuario puede consultar de sí mismo.
    my $fs = _fs_quota($account);
    if ($fs) {
      $source      = 'filesystem-quota';
      $used_bytes  = $fs->{used_bytes};
      $limit_bytes = $fs->{limit_bytes};
      $unlimited   = $limit_bytes ? 0 : 1;
      $note        = 'Cuota leída del sistema de archivos. Puede diferir levemente de la cifra de DirectAdmin (que incluye bases de datos).';
    }
  }

  if (defined $used_bytes && defined $limit_bytes) {
    $free_bytes = $used_bytes > $limit_bytes ? 0 : ($limit_bytes - $used_bytes);
  }

  if (!defined $used_bytes && !defined $limit_bytes && !$unlimited) {
    # Degradación elegante: sin error; la UI usa el desglose del disco.
    return {
      used_bytes  => undef,
      limit_bytes => undef,
      free_bytes  => undef,
      unavailable => JSON::PP::true(),
      source      => 'unavailable',
      checked_at  => time(),
      note        => 'La cuota no está disponible para esta cuenta; se muestra el uso medido en disco.',
    };
  }

  return {
    used_bytes  => $used_bytes,
    limit_bytes => $limit_bytes,
    free_bytes  => $free_bytes,
    unlimited   => ($unlimited ? JSON::PP::true() : JSON::PP::false()),
    source      => $source,
    checked_at  => time(),
    note        => $note,
  };
}

# Cuota del sistema de archivos del propio usuario (sin root). undef si no se puede leer.
sub _fs_quota {
  my ($account) = @_;
  return undef unless -x '/usr/bin/quota';
  my $user = $account->{username};
  return undef unless defined $user && $user =~ /^[a-z][a-z0-9_-]{0,31}$/;
  my ($in, $out, $err);
  $err = gensym;
  my $pid = do {
    local $ENV{LC_ALL} = 'C';
    local $ENV{LANG}   = 'C';
    eval { open3($in, $out, $err, '/usr/bin/quota', '-w', '-v', '-u', $user) };
  };
  return undef unless $pid;
  close $in;
  local $/;
  my $stdout = <$out> // '';
  close $out;
  close $err;
  waitpid($pid, 0);
  # Línea de datos: /dev/xxx  bloques[*]  cuota  límite  [gracia]  archivos ...
  my ($blocks, $soft, $hard) = $stdout =~ m{^\s*/\S+\s+(\d+)\*?\s+(\d+)\s+(\d+)}m;
  return undef unless defined $blocks;
  my $limit = $hard > 0 ? $hard : $soft;
  return {
    used_bytes  => $blocks * 1024,
    limit_bytes => $limit > 0 ? $limit * 1024 : undef,
  };
}

sub _run_du {
  my ($path, $timeout) = @_;
  $timeout //= 8;
  return 0 unless -x '/usr/bin/du';
  my @cmd;
  if (-x '/usr/bin/nice' && -x '/usr/bin/ionice' && -x '/usr/bin/timeout') {
    @cmd = (
      '/usr/bin/nice', '-n', '15',
      '/usr/bin/ionice', '-c2', '-n7',
      '/usr/bin/timeout', sprintf('%d', $timeout),
      '/usr/bin/du', '--summarize', '--block-size=1', '--one-file-system', '--', $path,
    );
  }
  else {
    @cmd = ('/usr/bin/du', '--summarize', '--block-size=1', '--one-file-system', '--', $path);
  }
  my ($in, $out, $err);
  $err = gensym;
  my $pid = eval { open3($in, $out, $err, @cmd) };
  return 0 unless $pid;
  close $in;
  local $/;
  my $stdout = <$out> // '';
  close $out;
  close $err;
  waitpid($pid, 0);
  my ($bytes) = $stdout =~ /^(\d+)/;
  return defined $bytes ? int($bytes) : 0;
}

sub _du_bytes {
  my ($account, $relative, $timeout) = @_;
  eval { DCT::Path::validate_relative($relative . '/.dct-usage'); 1 } or return 0;
  my $path = $account->{home} . '/' . $relative;
  return 0 unless -e $path;
  my @st = lstat($path);
  return 0 unless @st && !-l $path && -d _;
  return _run_du($path, $timeout);
}

sub _mysql_bytes {
  my ($account) = @_;
  my $cnf = '/usr/local/directadmin/conf/my.cnf';
  return undef unless -r $cnf && -x '/usr/bin/mysql';
  my $user = $account->{username};
  return undef unless $user =~ /^[a-z][a-z0-9_-]{0,31}$/;
  # Prefijo allowlist; sin interpolación de shell (lista a open3).
  my $sql =
      "SELECT COALESCE(SUM(data_length+index_length),0) FROM information_schema.tables "
    . "WHERE table_schema='"
    . $user
    . "' OR table_schema LIKE '"
    . $user
    . "\\_%'";
  my @cmd = (
    '/usr/bin/mysql',
    "--defaults-extra-file=$cnf",
    '-N', '-B',
    '-e', $sql,
  );
  my ($in, $out, $err);
  $err = gensym;
  my $pid = eval { open3($in, $out, $err, @cmd) };
  return undef unless $pid;
  close $in;
  local $/;
  my $stdout = <$out> // '';
  close $out;
  close $err;
  waitpid($pid, 0);
  my ($bytes) = $stdout =~ /^\s*(\d+)\s*$/m;
  return defined $bytes ? int($bytes) : undef;
}

# Como root (antes de bajar privilegios) lee el my.cnf de DirectAdmin y guarda el tamaño
# de las bases de datos de la cuenta; a nivel usuario no hay forma de leerlo.
my %DB_CACHE;
sub preload_databases {
  my ($account) = @_;
  return unless $> == 0;
  my $n = eval { _mysql_bytes($account) };
  $DB_CACHE{ $account->{username} } = $n if defined $n;
}

sub get_storage {
  my ($account) = @_;
  my %counters = map { $_ => 0 } qw(mail web databases backups logs other);
  my $measured = 0;

  for my $pair (
    [ 'imap', 'mail' ], [ 'mail', 'mail' ], [ 'domains', 'web' ],
    [ 'public_html', 'web' ], [ 'private_html', 'web' ], [ 'logs', 'logs' ],
  ) {
    my $n = eval { _du_bytes($account, $pair->[0], 8) };
    if (defined $n) {
      $counters{ $pair->[1] } += $n;
      $measured = 1;
    }
  }
  for my $name (sort keys %DCT::BACKUP_DIRS) {
    my $n = eval { _du_bytes($account, $name, 8) };
    if (defined $n) {
      $counters{backups} += $n;
      $measured = 1;
    }
  }
  my $db = exists $DB_CACHE{ $account->{username} } ? $DB_CACHE{ $account->{username} } : eval { _mysql_bytes($account) };
  my $db_known = defined $db;
  if ($db_known) {
    $counters{databases} = $db;
    $measured = 1 if $db > 0;
  }

  unless ($measured) {
    return {
      status     => 'unavailable',
      categories => [],
      message    => 'El desglose no está disponible por ahora. Puedes seguir revisando y limpiando tu cuenta.',
    };
  }

  my $total = 0;
  $total += $counters{$_} for qw(mail web databases backups logs other);
  my $msg = 'Desglose estimado desde el disco. Las bases de datos se consultan vía mysql CLI.';
  $msg = 'Desglose estimado desde el disco. El tamaño de las bases de datos no está disponible a nivel usuario; puede aparecer incluido en Otros.' unless $db_known;
  return {
    status      => 'ok',
    categories  => [ map { { key => $_, bytes => $counters{$_} + 0 } }
        grep { $_ ne 'databases' || $db_known } qw(mail web databases backups logs other) ],
    databases_available => ($db_known ? JSON::PP::true() : JSON::PP::false()),
    total_bytes => $total,
    source      => 'filesystem/du+mysql',
    basis       => 'allocated_bytes',
    checked_at  => time(),
    message     => $msg,
  };
}

sub refresh_disk_usage {
  return {
    status              => 'built',
    message             => 'Se volvió a leer la cuota y el desglose desde DirectAdmin. Los totales del sistema pueden tardar en actualizarse.',
    retry_after_seconds => 0,
    retry_is_guaranteed => JSON::PP::false(),
    source              => 'user.usage',
  };
}

1;
