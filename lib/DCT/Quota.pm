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

  my ($used_bytes, $limit_bytes, $free_bytes);

  if (defined $used_mb && $used_mb =~ /^[0-9]+(?:\.[0-9]+)?$/) {
    $used_bytes = int($used_mb * 1048576);
  }
  if (defined $limit_mb && $limit_mb =~ /^[0-9]+(?:\.[0-9]+)?$/) {
    my $lim = int($limit_mb * 1048576);
    $limit_bytes = $lim > 0 ? $lim : undef;
  }
  if (defined $used_bytes && defined $limit_bytes) {
    $free_bytes = $used_bytes > $limit_bytes ? 0 : ($limit_bytes - $used_bytes);
  }

  if (!defined $used_bytes && !defined $limit_bytes) {
    return {
      used_bytes  => undef,
      limit_bytes => undef,
      free_bytes  => undef,
      error       => 'No se pudo leer la cuota de la cuenta.',
      source      => 'user.conf+user.usage',
      checked_at  => time(),
    };
  }

  return {
    used_bytes  => $used_bytes,
    limit_bytes => $limit_bytes,
    free_bytes  => $free_bytes,
    source      => 'user.conf+user.usage',
    checked_at  => time(),
    note        => 'La cuota puede actualizarse con retraso. Un límite cero significa sin límite.',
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
  return 0 unless -r $cnf && -x '/usr/bin/mysql';
  my $user = $account->{username};
  return 0 unless $user =~ /^[a-z][a-z0-9_-]{0,31}$/;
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
  return 0 unless $pid;
  close $in;
  local $/;
  my $stdout = <$out> // '';
  close $out;
  close $err;
  waitpid($pid, 0);
  my ($bytes) = $stdout =~ /(\d+)/;
  return defined $bytes ? int($bytes) : 0;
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
  my $db = eval { _mysql_bytes($account) } // 0;
  $counters{databases} = $db;
  $measured = 1 if $db > 0;

  unless ($measured) {
    return {
      status     => 'unavailable',
      categories => [],
      message    => 'El desglose no está disponible por ahora. Puedes seguir revisando y limpiando tu cuenta.',
    };
  }

  my $total = 0;
  $total += $counters{$_} for qw(mail web databases backups logs other);
  return {
    status      => 'ok',
    categories  => [ map { { key => $_, bytes => $counters{$_} + 0 } }
        qw(mail web databases backups logs other) ],
    total_bytes => $total,
    source      => 'filesystem/du+mysql',
    basis       => 'allocated_bytes',
    checked_at  => time(),
    message     => 'Desglose estimado desde el disco. Las bases de datos se consultan vía mysql CLI.',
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
