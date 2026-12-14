package DCT::Update;
use utf8;
use strict;
use warnings;
use DCT;
use DCT::Error;
use Digest::SHA;
use Fcntl qw(O_CREAT O_EXCL O_WRONLY);
use File::Path qw(remove_tree);
use File::Temp qw(tempdir);
use JSON::PP qw(decode_json);
use JSON::PP ();
use IPC::Open3;
use POSIX qw(WNOHANG);
use Symbol qw(gensym);

my $GITHUB_REPO   = 'denialhost/directadmin-cleanup-tool';
my $GITHUB_API    = "https://api.github.com/repos/$GITHUB_REPO/releases?per_page=30";
my $RELEASE_BASE  = "https://github.com/$GITHUB_REPO/releases/download";
my $USER_AGENT    = 'DCT-Admin/' . DCT::VERSION . " (+https://github.com/$GITHUB_REPO)";
my $VERSION_RE    = qr/^[0-9]+\.[0-9]+\.[0-9]+$/;
my $LOCK_PATH     = '/usr/local/directadmin/plugins/dct/.update.lock';
my $HTTP_TIMEOUT  = 25;
my $INSTALL_TIMEOUT = 240;

sub parse_version {
  my ($value) = @_;
  my $text = defined $value ? "$value" : '';
  $text =~ s/^\s+|\s+$//g;
  $text =~ s/^v//;
  DCT::Error->throw('Versión no válida.') unless $text =~ $VERSION_RE;
  return map { int($_) } split /\./, $text;
}

sub version_newer {
  my ($candidate, $current) = @_;
  my @a = parse_version($candidate);
  my @b = parse_version($current);
  for my $i (0 .. 2) {
    return 1 if $a[$i] > $b[$i];
    return 0 if $a[$i] < $b[$i];
  }
  return 0;
}

sub _http_get {
  my ($url, $accept) = @_;
  $accept //= 'application/json';
  # Preferir curl (lista) por fiabilidad TLS en AlmaLinux; HTTP::Tiny como respaldo.
  if (-x '/usr/bin/curl') {
    my ($in, $out, $err);
    $err = gensym;
    my @cmd = (
      '/usr/bin/curl', '--proto', '=https', '--tlsv1.2',
      '--fail', '--silent', '--show-error', '--location',
      '--retry', '2', '--connect-timeout', '15',
      '--max-time', "$HTTP_TIMEOUT",
      '-A', $USER_AGENT,
      '-H', "Accept: $accept",
      '--', $url,
    );
    my $pid = open3($in, $out, $err, @cmd);
    close $in;
    local $/;
    my $body = <$out> // '';
    my $stderr = <$err> // '';
    close $out;
    close $err;
    waitpid($pid, 0);
    my $rc = $? >> 8;
    DCT::Error->throw("GitHub respondió con error ($rc).") if $rc != 0;
    return $body;
  }
  require HTTP::Tiny;
  my $http = HTTP::Tiny->new(
    agent   => $USER_AGENT,
    timeout => $HTTP_TIMEOUT,
    verify_SSL => 1,
  );
  my $res = $http->get($url, { headers => { Accept => $accept } });
  DCT::Error->throw("GitHub respondió HTTP $res->{status}.") unless $res->{success};
  return $res->{content} // '';
}

sub _release_from_payload {
  my ($payload) = @_;
  return unless ref $payload eq 'HASH';
  return if $payload->{draft};
  my $tag = defined $payload->{tag_name} ? "$payload->{tag_name}" : '';
  $tag =~ s/^\s+|\s+$//g;
  my $latest = $tag;
  $latest =~ s/^v//;
  eval { parse_version($latest); 1 } or return;
  my $assets = $payload->{assets};
  return unless ref $assets eq 'ARRAY';
  my %names = map { ("$_->{name}" => 1) } grep { ref $_ eq 'HASH' && defined $_->{name} } @$assets;
  my @required = ("dct-$latest.tar.gz", 'SHA256SUMS', 'install-dct.sh', 'VERSION');
  for my $need (@required) {
    return unless $names{$need};
  }
  return {
    latest       => $latest,
    tag          => ($tag =~ /^v/ ? $tag : "v$latest"),
    name         => ("$payload->{name}" || "DCT v$latest"),
    html_url     => ("$payload->{html_url}" || "https://github.com/$GITHUB_REPO/releases/tag/v$latest"),
    published_at => ("$payload->{published_at}" || ''),
    prerelease   => $payload->{prerelease} ? JSON::PP::true() : JSON::PP::false(),
  };
}

