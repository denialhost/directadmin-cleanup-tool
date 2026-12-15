package DCT::Mail;
use utf8;
use strict;
use warnings;
use DCT::Delete;
use DCT::Error;
use DCT::I18N qw(t);
use DCT::Quota;
use DCT::Scan;

sub _mail_confirm_ok {
  my ($confirm) = @_;
  return 0 unless defined $confirm;
  return 1 if $confirm eq 'DELETE MAIL' || $confirm eq 'ELIMINAR CORREOS';
  return 1 if $confirm eq t('confirm_mail_word');
  return 0;
}
use Time::Local qw(timegm_nocheck);

my %SCOPES = map { $_ => 1 } qw(spam_trash all);

sub normalize_cutoff {
  my ($value) = @_;
  DCT::Error->throw("Selecciona una fecha límite.") unless ref $value eq 'HASH';
  my $text   = $value->{date};
  my $offset = $value->{utc_offset_minutes};
  my $hour   = $value->{start_hour} // 0;
  my $minute = $value->{start_minute} // 0;
  DCT::Error->throw("La fecha debe tener el formato AAAA-MM-DD.")
    unless defined $text && $text =~ /^\d{4}-\d{2}-\d{2}$/;
  DCT::Error->throw("La zona horaria de la fecha no es válida.")
    unless defined $offset && $offset =~ /^-?\d+$/ && $offset >= -840 && $offset <= 840;
  DCT::Error->throw("El inicio del día no es válido.")
    unless $hour =~ /^\d+$/ && $minute =~ /^\d+$/ && $hour <= 23 && $minute <= 59;
  my ($y, $m, $d) = map { int($_) } split /-/, $text;
  my $epoch;
  eval {
    # Interpretar fecha local del navegador: epoch UTC = local - offset.
    my $utc = timegm_nocheck(0, $minute, $hour, $d, $m - 1, $y - 1900);
    $epoch = $utc - (int($offset) * 60);
    1;
  } or DCT::Error->throw("La fecha límite no es válida.");
  DCT::Error->throw("La fecha límite debe estar en el pasado o ser el día de hoy.")
    unless defined $epoch && $epoch >= 0 && $epoch <= time();
  return {
    date                => $text,
    utc_offset_minutes  => int($offset),
    epoch               => int($epoch),
    start_hour          => int($hour),
    start_minute        => int($minute),
  };
}

sub checked_accounts {
  my ($account, $addresses) = @_;
  DCT::Error->throw("Selecciona entre 1 y 100 cuentas de correo distintas.")
    unless ref $addresses eq 'ARRAY'
    && @$addresses >= 1
    && @$addresses <= 100;
  my %seen;
  for my $a (@$addresses) {
    DCT::Error->throw("Selecciona entre 1 y 100 cuentas de correo distintas.")
      unless defined $a && !ref $a && !$seen{$a}++;
  }
  my $allowed = { map { $_->{address} => 1 } @{ DCT::Scan::list_mail_accounts($account) } };
  for my $a (@$addresses) {
    DCT::Error->throw("Una cuenta seleccionada no pertenece a tu usuario.")
      unless $allowed->{$a};
  }
  return $addresses;
}

sub checked_scope {
  my ($scope) = @_;
  DCT::Error->throw("Selecciona spam y papelera o todas las carpetas.")
    unless defined $scope && $SCOPES{$scope};
  return $scope;
}

sub preview_mail_by_date {
  my ($account, $addresses, $cutoff, $scope) = @_;
  $cutoff    = normalize_cutoff($cutoff);
  $scope     = checked_scope($scope);
  $addresses = checked_accounts($account, $addresses);
  my $scanner = DCT::Scan->new(
    $account,
    addresses   => $addresses,
    mail_cutoff => $cutoff->{epoch},
    scope       => $scope,
  );
  my $result = $scanner->scan;
  # Resúmenes por cuenta
  my @items = grep { $_->{selectable} } @{ $result->{items} };
  my @summaries;
  for my $address (@$addresses) {
    my @rows = grep { ($_->{account} // '') eq $address } @items;
    my %folders;
    for my $item (@rows) {
      my $name = $item->{mailbox} // '';
      $folders{$name}{messages}++;
      $folders{$name}{bytes} += $item->{reclaimable_bytes};
    }
    push @summaries, {
      address         => $address,
      messages        => scalar(@rows),
      estimated_bytes => do { my $s = 0; $s += $_->{reclaimable_bytes} for @rows; $s },
      folders         => [ map { { name => $_, messages => $folders{$_}{messages}, bytes => $folders{$_}{bytes} } } sort keys %folders ],
    };
  }
  if ($result->{partial}) {
    push @{ $result->{warnings} },
      'Vista previa parcial: solo se eliminarán los mensajes identificados aquí. Vuelve a analizar después para continuar.';
  }
  return {
    items           => \@items,
    accounts        => \@summaries,
    cutoff          => $cutoff,
    scope           => $scope,
    messages        => scalar(@items),
    estimated_bytes => do { my $s = 0; $s += $_->{reclaimable_bytes} for @items; $s },
    partial         => $result->{partial},
    warnings        => $result->{warnings},
    scanned_at      => $result->{scanned_at},
    visited         => $result->{visited},
    quota           => DCT::Quota::get_quota($account),
  };
}

sub delete_mail_by_date {
  my (%opts) = @_;
  my $account          = $opts{account};
  my $requested        = $opts{items};
  my $cutoff           = $opts{cutoff};
  my $scope            = $opts{scope};
  my $confirm          = $opts{confirm};
  my $irreversible_ack = $opts{irreversible_ack};
  my $all_folders_ack  = $opts{all_folders_ack};
  my $actor            = $opts{actor};
  my $via              = $opts{via} // 'user';

  DCT::Error->throw(t('err_confirm_mail'))
    unless _mail_confirm_ok($confirm) && $irreversible_ack;
  $cutoff = normalize_cutoff($cutoff);
  $scope  = checked_scope($scope);
  if ($scope eq 'all' && !$all_folders_ack) {
    DCT::Error->throw("Confirma que el alcance incluye recibidos, enviados, borradores y otras carpetas.");
  }
  DCT::Error->throw("La selección de mensajes no es válida (máximo 250 por lote).")
    unless ref $requested eq 'ARRAY' && @$requested >= 1 && @$requested <= 250;
  for my $i (@$requested) {
    DCT::Error->throw("La selección de mensajes no es válida (máximo 250 por lote).")
      unless ref $i eq 'HASH' && defined $i->{account};
  }
  my %addrs = map { $_->{account} => 1 } @$requested;
  checked_accounts($account, [ sort keys %addrs ]);

  my $inventory = DCT::Scan->new(
    $account,
    addresses   => [ sort keys %addrs ],
    mail_cutoff => $cutoff->{epoch},
    scope       => $scope,
  )->scan;

  return DCT::Delete::delete_selected(
    account     => $account,
    items       => $requested,
    confirm     => 'ELIMINAR',
    mail_cutoff => $cutoff->{epoch},
    actor       => $actor,
    via         => $via,
    inventory   => $inventory,
  );
}

1;
