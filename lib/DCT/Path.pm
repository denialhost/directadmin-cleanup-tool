package DCT::Path;
use utf8;
use strict;
use warnings;
use Cwd qw(realpath);
use DCT::Error;
use Fcntl qw(O_RDONLY O_WRONLY O_RDWR O_CREAT O_APPEND O_NONBLOCK);
use POSIX qw(S_ISDIR S_ISREG);

# Constantes Linux x86_64 / i386.
my $BITS64; BEGIN { $BITS64 = length(pack("P", 0)) == 8 ? 1 : 0; }
use constant {
  SYS_openat   => $BITS64 ? 257 : 295,
  SYS_unlinkat => $BITS64 ? 263 : 301,
  AT_FDCWD     => -100,
};
# Valores Linux habituales si Fcntl no exporta estos flags.
my $O_NOFOLLOW  = eval { Fcntl::O_NOFOLLOW() }  // 131072;
my $O_DIRECTORY = eval { Fcntl::O_DIRECTORY() } // 65536;
my $O_CLOEXEC   = eval { Fcntl::O_CLOEXEC() }   // 524288;

sub validate_relative {
  my ($relative) = @_;
  DCT::Error->throw("Ruta inválida.")
    unless defined $relative && length $relative && $relative !~ /[\\\0]/;
  DCT::Error->throw("La ruta debe estar dentro de la cuenta.")
    if substr($relative, 0, 1) eq '/';
  my @parts = split m{/}, $relative, -1;
  for my $p (@parts) {
    DCT::Error->throw("La ruta debe estar dentro de la cuenta.")
      if $p eq '' || $p eq '.' || $p eq '..';
  }
  return \@parts;
}

sub under_home {
  my ($home, $path) = @_;
  return 1 if $path eq $home;
  return index($path, $home . '/') == 0;
}

sub openat {
  my ($dirfd, $path, $flags, $mode) = @_;
  $mode //= 0;
  my $fd = syscall(SYS_openat, int($dirfd), "$path", int($flags), int($mode));
  return if !defined $fd || $fd < 0;
  return $fd;
}

sub close_fd {
  my ($fd) = @_;
  POSIX::close($fd) if defined $fd && $fd >= 0;
}

# Devuelve ($dir_fd, $basename) sin seguir symlinks.
sub open_parent {
  my ($account, $relative) = @_;
  my $parts = validate_relative($relative);
  my $flags = O_RDONLY | $O_DIRECTORY | $O_NOFOLLOW | $O_CLOEXEC;
  my $fd = openat(AT_FDCWD, $account->{home}, $flags, 0);
  DCT::Error->throw("No se pudo abrir el home de la cuenta.") unless defined $fd;
  for my $i (0 .. $#$parts - 1) {
    my $next = openat($fd, $parts->[$i], $flags, 0);
    close_fd($fd);
    DCT::Error->throw("Ruta inaccesible o enlace simbólico dentro de la cuenta.")
      unless defined $next;
    $fd = $next;
  }
  return ($fd, $parts->[-1]);
}

sub safe_stat {
  my ($account, $relative) = @_;
  my ($fd, $name) = open_parent($account, $relative);
  my $file_fd = openat($fd, $name, O_RDONLY | $O_NOFOLLOW | O_NONBLOCK | $O_CLOEXEC, 0);
  close_fd($fd);
  DCT::Error->throw("No se pudo leer el archivo (¿enlace simbólico?).") unless defined $file_fd;
  open my $fh, '<&=', $file_fd or do {
    close_fd($file_fd);
    DCT::Error->throw("No se pudo leer el archivo.");
  };
  my @st = stat($fh);
  close $fh;
  DCT::Error->throw("No se pudo leer el archivo.") unless @st;
  return \@st;
}

