package DCT::Account;
use utf8;
use strict;
use warnings;
use Cwd qw(realpath);
use DCT::Error;
use POSIX qw();

my $USER_RE  = qr/^[a-z][a-z0-9_-]{0,31}$/;
my $DA_USERS = '/usr/local/directadmin/data/users';

sub remote_user {
  # DirectAdmin passes the authenticated account to plugin scripts in USERNAME
  # (not REMOTE_USER). Identity must only come from DA-provided environment.
  my $u = $ENV{USERNAME} // $ENV{REMOTE_USER} // '';
  $u =~ s/\0//g;
  return '' unless $u =~ $USER_RE;
  return $u;
}

sub from_username {
  my ($class, $username) = @_;
  DCT::Error->throw("Cuenta no válida.")
    unless defined $username && $username =~ $USER_RE;
  my @pw = getpwnam($username);
  DCT::Error->throw("La cuenta indicada no existe en este servidor.") unless @pw;
  my ($uid, $gid, $home) = @pw[2, 3, 7];
  DCT::Error->throw("El directorio de la cuenta no es válido.")
    unless defined $home && length $home && $home ne '/';
  my $real = realpath($home);
  DCT::Error->throw("El directorio de la cuenta no es válido.")
    unless defined $real && $real ne '/' && -d $real;
  my @st = lstat($real);
  DCT::Error->throw("El directorio de la cuenta no es válido.")
    unless @st && -d _ && !-l $real && $st[4] == $uid;
  return bless {
    username => $username,
    home     => $real,
    uid      => $uid,
    gid      => $gid,
  }, $class;
}

sub current {
  my ($class) = @_;
  my $euid = $>;
  DCT::Error->throw("El plugin debe ejecutarse con el usuario de la cuenta, sin privilegios root.")
    if $euid == 0;
  my @pw = getpwuid($euid);
  DCT::Error->throw("No se pudo identificar una cuenta válida.") unless @pw;
  my $remote = remote_user();
  if (length $remote && $remote ne $pw[0]) {
    DCT::Error->throw("La sesión y el usuario del proceso no coinciden.");
  }
  return $class->from_username($pw[0]);
}

sub resolve {
  my ($class, %opts) = @_;
  my $via    = $opts{via} // 'user';
  my $target = $opts{target};
  if (defined $target && length $target) {
    DCT::Error->throw("Solo el nivel admin o reseller puede operar sobre otra cuenta.")
      unless $via eq 'admin' || $via eq 'reseller';
    my $account = $class->from_username($target);
    if ($via eq 'reseller') {
      assert_reseller_owns(remote_user(), $account->{username});
      DCT::Error->throw(
        "El nivel reseller solo puede listar cuentas. Entra como el usuario o usa el panel admin (root) para analizar y borrar."
      ) unless $> == 0;
    }
    else {
      DCT::Error->throw("Solo root puede operar sobre otra cuenta.") unless $> == 0;
    }
    return $account;
  }
  return $class->current;
}

sub drop_privileges {
  my ($self) = @_;
  return 0 unless $> == 0;
  # user.conf/user.usage son 0600 diradmin: leerlos (y cachearlos) antes de bajar privilegios.
  read_user_conf($self->{username});
  read_user_usage($self->{username});
  # Vacía grupos suplementarios y baja a la cuenta objetivo.
  eval { $) = "$self->{gid} $self->{gid}"; 1 };
  $( = $self->{gid};
  $> = $self->{uid};
  $< = $self->{uid};
  DCT::Error->throw("No se pudo impersonar la cuenta seleccionada.")
    unless $> == $self->{uid};
  return 1;
}

my (%CONF_CACHE, %USAGE_CACHE);
sub read_user_conf {
  my ($username) = @_;
  return {} unless defined $username && $username =~ $USER_RE;
  return $CONF_CACHE{$username} if $CONF_CACHE{$username};
  my $path = "$DA_USERS/$username/user.conf";
  open my $fh, '<', $path or return {};
  my %conf;
  while (my $line = <$fh>) {
    chomp $line;
    next unless $line =~ /^([A-Za-z0-9_]+)=(.*)$/;
    $conf{$1} = $2;
  }
  close $fh;
  $CONF_CACHE{$username} = \%conf;
  return \%conf;
}

sub read_user_usage {
  my ($username) = @_;
  return {} unless defined $username && $username =~ $USER_RE;
  return $USAGE_CACHE{$username} if $USAGE_CACHE{$username};
  my $path = "$DA_USERS/$username/user.usage";
  open my $fh, '<', $path or return {};
  my %usage;
  while (my $line = <$fh>) {
    chomp $line;
    next unless $line =~ /^([A-Za-z0-9_]+)=(.*)$/;
    $usage{$1} = $2;
  }
  close $fh;
  $USAGE_CACHE{$username} = \%usage;
  return \%usage;
}

sub domains_list {
  my ($username) = @_;
  return [] unless defined $username && $username =~ $USER_RE;
  my $path = "$DA_USERS/$username/domains.list";
  open my $fh, '<', $path or return [];
  my @domains;
  while (my $line = <$fh>) {
    chomp $line;
    $line =~ s/\r//g;
    next unless $line =~ /^[A-Za-z0-9.-]+$/;
    push @domains, $line;
  }
  close $fh;
  return \@domains;
}

sub list_all_usernames {
  my @users;
  opendir my $dh, $DA_USERS or return [];
  while (my $name = readdir $dh) {
    next unless $name =~ $USER_RE;
    next unless -f "$DA_USERS/$name/user.conf";
    push @users, $name;
  }
  closedir $dh;
  return [ sort @users ];
}

sub reseller_users {
  my ($reseller) = @_;
  return [] unless defined $reseller && $reseller =~ $USER_RE;
  my $path = "$DA_USERS/$reseller/users.list";
  my @users;
  if (open my $fh, '<', $path) {
    while (my $line = <$fh>) {
      chomp $line;
      $line =~ s/\r//g;
      next unless $line =~ $USER_RE;
      push @users, $line;
    }
    close $fh;
  }
  push @users, $reseller if -f "$DA_USERS/$reseller/user.conf";
  my %seen;
  return [ sort grep { !$seen{$_}++ } @users ];
}

sub assert_reseller_owns {
  my ($reseller, $target) = @_;
  for my $u (@{ reseller_users($reseller) }) {
    return 1 if $u eq $target;
  }
  my $conf = read_user_conf($target);
  return 1 if ($conf->{creator} // '') eq $reseller;
  DCT::Error->throw("La cuenta indicada no pertenece a este reseller.");
}

sub list_accounts_for {
  my ($class, %opts) = @_;
  my $via   = $opts{via} // 'admin';
  my $actor = remote_user();
  my $names =
      $via eq 'admin'    ? list_all_usernames()
    : $via eq 'reseller' ? reseller_users($actor)
    :                      [];
  my @accounts;
  for my $user (@$names) {
    my $conf    = read_user_conf($user);
    my $usage   = read_user_usage($user);
    my $domains = domains_list($user);
    my $used    = $usage->{quota};
    $used = $usage->{disk} if !defined $used || $used eq '';
    push @accounts, {
      user      => $user,
      domain    => ($domains->[0] // $conf->{domain} // ''),
      plan      => ($conf->{package} // ''),
      diskused  => (defined $used ? "$used" : ''),
      disklimit => ($conf->{quota} // ''),
      email     => ($conf->{email} // ''),
      usertype  => ($conf->{usertype} // ''),
      creator   => ($conf->{creator} // ''),
    };
  }
  return \@accounts;
}

1;