sub fetch_latest_release {
  my $raw = _http_get($GITHUB_API, 'application/vnd.github+json');
  my $payload = eval { decode_json($raw) };
  DCT::Error->throw('Respuesta de GitHub inválida.') unless ref $payload eq 'ARRAY';
  my $chosen;
  for my $item (@$payload) {
    my $release = _release_from_payload($item);
    next unless $release;
    if (!$chosen || version_newer($release->{latest}, $chosen->{latest})) {
      $chosen = $release;
    }
  }
  DCT::Error->throw('No hay una release usable de DCT en GitHub.') unless $chosen;
  return $chosen;
}

sub installed_version {
  my $path = '/usr/local/directadmin/plugins/dct/VERSION';
  if (open my $fh, '<', $path) {
    local $/;
    my $v = <$fh> // '';
    close $fh;
    $v =~ s/^\s+|\s+$//g;
    $v =~ s/^v//;
    return $v if $v =~ $VERSION_RE;
  }
  return DCT::VERSION;
}

sub check_for_update {
  my ($current) = @_;
  my $installed = defined $current ? "$current" : installed_version();
  $installed =~ s/^\s+|\s+$//g;
  $installed =~ s/^v//;
  parse_version($installed);
  my $latest = fetch_latest_release();
  my $available = version_newer($latest->{latest}, $installed) ? JSON::PP::true() : JSON::PP::false();
  return {
    installed        => $installed,
    latest           => $latest->{latest},
    update_available => $available,
    prerelease       => $latest->{prerelease},
    release_name     => $latest->{name},
    release_url      => $latest->{html_url},
    published_at     => $latest->{published_at},
    checked_at       => time(),
  };
}

sub _sha256_file {
  my ($path) = @_;
  open my $fh, '<:raw', $path or DCT::Error->throw('No se pudo leer el archivo descargado.');
  my $sha = Digest::SHA->new(256);
  my $buf;
  while (read($fh, $buf, 1024 * 1024)) {
    $sha->add($buf);
  }
  close $fh;
  return $sha->hexdigest;
}

sub _checksum_for {
  my ($sums_text, $filename) = @_;
  my @matches;
  for my $line (split /\n/, $sums_text) {
    my @parts = split ' ', $line;
    next unless @parts == 2;
    my ($digest, $name) = @parts;
    $name =~ s/^\*//;
    push @matches, $digest if $name eq $filename && $digest =~ /^[0-9a-f]{64}$/;
  }
  DCT::Error->throw("No hay una suma SHA-256 válida para $filename.") unless @matches == 1;
  return $matches[0];
}

