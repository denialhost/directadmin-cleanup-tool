package DCT::HTTP;
use utf8;
use strict;
use warnings;
use DCT::Error;
use JSON::PP;
use Digest::SHA qw(sha256_hex);

my $JSON = JSON::PP->new->utf8->ascii(1)->allow_nonref(1);

# Páginas .html: DirectAdmin inserta stdout en el skin; NO imprimir Content-Type.
sub print_html {
  my ($body) = @_;
  binmode STDOUT, ':encoding(UTF-8)';
  print $body;
}

# Endpoints .raw: respuesta HTTP completa con status line (si no → 502).
sub print_raw {
  my (%opts) = @_;
  my $status  = $opts{status}  // '200 OK';
  my $type    = $opts{type}    // 'application/json; charset=utf-8';
  my $body    = $opts{body}    // '';
  my $extra   = $opts{headers} // [];
  if (ref $body) {
    $body = $JSON->encode($body);
  }
  elsif (utf8::is_utf8($body)) {
    utf8::encode($body);
  }
  my @lines = (
    "HTTP/1.1 $status",
    "Content-Type: $type",
    'Cache-Control: no-store',
    'X-Content-Type-Options: nosniff',
    'Content-Length: ' . length($body),
    @$extra,
    '',
    $body,
  );
  binmode STDOUT;
  print join("\r\n", @lines[0 .. $#lines - 1], '') . $lines[-1];
}

sub json_error {
  my ($status, $message) = @_;
  print_raw(status => $status, body => { error => "$message" });
}

# DirectAdmin entrega el cuerpo POST en la variable de entorno POST; si es mayor
# que MAX_ENV_LEN pone POST=stdin=true y el cuerpo llega por STDIN.
sub read_body {
  my $max = 1_048_576;
  my $post = $ENV{POST};
  if (defined $post && length $post && $post ne 'stdin=true') {
    DCT::Error->throw("Solicitud inválida.") if length($post) > $max;
    return $post;
  }
  my $length = $ENV{CONTENT_LENGTH};
  # DirectAdmin omits POST (and may stream the body on stdin) when the body is larger than its env limit.
  my $no_post_var = !defined $post && ($ENV{REQUEST_METHOD} // '') eq 'POST';
  if ((defined $post && $post eq 'stdin=true') || $no_post_var || (defined $length && $length =~ /^\d+$/ && $length > 0)) {
    DCT::Error->throw("Solicitud inválida.") if defined $length && $length =~ /^\d+$/ && $length > $max;
    binmode STDIN;
    my $body = '';
    # Never block forever if DirectAdmin does not close stdin: stop after 3s without data.
    my $want = (defined $length && $length =~ /^\d+$/ && $length > 0) ? $length : undef;
    while (length($body) <= $max) {
      last if defined $want && length($body) >= $want;
      my $rin = '';
      vec($rin, fileno(STDIN), 1) = 1;
      my $ready = select(my $rout = $rin, undef, undef, 3);
      last unless $ready && $ready > 0;
      my $n = sysread(STDIN, my $chunk, 65536);
      last unless $n;
      $body .= $chunk;
    }
    DCT::Error->throw("Solicitud inválida.") if length($body) > $max;
    return $body;
  }
  return '';
}

sub parse_query {
  my $qs = $ENV{QUERY_STRING} // '';
  $qs =~ s/&amp;/&/g;   # DirectAdmin puede pasar la query con entidades HTML
  my %params;
  for my $pair (split /&/, $qs) {
    my ($k, $v) = split /=/, $pair, 2;
    next unless defined $k;
    $v //= '';
    for ($k, $v) {
      tr/+/ /;
      s/%([0-9A-Fa-f]{2})/chr(hex($1))/eg;
    }
    $params{$k} = $v;
  }
  return \%params;
}

# DirectAdmin NO pasa CONTENT_TYPE ni cabeceras personalizadas (X-DCT-Request,
# Origin, Sec-Fetch-Site) a los scripts: solo QUERY_STRING, POST, HTTP_COOKIE,
# HTTP_HOST, HTTP_REFERER, SESSION_ID, SESSION_KEY, USERNAME, etc.
# Anti-CSRF: token ligado a la sesión (SESSION_ID/SESSION_KEY) que la página
# incrusta y el JS reenvía en ?csrf=; más Referer del mismo host si viene.
sub csrf_token {
  my $sid = $ENV{SESSION_ID} // '';
  my $key = $ENV{SESSION_KEY} // '';
  my $usr = $ENV{USERNAME} // $ENV{REMOTE_USER} // '';
  return '' unless length $sid && length $key && length $usr;
  return sha256_hex(join("\0", 'dct-csrf-v1', $sid, $key, $usr));
}

sub api_url {
  my ($via) = @_;
  my $base = $via eq 'admin' ? '/CMD_PLUGINS_ADMIN'
           : $via eq 'reseller' ? '/CMD_PLUGINS_RESELLER'
           : '/CMD_PLUGINS';
  return "$base/dct/api.raw";
}

sub check_post {
  DCT::Error->throw("Esta operación requiere POST.")
    unless ($ENV{REQUEST_METHOD} // '') eq 'POST';
  my $site = $ENV{HTTP_SEC_FETCH_SITE} // '';
  DCT::Error->throw("La solicitud debe proceder del mismo origen.")
    if $site eq 'cross-site' || $site eq 'same-site';
  my $ref = $ENV{HTTP_REFERER};
  if (defined $ref && length $ref) {
    my ($rhost) = $ref =~ m{^https?://([^/?#]+)}i;
    my $host = $ENV{HTTP_HOST} // '';
    DCT::Error->throw("El origen de la solicitud no coincide con la sesión.")
      unless defined $rhost && length $host && lc($rhost) eq lc($host);
  }
  my $expected = csrf_token();
  DCT::Error->throw("Sesión no válida. Abre el plugin desde DirectAdmin.") unless length $expected;
  my $given = parse_query()->{csrf} // '';
  DCT::Error->throw("Solicitud inválida. Abre el plugin desde DirectAdmin.")
    unless length($given) == length($expected);
  my $diff = 0;
  for my $i (0 .. length($expected) - 1) {
    $diff |= ord(substr($given, $i, 1)) ^ ord(substr($expected, $i, 1));
  }
  DCT::Error->throw("Solicitud inválida. Abre el plugin desde DirectAdmin.") if $diff;
}

sub decode_json_body {
  my ($raw) = @_;
  # Preferred format: application/x-www-form-urlencoded with payload=<json> (what DirectAdmin passes reliably).
  if ($raw =~ /^\s*payload=/ || $raw =~ /(?:^|&(?:amp;)?)payload=/) {
    (my $r = $raw) =~ s/&amp;/&/g;
    for my $pair (split /&/, $r) {
      my ($k, $v) = split /=/, $pair, 2;
      next unless defined $k && $k eq 'payload';
      $v //= '';
      $v =~ tr/+/ /;
      $v =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/eg;
      $raw = $v;
      last;
    }
  }
  my $payload = eval { $JSON->decode($raw) };
  if (!ref $payload && $raw =~ /&(?:quot|amp|lt|gt|#39|#x27);/) {
    # DirectAdmin puede pasar POST con entidades HTML.
    my $r = $raw;
    $r =~ s/&quot;/"/g; $r =~ s/&#39;|&#x27;/'/g; $r =~ s/&lt;/</g; $r =~ s/&gt;/>/g; $r =~ s/&amp;/&/g;
    $payload = eval { $JSON->decode($r) };
  }
  DCT::Error->throw("Solicitud inválida.") unless ref $payload eq 'HASH';
  return $payload;
}

sub plugin_root {
  my $file = (caller(0))[1] // __FILE__;
  # admin/api.raw → plugin root
  require File::Basename;
  require File::Spec;
  my $dir = File::Basename::dirname($file);
  # .../admin or .../user or .../reseller
  return File::Basename::dirname($dir);
}

sub load_asset {
  my ($root, $name) = @_;
  DCT::Error->throw("Recurso no disponible.")
    unless $name =~ m{\A[a-zA-Z0-9._-]+\z};
  my $path = File::Spec->catfile($root, 'assets', $name);
  $path = File::Spec->catfile($root, 'images', $name) unless -f $path;
  open my $fh, '<:raw', $path or DCT::Error->throw("Recurso no disponible.");
  local $/;
  my $data = <$fh>;
  close $fh;
  return $data;
}

1;
