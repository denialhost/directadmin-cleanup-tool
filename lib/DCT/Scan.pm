package DCT::Scan;
use utf8;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use Cwd ();
use DCT qw();
use DCT::Error;
use DCT::Path;
use DCT::Quota;
use Fcntl ();
use File::Spec;
use JSON::PP ();
use POSIX qw(S_ISREG S_ISDIR);

sub classify {
  my ($relative, $st, $now) = @_;
  my @parts = split m{/}, $relative;
  my $name  = $parts[-1];
  for my $i (0 .. $#parts - 1) {
    return if $DCT::EXCLUDED{ $parts[$i] };
  }
  my $mtime = $st->[9] // 0;
  my $age   = ($now - $mtime) / DCT::DAY;
  $age = 0 if $age < 0;

  if ($parts[0] eq '.trash') {
    return ('trash', 'review', 'Archivo en la papelera del administrador de archivos.');
  }
  if ($name =~ $DCT::ARCHIVE
    && (grep { $DCT::BACKUP_DIRS{ lc $_ } } @parts[ 0 .. $#parts - 1 ]
      || (@parts == 1 && index($name, 'backup-') == 0)))
  {
    return ('backups', 'review',
      'Respaldo: confirma que tienes una copia vigente antes de eliminarlo.');
  }
  if ($name =~ $DCT::ROTATED
    || ($parts[0] eq 'logs' && $name =~ /\.(?:gz|bz2|xz)$/i))
  {
    if ($age >= 7) {
      return ('logs', 'candidate',
        'Registro rotado sin modificaciones durante al menos 7 días.');
    }
    return ('logs', 'protected', 'Registro reciente; se conserva durante al menos 7 días.');
  }
  my $lname = lc $name;
  if ($lname eq 'error_log'
    || $lname eq 'access_log'
    || $lname eq 'error-log'
    || $lname eq 'access-log'
    || $lname =~ /\.log$/)
  {
    return ('logs', 'protected',
      'Puede ser un registro activo. Requiere rotación antes de limpiarlo.');
  }
  return;
}

sub make_item {
  my ($account, $relative, $st, $category, $risk, $reason, %extra) = @_;
  my $key = $relative . "\0" . ($extra{uid} // '');
  my $recoverable = ($st->[3] // 0) == 1 ? DCT::Path::allocated($st) : 0;
  if (($st->[3] // 0) != 1) {
    $risk    = 'protected';
    $reason  = 'Tiene enlaces duros: no se puede atribuir un ahorro a este archivo.';
  }
  if (($st->[4] // -1) != $account->{uid}) {
    $risk   = 'protected';
    $reason = 'El archivo pertenece a otro usuario.';
  }
  my $name = (split m{/}, $relative)[-1];
  return {
    id                => substr(sha256_hex($key), 0, 24),
    name              => $name,
    relative_path     => $relative,
    path              => $account->{home} . '/' . $relative,
    category          => $category,
    size_bytes        => int($st->[7] // 0),
    reclaimable_bytes => int($recoverable),
    modified_at       => 0 + ($st->[9] // 0),
    fingerprint       => DCT::Path::fingerprint($st),
    risk              => $risk,
    selectable        => ($risk eq 'protected' ? JSON_false() : JSON_true()),
    reason            => $reason,
    %extra,
  };
}

sub JSON_true  { return JSON::PP::true(); }
sub JSON_false { return JSON::PP::false(); }

sub retain_backups {
  my ($items, $partial) = @_;
  my %groups;
  for my $item (@$items) {
    next unless ($item->{category} // '') eq 'backups';
    my $parent = $item->{relative_path};
    $parent =~ s{/[^/]+$}{};
    $parent = '.' if $parent eq $item->{relative_path};
    push @{ $groups{$parent} }, $item;
  }
  for my $group (values %groups) {
    my $newest = (sort { $b->{modified_at} <=> $a->{modified_at} || $a->{relative_path} cmp $b->{relative_path} } @$group)[0];
    my ($stamp) = $newest->{name} =~ /(20\d{2}[-_]\d{2}[-_]\d{2})/;
    for my $item (@$group) {
      if ($partial
        || $item->{modified_at} >= $newest->{modified_at} - 2 * DCT::DAY
        || (defined $stamp && index($item->{name}, $stamp) >= 0))
      {
        $item->{risk}       = 'protected';
        $item->{selectable} = JSON_false();
        $item->{reason}     =
            $partial
          ? 'Análisis incompleto: no se pudo comprobar la retención de respaldos.'
          : 'Se conservan los respaldos del conjunto más reciente (ventana de 48 horas).';
      }
    }
  }
}

sub mailbox_short_name {
  my ($folder) = @_;
  return '' unless defined $folder && length $folder;
  return substr($folder, 6) if index($folder, 'INBOX.') == 0;
  return $folder;
}

sub mailbox_category {
  my ($folder) = @_;
  my $short = lc mailbox_short_name($folder);
  return $DCT::MAILBOXES{$short};
}

# DirectAdmin: /home/<user>/imap/<domain>/<box>/Maildir
sub list_mail_accounts {
  my ($account) = @_;
  my @accounts = ({ address => $account->{username}, main => JSON_true() });
  my $imap = $account->{home} . '/imap';
  return \@accounts unless -d $imap && !-l $imap;

  opendir my $dh, $imap or return \@accounts;
  my @domains = grep { $_ ne '.' && $_ ne '..' && !/\0/ && $_ =~ /^[A-Za-z0-9.-]+$/ } readdir $dh;
  closedir $dh;
  my %seen = ($account->{username} => 1);
  for my $domain (@domains) {
    my $dpath = "$imap/$domain";
    next if -l $dpath;
    next unless -d $dpath;
    # Contención
    my $rp = eval { Cwd::realpath($dpath) };
    next unless $rp && DCT::Path::under_home($account->{home}, $rp);
    opendir my $boxes, $dpath or next;
    while (my $box = readdir $boxes) {
      next if $box eq '.' || $box eq '..' || $box =~ /\0/;
      next unless $box =~ /^[A-Za-z0-9._+-]+$/;
      my $bpath = "$dpath/$box";
      next if -l $bpath;
      next unless -d "$bpath/Maildir" || -d $bpath;
      my $address = "$box\@$domain";
      next if $seen{$address}++;
      push @accounts, { address => $address, main => JSON_false() };
    }
    closedir $boxes;
  }
  return \@accounts;
}

sub mail_account_base {
  my ($account_username, $address) = @_;
  if ($address eq $account_username) {
    # Cuenta principal: a veces no hay buzón imap dedicado; se omite o se busca default.
    return;
  }
  if ($address =~ /^([A-Za-z0-9_+.-]+)\@([A-Za-z0-9.-]+)$/) {
    my ($local, $domain) = ($1, $2);
    return if $local eq '.' || $local eq '..' || $domain eq '.' || $domain eq '..';
    return "imap/$domain/$local";
  }
  return;
}

sub read_maildir_guid {
  my ($account, $relative) = @_;
  my $st;
  eval { $st = DCT::Path::safe_stat($account, "$relative/dovecot-uidlist"); 1 }
    or DCT::Error->throw("Índice de correo inválido.");
  DCT::Error->throw("Índice de correo inválido.")
    unless DCT::Path::is_reg($st) && $st->[4] == $account->{uid};

  my ($fd, $name) = DCT::Path::open_parent($account, "$relative/dovecot-uidlist");
  my $O_NOFOLLOW = eval { Fcntl::O_NOFOLLOW() } // 131072;
  my $O_CLOEXEC  = eval { Fcntl::O_CLOEXEC() }  // 524288;
  my $file_fd = DCT::Path::openat($fd, $name, Fcntl::O_RDONLY() | $O_NOFOLLOW | Fcntl::O_NONBLOCK() | $O_CLOEXEC, 0);
  DCT::Path::close_fd($fd);
  DCT::Error->throw("Índice de correo inválido.") unless defined $file_fd;
  open my $fh, '<&=', $file_fd or DCT::Error->throw("Índice de correo inválido.");
  my $header = <$fh>;
  close $fh;
  DCT::Error->throw("Índice de correo inválido.") unless defined $header;
  chomp $header;
  my @tok = split /\s+/, $header;
  DCT::Error->throw("Solo se admite el formato Maildir v3.") unless @tok && $tok[0] eq '3';
  my ($guid) = map { substr($_, 1) } grep { index($_, 'G') == 0 } @tok;
  return unless defined $guid && $guid =~ /^[a-fA-F0-9]{32}$/;
  return lc $guid;
}

sub maildir_folder_paths {
  my ($account, $base) = @_;
  # base = imap/domain/box ; Maildir en base/Maildir y carpetas .Folder
  my %paths;
  my $root = "$base/Maildir";
  eval {
    my $g = read_maildir_guid($account, $root);
    $paths{$g} = $root if $g;
    1;
  };
  # Subcarpetas Maildir++
  my $abs = $account->{home} . '/' . $base;
  return \%paths unless -d $abs && !-l $abs;
  my $md = "$abs/Maildir";
  return \%paths unless -d $md && !-l $md;
  opendir my $dh, $md or return \%paths;
  while (my $name = readdir $dh) {
    next unless index($name, '.') == 0;
    next if $name eq '.' || $name eq '..';
    next if -l "$md/$name";
    next unless -d "$md/$name";
    my $rel = "$base/Maildir/$name";
    eval {
      my $g = read_maildir_guid($account, $rel);
      if ($g) {
        $paths{$g} = exists $paths{$g} ? undef : $rel;
      }
      1;
    };
  }
  closedir $dh;
  return \%paths;
}

sub folder_category_from_path {
  my ($relative) = @_;
  # .../Maildir → INBOX; .../Maildir/.Spam → Spam
  if ($relative =~ m{/Maildir$} ) {
    return;
  }
  if ($relative =~ m{/Maildir/\.([^/]+)$}) {
    my $short = $1;
    $short =~ s/^\Q$short\E//;  # no-op keep
    return mailbox_category($short) // mailbox_category('.' . $short);
  }
  return;
}

sub new {
  my ($class, $account, %opts) = @_;
  return bless {
    account   => $account,
    max_items => $opts{max_items} // DCT::MAX_ITEMS,
    seconds   => $opts{seconds}   // DCT::SCAN_SECONDS,
    items     => [],
    warnings  => [],
    partial   => 0,
    visited   => 0,
    deadline  => time() + ($opts{seconds} // DCT::SCAN_SECONDS),
    now       => time(),
    mail_cutoff => $opts{mail_cutoff},
    scope     => $opts{scope},
    addresses => $opts{addresses},
  }, $class;
}

sub limited {
  my ($self) = @_;
  if (@{ $self->{items} } >= $self->{max_items}
    || $self->{visited} >= DCT::MAX_VISITED
    || time() >= $self->{deadline})
  {
    $self->{partial} = 1;
    return 1;
  }
  return 0;
}

sub warn {
  my ($self, $msg) = @_;
  $self->{partial} = 1;
  push @{ $self->{warnings} }, $msg
    unless grep { $_ eq $msg } @{ $self->{warnings} };
}

sub _walk {
  my ($self, $rel_dir) = @_;
  return if $self->limited;
  my $abs = length($rel_dir) ? ($self->{account}{home} . '/' . $rel_dir) : $self->{account}{home};
  return unless -d $abs && !-l $abs;
  my $rp = eval { Cwd::realpath($abs) };
  return unless $rp && DCT::Path::under_home($self->{account}{home}, $rp);

  opendir my $dh, $abs or do { $self->warn('Algunas rutas no pudieron leerse; el análisis no representa la cuenta completa.'); return; };
  my @names = readdir $dh;
  closedir $dh;

  my @dirs;
  for my $name (sort @names) {
    next if $name eq '.' || $name eq '..' || $name =~ /\0/;
    last if $self->limited;
    if (length $rel_dir == 0 && $DCT::EXCLUDED{$name}) {
      next;
    }
    my $child_rel = length($rel_dir) ? "$rel_dir/$name" : $name;
    my $child_abs = "$abs/$name";
    my @st = lstat($child_abs);
    next unless @st;
    if (-l $child_abs) {
      next;
    }
    if (-d _) {
      next if $DCT::EXCLUDED{$name};
      push @dirs, $child_rel;
      next;
    }
    next unless -f _;
    $self->{visited}++;
    my $match = classify($child_rel, \@st, $self->{now});
    next unless $match;
    push @{ $self->{items} }, make_item($self->{account}, $child_rel, \@st, @$match);
  }
  for my $d (@dirs) {
    last if $self->limited;
    $self->_walk($d);
  }
}

sub scan_files {
  my ($self) = @_;
  $self->_walk('');
  retain_backups($self->{items}, $self->{partial});
}

sub _scan_maildir_messages {
  my ($self, $address, $relative, $guid, $category, $mailbox_name) = @_;
  my ($fd, $uname) = DCT::Path::open_parent($self->{account}, "$relative/dovecot-uidlist");
  my $O_NOFOLLOW = eval { Fcntl::O_NOFOLLOW() } // 131072;
  my $O_CLOEXEC  = eval { Fcntl::O_CLOEXEC() }  // 524288;
  my $file_fd = DCT::Path::openat(
    $fd, $uname,
    Fcntl::O_RDONLY() | $O_NOFOLLOW | Fcntl::O_NONBLOCK() | $O_CLOEXEC, 0
  );
  DCT::Path::close_fd($fd);
  DCT::Error->throw("Índice de correo inválido.") unless defined $file_fd;
  open my $fh, '<&=', $file_fd or DCT::Error->throw("Índice de correo inválido.");
  my $header = <$fh>;
  DCT::Error->throw("Índice de correo inválido.") unless defined $header;
  chomp $header;
  my @tok = split /\s+/, $header;
  DCT::Error->throw("Formato distinto de Maildir v3; revisa este buzón en el gestor de correo.")
    unless @tok && $tok[0] eq '3';
  my ($file_guid) = map { substr($_, 1) } grep { index($_, 'G') == 0 } @tok;
  my ($validity)  = map { substr($_, 1) } grep { index($_, 'V') == 0 } @tok;
  DCT::Error->throw("El índice y la carpeta de correo no coinciden.")
    unless defined $file_guid && lc($file_guid) eq lc($guid) && defined $validity && $validity =~ /^\d+$/;

  my %mail_names;
  while (!$self->limited) {
    my $line = <$fh>;
    last unless defined $line;
    $self->{visited}++;
    DCT::Error->throw("Entrada de índice demasiado larga.") if length($line) >= 65536;
    chomp $line;
    my ($prefix, $sep, $stored) = $line =~ /^(.*?)(:)(.*)$/s;
    next unless defined $sep;
    my ($uid_text) = split / /, $prefix, 2;
    next unless defined $uid_text && $uid_text =~ /^\d+$/ && $uid_text > 0 && $uid_text < 2**32;
    my $base_name = (split /:2,/, $stored, 2)[0];
    next unless length $base_name && $base_name !~ m{[\\/]};
    $self->_mail_message($address, $relative, $base_name, int($uid_text), $guid, $validity, $category, $mailbox_name, \%mail_names);
  }
  close $fh;
}

sub _mail_message {
  my ($self, $address, $relative, $base_name, $uid, $guid, $validity, $category, $mailbox_name, $cache) = @_;
  for my $subdir (qw(cur new)) {
    my $map_key = "$relative/$subdir";
    if (!exists $cache->{$map_key}) {
      my %mapping;
      my $dir_abs = $self->{account}{home} . "/$relative/$subdir";
      if (-d $dir_abs && !-l $dir_abs) {
        opendir my $dh, $dir_abs or next;
        while (my $entry = readdir $dh) {
          next if $entry eq '.' || $entry eq '..';
          $self->{visited}++;
          last if $self->limited;
          my $key = (split /:2,/, $entry, 2)[0];
          $mapping{$key} = exists $mapping{$key} ? undef : $entry;
        }
        closedir $dh;
      }
      $cache->{$map_key} = \%mapping;
    }
    my $filename = $cache->{$map_key}{$base_name};
    next unless defined $filename;
    my $rel = "$relative/$subdir/$filename";
    my $st  = eval { DCT::Path::safe_stat($self->{account}, $rel) };
    next unless $st && DCT::Path::is_reg($st);
    if (defined $self->{mail_cutoff} && ($st->[9] // 0) >= $self->{mail_cutoff}) {
      return;
    }
    my $reason =
        $category eq 'mail_date'
      ? 'Mensaje anterior a la fecha elegida.'
      : 'Mensaje en spam o papelera. Se elimina validando UID y huella, sin leer el contenido.';
    push @{ $self->{items} }, make_item(
      $self->{account}, $rel, $st, $category, 'review', $reason,
      account       => $address,
      mailbox_guid  => $guid,
      uid           => $uid,
      uid_validity  => $validity,
      mailbox       => $mailbox_name,
    );
    return;
  }
}

sub scan_mail {
  my ($self) = @_;
  my $addresses = $self->{addresses};
  unless ($addresses) {
    my $list = list_mail_accounts($self->{account});
    $addresses = [ map { $_->{address} } @$list ];
  }
  for my $address (@$addresses) {
    last if $self->limited;
    my $base = mail_account_base($self->{account}{username}, $address);
    next unless $base;
    my $abs = $self->{account}{home} . '/' . $base;
    next unless -d $abs && !-l $abs;

    my $paths = eval { maildir_folder_paths($self->{account}, $base) } // {};
    # Recorrer carpetas conocidas
    my @folders = ("$base/Maildir");
    my $md = "$abs/Maildir";
    if (-d $md && !-l $md) {
      opendir my $dh, $md or next;
      while (my $n = readdir $dh) {
        next unless index($n, '.') == 0 && $n ne '.' && $n ne '..';
        next if -l "$md/$n";
        next unless -d "$md/$n";
        push @folders, "$base/Maildir/$n";
      }
      closedir $dh;
    }
    for my $folder (@folders) {
      last if $self->limited;
      my $short =
          $folder =~ m{/Maildir$}       ? 'INBOX'
        : $folder =~ m{/Maildir/\.(.+)$} ? $1
        :                                  '';
      my $category;
      if ($self->{scope}) {
        if ($self->{scope} eq 'spam_trash') {
          $category = mailbox_category($short) // mailbox_category('.' . $short);
          next unless $category;
          $category = 'mail_date';
        }
        else {
          $category = 'mail_date';
        }
      }
      else {
        $category = mailbox_category($short) // mailbox_category('.' . $short);
        next unless $category;
      }
      my $guid = eval { read_maildir_guid($self->{account}, $folder) };
      unless ($guid) {
        $self->{partial} = 1;
        push @{ $self->{warnings} }, "$address · $short: formato o índice no disponible; carpeta omitida.";
        next;
      }
      eval {
        $self->_scan_maildir_messages($address, $folder, $guid, $category, $short);
        1;
      } or do {
        my $err = $@;
        $self->{partial} = 1;
        push @{ $self->{warnings} }, "$address · $short: $err";
      };
    }
  }
}

sub scan {
  my ($self) = @_;
  unless ($self->{addresses}) {
    $self->scan_files;
  }
  $self->scan_mail;
  if ($self->{partial}) {
    retain_backups($self->{items}, 1);
    my $msg = 'Resultados parciales: se alcanzó un límite o hubo rutas inaccesibles. No se ha analizado todo el espacio.';
    push @{ $self->{warnings} }, $msg
      unless grep { $_ eq $msg } @{ $self->{warnings} };
  }
  my %unique;
  for my $item (@{ $self->{items} }) {
    $unique{ $item->{id} } = $item;
  }
  my @items = sort { $b->{reclaimable_bytes} <=> $a->{reclaimable_bytes} } values %unique;
  my %seen_w;
  my @warnings = grep { !$seen_w{$_}++ } @{ $self->{warnings} };
  return {
    items      => \@items,
    warnings   => \@warnings,
    partial    => $self->{partial} ? JSON_true() : JSON_false(),
    scanned_at => $self->{now},
    visited    => $self->{visited},
    account    => { username => $self->{account}{username}, home => $self->{account}{home} },
    version    => DCT::VERSION,
  };
}

sub same_item {
  my ($requested, $current) = @_;
  for my $k (qw(id relative_path account mailbox_guid uid uid_validity)) {
    my $a = $requested->{$k};
    my $b = $current->{$k};
    next if !defined $a && !defined $b;
    return 0 unless defined $a && defined $b && "$a" eq "$b";
  }
  my $fa = $requested->{fingerprint};
  my $fb = $current->{fingerprint};
  return 0 unless ref $fa eq 'ARRAY' && ref $fb eq 'ARRAY' && @$fa == @$fb;
  for my $i (0 .. $#$fa) {
    return 0 unless "$fa->[$i]" eq "$fb->[$i]";
  }
  return 1;
}

1;
