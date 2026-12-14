package DCT::Audit;
use utf8;
use strict;
use warnings;
use DCT::Error;
use DCT::Path;
use Fcntl qw(O_WRONLY O_CREAT O_APPEND O_NONBLOCK O_RDONLY);
use JSON::PP qw(encode_json decode_json);
use POSIX qw(strftime);

my $O_NOFOLLOW = eval { Fcntl::O_NOFOLLOW() } // 131072;
my $O_CLOEXEC  = eval { Fcntl::O_CLOEXEC() }  // 524288;
my $O_DIRECTORY = eval { Fcntl::O_DIRECTORY() } // 65536;

my $AUDIT_ROOT = '.dct/audit';
my $MONTH_RE   = qr/^\d{4}-\d{2}$/;

sub _month_name {
  my ($when) = @_;
  $when //= time();
  return strftime('%Y-%m', gmtime($when));
}

sub audit_path {
  my ($month) = @_;
  $month = _month_name() unless defined $month;
  DCT::Error->throw("Mes de auditoría inválido.") unless $month =~ $MONTH_RE;
  return "$AUDIT_ROOT/$month.log";
}

sub _ensure_dir {
  my ($account, $relative_dir) = @_;
  my @parts = split m{/}, $relative_dir;
  my $flags = O_RDONLY | $O_DIRECTORY | $O_NOFOLLOW | $O_CLOEXEC;
  my $fd = DCT::Path::openat(DCT::Path::AT_FDCWD, $account->{home}, $flags, 0);
  DCT::Error->throw("No se pudo abrir el home de la cuenta para auditoría.") unless defined $fd;
  for my $part (@parts) {
    my $next = DCT::Path::openat($fd, $part, $flags, 0);
    if (!defined $next) {
      mkdir($account->{home} . '/' . join('/', @parts[0 .. $#parts])) if 0;
      # Crear con mkdirat-like: mkdir relativo tras construir ruta verificada
      my $build = $account->{home};
      my $ok = 1;
      for my $p (@parts) {
        $build .= "/$p";
        if (!-d $build) {
          mkdir($build, 0700) or do { $ok = 0; last; };
          chown $account->{uid}, -1, $build if $> == 0;
          chmod 0700, $build;
        }
        last if -l $build;
      }
      DCT::Path::close_fd($fd);
      $fd = DCT::Path::openat(DCT::Path::AT_FDCWD, $account->{home}, $flags, 0);
      DCT::Error->throw("No se pudo crear el directorio de auditoría.") unless defined $fd;
      for my $p (@parts) {
        my $n = DCT::Path::openat($fd, $p, $flags, 0);
        DCT::Path::close_fd($fd);
        DCT::Error->throw("El directorio de auditoría no es válido o es un enlace simbólico.")
          unless defined $n;
        $fd = $n;
      }
      return $fd;
    }
    DCT::Path::close_fd($fd);
    $fd = $next;
  }
  return $fd;
}

sub append_events {
  my ($account, $events, $actor, $via) = @_;
  return { wrote => 0, path => audit_path() }
    unless ref $events eq 'ARRAY' && @$events;
  DCT::Error->throw("Actor de auditoría inválido.")
    unless defined $actor && length $actor && length($actor) <= 128;
  DCT::Error->throw("Origen de auditoría inválido.")
    unless defined $via && ($via eq 'user' || $via eq 'admin' || $via eq 'reseller' || $via eq 'directadmin');

  my $relative = audit_path();
  DCT::Path::validate_relative($relative);
  my $now = time();
  my @lines;
  for my $event (@$events) {
    DCT::Error->throw("Evento de auditoría inválido.") unless ref $event eq 'HASH';
    my $row = {
      ts            => int($event->{ts} // $now),
      actor         => $actor,
      via           => $via,
      account       => $account->{username},
      category      => $event->{category} // '',
      relative_path => $event->{relative_path} // '',
      bytes         => int($event->{bytes} // 0),
      id            => $event->{id} // '',
      result        => $event->{result} // 'deleted',
    };
    $row->{error} = substr("$event->{error}", 0, 500) if $event->{error};
    push @lines, encode_json($row) . "\n";
  }
  my $payload = join '', @lines;

  # Asegurar .dct/audit
  my $dir = eval { _ensure_dir($account, $AUDIT_ROOT) };
  if (!$dir) {
    # Fallback mkdir bajo home verificado
    for my $p ('.dct', '.dct/audit') {
      my $full = $account->{home} . '/' . $p;
      if (!-d $full) {
        mkdir($full, 0700) or DCT::Error->throw("No se pudo escribir la auditoría: $!");
        chown $account->{uid}, -1, $full if $> == 0;
        chmod 0700, $full;
      }
      DCT::Error->throw("El directorio de auditoría no es válido o es un enlace simbólico.") if -l $full;
    }
    $dir = _ensure_dir($account, $AUDIT_ROOT);
  }

  my $name = (split m{/}, $relative)[-1];
  my $flags = O_WRONLY | O_CREAT | O_APPEND | $O_NOFOLLOW | O_NONBLOCK | $O_CLOEXEC;
  my $fd = DCT::Path::openat($dir, $name, $flags, 0600);
  DCT::Path::close_fd($dir);
  DCT::Error->throw("No se pudo escribir la auditoría.") unless defined $fd;
  open my $fh, '>>&=', $fd or do {
    DCT::Path::close_fd($fd);
    DCT::Error->throw("No se pudo escribir la auditoría.");
  };
  my @st = stat($fh);
  unless (@st && -f $fh && $st[4] == $account->{uid}) {
    close $fh;
    DCT::Error->throw("El archivo de auditoría no es válido.");
  }
  print {$fh} $payload or do {
    close $fh;
    DCT::Error->throw("No se pudo escribir la auditoría.");
  };
  close $fh;
  if ($> == 0) {
    my $full = $account->{home} . '/' . $relative;
    chown $account->{uid}, -1, $full;
    chmod 0600, $full;
  }
  return { wrote => scalar(@lines), path => $relative };
}

sub list_months {
  my ($account) = @_;
  my $dir = $account->{home} . "/$AUDIT_ROOT";
  return [] unless -d $dir && !-l $dir;
  opendir my $dh, $dir or return [];
  my @months;
  while (my $name = readdir $dh) {
    next unless $name =~ /^(\d{4}-\d{2})\.log$/;
    next if -l "$dir/$name";
    next unless -f "$dir/$name";
    push @months, $1;
  }
  closedir $dh;
  return [ sort { $b cmp $a } @months ];
}

sub read_month {
  my ($account, $month, $limit) = @_;
  $limit //= 500;
  DCT::Error->throw("Límite de auditoría inválido.")
    unless defined $limit && $limit =~ /^\d+$/ && $limit >= 1 && $limit <= 5000;
  my $relative = audit_path($month);
  my $full = $account->{home} . '/' . $relative;
  return { month => ($month // _month_name()), events => [], path => $relative }
    unless -f $full && !-l $full;
  open my $fh, '<', $full or return { month => ($month // _month_name()), events => [], path => $relative };
  my @st = stat($fh);
  unless (@st && $st[4] == $account->{uid}) {
    close $fh;
    DCT::Error->throw("Archivo de auditoría inválido.");
  }
  my @events;
  while (my $line = <$fh>) {
    chomp $line;
    next unless length $line;
    my $row = eval { decode_json($line) };
    next unless ref $row eq 'HASH';
    push @events, $row;
    last if @events >= $limit;
  }
  close $fh;
  return { month => ($month // _month_name()), events => \@events, path => $relative };
}

1;