sub _acquire_lock {
  my $dir = '/usr/local/directadmin/plugins/dct';
  DCT::Error->throw('DCT no está instalado en este servidor.') unless -d $dir;
  if (-e $LOCK_PATH) {
    my @st = stat($LOCK_PATH);
    my $age = time() - ($st[9] // 0);
    if ($age < $INSTALL_TIMEOUT + 60) {
      DCT::Error->throw('Ya hay una actualización de DCT en curso.');
    }
    unlink $LOCK_PATH;
  }
  sysopen(my $fh, $LOCK_PATH, O_CREAT | O_EXCL | O_WRONLY, 0600)
    or DCT::Error->throw('Ya hay una actualización de DCT en curso.');
  print {$fh} "$$";
  close $fh;
}

sub _release_lock {
  unlink $LOCK_PATH;
}

sub apply_update {
  my ($target_version, $current) = @_;
  DCT::Error->throw('Solo admin root puede actualizar DCT.') unless $> == 0;
  my $installed = defined $current ? "$current" : installed_version();
  my $target = defined $target_version ? "$target_version" : '';
  $installed =~ s/^\s+|\s+$//g; $installed =~ s/^v//;
  $target =~ s/^\s+|\s+$//g; $target =~ s/^v//;
  parse_version($installed);
  parse_version($target);
  DCT::Error->throw('La versión indicada no es más reciente que la instalada.')
    unless version_newer($target, $installed);

  my $latest = fetch_latest_release();
  DCT::Error->throw('La versión pedida ya no es la última publicada en GitHub.')
    unless $latest->{latest} eq $target;

  _acquire_lock();
  my $work = tempdir('dct-admin-update-XXXXXXXX', DIR => '/tmp', CLEANUP => 0);
  eval {
    my $base = "$RELEASE_BASE/v$target";
    my $installer = "$work/install-dct.sh";
    my $checksums = "$work/SHA256SUMS";
    {
      open my $fh, '>:raw', $installer or DCT::Error->throw('No se pudo guardar el instalador.');
      print {$fh} _http_get("$base/install-dct.sh", '*/*');
      close $fh;
    }
    {
      open my $fh, '>:raw', $checksums or DCT::Error->throw('No se pudo guardar SHA256SUMS.');
      print {$fh} _http_get("$base/SHA256SUMS", '*/*');
      close $fh;
    }
    open my $sf, '<', $checksums or DCT::Error->throw('No se pudo leer SHA256SUMS.');
    local $/;
    my $sums = <$sf> // '';
    close $sf;
    my $expected = _checksum_for($sums, 'install-dct.sh');
    my $actual = _sha256_file($installer);
    DCT::Error->throw('La verificación SHA-256 del instalador falló.')
      unless $expected eq $actual;
    chmod 0700, $installer;

    local $ENV{DCT_VERSION} = $target;
    local $ENV{DCT_INSTALL_VERSION} = $target;
    my @cmd = ('/bin/bash', $installer, $target);
    if (-x '/usr/bin/timeout') {
      @cmd = ('/usr/bin/timeout', "$INSTALL_TIMEOUT", @cmd);
    }
    my ($in, $out, $err);
    $err = gensym;
    my $pid = open3($in, $out, $err, @cmd);
    close $in;
    local $/;
    my $output = (<$out> // '') . (<$err> // '');
    close $out;
    close $err;
    waitpid($pid, 0);
    my $rc = $? >> 8;
    $output =~ s/\s+$//;
    if ($rc == 124) {
      DCT::Error->throw('La actualización superó el tiempo máximo.');
    }
    if ($rc != 0) {
      my $detail = length($output) > 800 ? substr($output, -800) : $output;
      $detail = 'sin detalle' unless length $detail;
      DCT::Error->throw("La actualización falló: $detail");
    }
    open my $vf, '<', '/usr/local/directadmin/plugins/dct/VERSION'
      or DCT::Error->throw('La actualización terminó pero VERSION no coincide.');
    chomp(my $got = <$vf> // '');
    close $vf;
    $got =~ s/\s+//g;
    DCT::Error->throw('La actualización terminó pero VERSION no coincide.')
      unless $got eq $target;
    1;
  } or do {
    my $err = $@;
    _release_lock();
    eval { remove_tree($work); 1 };
    die $err;
  };
  _release_lock();
  eval { remove_tree($work); 1 };
  return {
    ok          => JSON::PP::true(),
    installed   => $target,
    previous    => $installed,
    release_url => $latest->{html_url},
    message     => "DCT se actualizó a v$target. Recarga el panel de DirectAdmin.",
  };
}

1;
