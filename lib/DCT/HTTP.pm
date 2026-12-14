package DCT::HTTP;
use utf8;
use strict;
use warnings;
use DCT::Error;
use JSON::PP;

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

sub read_body {
  my $length = $ENV{CONTENT_LENGTH};
  $length = '0' if !defined $length || $length eq '';
  DCT::Error->throw("Solicitud inválida.") unless $length =~ /^\d+$/ && $length <= 1_048_576;
  $length = int($length);
  my $body = '';
  while (length($body) < $length) {
    my $n = read(STDIN, my $chunk, $length - length($body));
    DCT::Error->throw("El cuerpo de la solicitud está incompleto.") unless $n;
    $body .= $chunk;
  }
  return $body;
}

sub parse_query {
  my $qs = $ENV{QUERY_STRING} // '';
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

sub check_post {
  DCT::Error->throw("Esta operación requiere POST.")
    unless ($ENV{REQUEST_METHOD} // '') eq 'POST';
  my $ctype = $ENV{CONTENT_TYPE} // '';
  $ctype = (split /;/, $ctype)[0];
  $ctype =~ s/^\s+|\s+$//g;
  DCT::Error->throw("Solicitud inválida. Abre el plugin desde DirectAdmin.")
    unless $ctype eq 'application/json' && ($ENV{HTTP_X_DCT_REQUEST} // '') eq '1';
  my $site = $ENV{HTTP_SEC_FETCH_SITE} // '';
  DCT::Error->throw("La solicitud debe proceder del mismo origen.")
    if $site eq 'cross-site' || $site eq 'same-site';
  my $origin = $ENV{HTTP_ORIGIN};
  if (defined $origin && length $origin) {
    my $host = $ENV{HTTP_HOST} // '';
    my $https = ($ENV{HTTPS} // '') =~ /^(?:on|1)$/i
      || ($ENV{SERVER_PORT} // '') eq '2222'
      || ($ENV{HTTP_X_FORWARDED_PROTO} // '') eq 'https';
    my $expected = ($https ? 'https' : 'http') . '://' . $host;
    DCT::Error->throw("El origen de la solicitud no coincide con la sesión.")
      unless $origin eq $expected;
  }
}

sub decode_json_body {
  my ($raw) = @_;
  my $payload = eval { $JSON->decode($raw) };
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
