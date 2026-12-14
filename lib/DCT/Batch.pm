package DCT::Batch;
use utf8;
use strict;
use warnings;
use DCT;
use DCT::Error;
use DCT::Scan;
use Digest::SHA qw(sha256_hex);
use Fcntl qw(:flock O_RDWR O_CREAT O_RDONLY);
use JSON::PP qw(encode_json decode_json);
use MIME::Base64 ();

# Almacén temporal JSONL (sin DBD::SQLite). Un trabajo por UID.
sub new {
  my ($class, $account) = @_;
  my $dir = '/tmp/dct-batch-' . $account->{uid};
  return bless { account => $account, directory => $dir }, $class;
}

sub _account_key {
  my ($self) = @_;
  return sha256_hex($self->{account}{username} . "\0" . $self->{account}{home});
}

sub _ensure_dir {
  my ($self) = @_;
  my $dir = $self->{directory};
  if (!-d $dir) {
    mkdir($dir, 0700) or DCT::Error->throw("No se pudo crear el almacenamiento temporal del análisis.");
  }
  my @st = lstat($dir);
  DCT::Error->throw("El almacenamiento temporal del análisis no es seguro.")
    unless @st && -d _ && !-l $dir && $st[4] == $self->{account}{uid} && !($st[2] & 077);
  return $dir;
}

sub _lock {
  my ($self) = @_;
  my $dir = $self->_ensure_dir;
  open my $lf, '>>', "$dir/lock" or DCT::Error->throw("No se pudo bloquear el análisis.");
  chmod 0600, "$dir/lock";
  my $deadline = time() + 4;
  while (1) {
    last if flock($lf, LOCK_EX | LOCK_NB);
    DCT::Error->throw("El análisis ya está procesando otro lote. Reintenta en unos segundos.")
      if time() >= $deadline;
    select(undef, undef, undef, 0.05);
  }
  $self->{lock_fh} = $lf;
}

sub _unlock {
  my ($self) = @_;
  if ($self->{lock_fh}) {
    flock($self->{lock_fh}, LOCK_UN);
    close $self->{lock_fh};
    delete $self->{lock_fh};
  }
}

sub _meta_path { $_[0]->{directory} . '/meta.json' }
sub _items_path { $_[0]->{directory} . '/items.jsonl' }

sub _load_meta {
  my ($self) = @_;
  my $path = $self->_meta_path;
  return {} unless -f $path;
  open my $fh, '<', $path or return {};
  local $/;
  my $raw = <$fh>;
  close $fh;
  my $meta = eval { decode_json($raw) };
  return ref $meta eq 'HASH' ? $meta : {};
}

sub _save_meta {
  my ($self, $meta) = @_;
  my $path = $self->_meta_path;
  my $tmp  = "$path.tmp";
  open my $fh, '>', $tmp or DCT::Error->throw("No se pudo guardar el análisis.");
  print {$fh} encode_json($meta);
  close $fh;
  chmod 0600, $tmp;
  rename $tmp, $path or DCT::Error->throw("No se pudo guardar el análisis.");
}