sub unlink_relative {
  my ($account, $relative, $expected_fp) = @_;
  my ($fd, $name) = open_parent($account, $relative);
  my $file_fd = openat($fd, $name, O_RDONLY | $O_NOFOLLOW | O_NONBLOCK | $O_CLOEXEC, 0);
  if (!defined $file_fd) {
    close_fd($fd);
    DCT::Error->throw("No se pudo abrir el archivo para borrar.");
  }
  open my $fh, '<&=', $file_fd or do {
    close_fd($file_fd);
    close_fd($fd);
    DCT::Error->throw("No se pudo abrir el archivo.");
  };
  my @st = stat($fh);
  close $fh;
  unless (@st && S_ISREG($st[2]) && $st[4] == $account->{uid}) {
    close_fd($fd);
    DCT::Error->throw("El archivo no pertenece a la cuenta analizada.");
  }
  if ($expected_fp) {
    my $fp = fingerprint(\@st);
    unless (_fp_eq($fp, $expected_fp)) {
      close_fd($fd);
      DCT::Error->throw("El archivo cambió después del análisis. Vuelve a analizar.");
    }
    if (($st[3] // 0) != 1) {
      close_fd($fd);
      DCT::Error->throw("El archivo cambió después del análisis. Vuelve a analizar.");
    }
  }
  my $rc = syscall(SYS_unlinkat, int($fd), "$name", 0);
  close_fd($fd);
  DCT::Error->throw("No se pudo eliminar el archivo.") if !defined $rc || $rc != 0;
  return \@st;
}

sub fingerprint {
  my ($st) = @_;
  return [
    "" . ($st->[0] // 0),
    "" . ($st->[1] // 0),
    "" . ($st->[7] // 0),
    "" . int(($st->[9]  // 0) * 1_000_000_000),
    "" . int(($st->[10] // 0) * 1_000_000_000),
    "" . ($st->[3] // 0),
  ];
}

sub _fp_eq {
  my ($a, $b) = @_;
  return 0 unless ref $a eq 'ARRAY' && ref $b eq 'ARRAY' && @$a == @$b;
  for my $i (0 .. $#$a) {
    return 0 unless "$a->[$i]" eq "$b->[$i]";
  }
  return 1;
}

sub allocated {
  my ($st) = @_;
  return defined $st->[12] ? int($st->[12]) * 512 : int($st->[7] // 0);
}

sub is_reg { S_ISREG($_[0]->[2] // 0) }
sub is_dir { S_ISDIR($_[0]->[2] // 0) }

# Escaneo de un directorio relativo sin seguir symlinks. Callback: ($name, $st, $is_dir).
sub scandir_relative {
  my ($account, $relative, $callback) = @_;
  my $parts = validate_relative($relative . '/.dct-anchor');
  pop @$parts;  # quitar ancla
  my $flags = O_RDONLY | $O_DIRECTORY | $O_NOFOLLOW | $O_CLOEXEC;
  my $fd;
  if (@$parts) {
    my $joined = join('/', @$parts);
    ($fd, my $ignored) = open_parent($account, $joined . '/.dct-anchor');
  }
  else {
    $fd = openat(AT_FDCWD, $account->{home}, $flags, 0);
  }
  return 0 unless defined $fd;
  open my $dh, '<&=', $fd or do { close_fd($fd); return 0; };
  # Re-open as directory handle via /proc for readdir
  my $proc = "/proc/self/fd/" . fileno($dh);
  opendir my $dir, $proc or do { close $dh; return 0; };
  while (my $name = readdir $dir) {
    next if $name eq '.' || $name eq '..';
    next if $name =~ /\0/;
    my $child_fd = openat(fileno($dh), $name, O_RDONLY | $O_NOFOLLOW | O_NONBLOCK | $O_CLOEXEC, 0);
    my $dir_try;
    if (!defined $child_fd) {
      $dir_try = openat(fileno($dh), $name, O_RDONLY | $O_DIRECTORY | $O_NOFOLLOW | $O_CLOEXEC, 0);
      next unless defined $dir_try;
      open my $tmp, '<&=', $dir_try or do { close_fd($dir_try); next; };
      my @st = stat($tmp);
      close $tmp;
      $callback->($name, \@st, 1) if @st;
      next;
    }
    open my $fh, '<&=', $child_fd or do { close_fd($child_fd); next; };
    my @st = stat($fh);
    close $fh;
    next unless @st;
    $callback->($name, \@st, is_dir(\@st) ? 1 : 0);
  }
  closedir $dir;
  close $dh;
  return 1;
}

1;