sub _check {
  my ($self, $token) = @_;
  my $meta = $self->{meta} // $self->_load_meta;
  DCT::Error->throw("El análisis ya no está disponible. Vuelve a analizar.")
    unless defined $token && $token =~ /^[a-f0-9]{64}$/
    && defined $meta->{token} && $token eq $meta->{token};
  DCT::Error->throw("El análisis pertenece a otra cuenta. Vuelve a analizar.")
    unless ($meta->{account_key} // '') eq $self->_account_key;
  DCT::Error->throw("El análisis venció. Vuelve a analizar.")
    if time() - ($meta->{created} // 0) > DCT::BATCH_TTL;
  $self->{meta} = $meta;
  return $meta;
}

sub status {
  my ($self) = @_;
  my $meta = $self->{meta} // $self->_load_meta;
  return {
    %$meta,
    done    => (($meta->{phase} // '') eq 'done' ? JSON::PP::true() : JSON::PP::false()),
    visited => ($meta->{files_visited} // 0) + ($meta->{mail_visited} // 0),
    account => { username => $self->{account}{username}, home => $self->{account}{home} },
    version => DCT::VERSION,
  };
}

sub start {
  my ($self) = @_;
  $self->_lock;
  eval {
    my $meta = $self->_load_meta;
    if (($meta->{token} // '') && ($meta->{phase} // '') ne 'done') {
      eval { $self->_check($meta->{token}); 1 } and do {
        $self->{meta} = $meta;
        my $st = $self->status;
        $self->_unlock;
        return $st;
      };
    }
    # Nuevo trabajo
    unlink $self->_items_path;
    require Crypt::RAND if 0;
    my $token = unpack('H*', join('', map { chr(int(rand(256))) } 1 .. 32));
    # Mejor entropía
    if (open my $rf, '<', '/dev/urandom') {
      my $buf;
      if (read($rf, $buf, 32) == 32) {
        $token = unpack('H*', $buf);
      }
      close $rf;
    }
    $meta = {
      token         => $token,
      created       => time(),
      phase         => 'running',
      account_key   => $self->_account_key,
      files_visited => 0,
      mail_visited  => 0,
      directories    => 0,
      warnings      => [],
      partial       => JSON::PP::false(),
      candidates    => 0,
      batches       => 0,
    };
    $self->_save_meta($meta);
    $self->{meta} = $meta;
    # Ejecutar un escaneo completo acotado (presupuesto similar a scan clásico ampliado).
    my $scanner = DCT::Scan->new($self->{account}, max_items => DCT::MAX_RESULTS, seconds => 90);
    my $result  = $scanner->scan;
    open my $fh, '>', $self->_items_path or DCT::Error->throw("No se pudo guardar el inventario.");
    chmod 0600, $self->_items_path;
    my $count = 0;
    for my $item (@{ $result->{items} }) {
      print {$fh} encode_json($item), "\n";
      $count++;
      last if $count >= DCT::MAX_RESULTS;
    }
    close $fh;
    $meta->{phase}         = 'done';
    $meta->{files_visited} = $result->{visited};
    $meta->{candidates}    = $count;
    $meta->{warnings}      = $result->{warnings};
    $meta->{partial}       = $result->{partial};
    $meta->{batches}       = 1;
    $self->_save_meta($meta);
    $self->{meta} = $meta;
    my $st = $self->status;
    $self->_unlock;
    return $st;
  } or do {
    my $err = $@;
    $self->_unlock;
    die $err;
  };
}

sub step {
  my ($self, $token) = @_;
  $self->_lock;
  eval {
    $self->_check($token);
    # El escaneo actual completa en start(); step es no-op si ya terminó.
    my $st = $self->status;
    $self->_unlock;
    return $st;
  } or do {
    my $err = $@;
    $self->_unlock;
    die $err;
  };
}

sub results {
  my ($self, $token, $offset) = @_;
  $offset //= 0;
  $self->_lock;
  my $out;
  eval {
    my $meta = $self->_check($token);
    DCT::Error->throw("Completa el análisis antes de revisar los resultados.")
      unless ($meta->{phase} // '') eq 'done';
    DCT::Error->throw("Página de resultados inválida.")
      unless defined $offset && $offset =~ /^\d+$/ && $offset <= DCT::MAX_RESULTS;
    $offset = int($offset);
    open my $fh, '<', $self->_items_path or DCT::Error->throw("Inventario no disponible.");
    my @items;
    my $idx = 0;
    while (my $line = <$fh>) {
      if ($idx >= $offset && @items < DCT::PAGE_SIZE) {
        my $item = eval { decode_json($line) };
        push @items, $item if ref $item eq 'HASH';
      }
      $idx++;
      last if $idx > $offset + DCT::PAGE_SIZE;
    }
    close $fh;
    my $following = $offset + scalar(@items);
    $out = {
      items       => \@items,
      next_offset => ($following < ($meta->{candidates} // 0) ? $following : undef),
      scan        => $self->status,
    };
    $self->_unlock;
    1;
  } or do {
    my $err = $@;
    $self->_unlock;
    die $err;
  };
  return $out;
}

sub approved {
  my ($self, $token, $requested) = @_;
  $self->_lock;
  my @items;
  eval {
    my $meta = $self->_check($token);
    DCT::Error->throw("Completa el análisis antes de eliminar.")
      unless ($meta->{phase} // '') eq 'done';
    DCT::Error->throw("Selección inválida.")
      unless ref $requested eq 'ARRAY' && @$requested >= 1 && @$requested <= DCT::MAX_DELETE;
    my %want = map {
      DCT::Error->throw("Selección inválida.") unless ref $_ eq 'HASH' && defined $_->{id};
      ($_->{id} => $_)
    } @$requested;
    open my $fh, '<', $self->_items_path or DCT::Error->throw("Inventario no disponible.");
    my %found;
    while (my $line = <$fh>) {
      my $item = eval { decode_json($line) };
      next unless ref $item eq 'HASH' && $want{ $item->{id} };
      DCT::Error->throw("La selección no coincide con el análisis. Vuelve a analizar.")
        unless DCT::Scan::same_item($want{ $item->{id} }, $item);
      DCT::Error->throw($item->{reason}) unless $item->{selectable};
      $found{ $item->{id} } = $item;
    }
    close $fh;
    for my $id (keys %want) {
      DCT::Error->throw("La selección no coincide con el análisis. Vuelve a analizar.")
        unless $found{$id};
      push @items, $found{$id};
    }
    $self->_unlock;
    1;
  } or do {
    my $err = $@;
    $self->_unlock;
    die $err;
  };
  return \@items;
}

1;
