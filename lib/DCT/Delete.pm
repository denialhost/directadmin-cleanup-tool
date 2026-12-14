package DCT::Delete;
use utf8;
use strict;
use warnings;
use DCT;
use DCT::Account;
use DCT::Audit;
use DCT::Error;
use DCT::Path;
use DCT::Quota;
use DCT::Scan;

sub delete_selected {
  my (%opts) = @_;
  my $account     = $opts{account} or DCT::Error->throw("Cuenta requerida.");
  my $requested   = $opts{items};
  my $confirm     = $opts{confirm};
  my $backups_ack = $opts{backups_ack};
  my $mail_cutoff = $opts{mail_cutoff};
  my $actor       = $opts{actor};
  my $via         = $opts{via} // 'user';
  my $inventory   = $opts{inventory};  # optional prebuilt

  DCT::Error->throw("Escribe ELIMINAR para confirmar el borrado permanente.")
    unless defined $confirm && $confirm eq 'ELIMINAR';
  DCT::Error->throw("Selecciona entre 1 y " . DCT::MAX_DELETE . " elementos por operación.")
    unless ref $requested eq 'ARRAY' && @$requested >= 1 && @$requested <= DCT::MAX_DELETE;
  for my $item (@$requested) {
    DCT::Error->throw("Selección inválida.")
      unless ref $item eq 'HASH' && defined $item->{id} && !ref $item->{id};
  }
  my %ids;
  for my $item (@$requested) {
    DCT::Error->throw("La selección contiene elementos duplicados.") if $ids{ $item->{id} }++;
  }

  $actor //= ($via eq 'admin' || $via eq 'reseller') ? "$via:" . (DCT::Account::remote_user() || 'unknown')
    : "user:" . $account->{username};

  my $before = DCT::Quota::get_quota($account);
  $inventory //= DCT::Scan->new($account)->scan;
  my %current = map { $_->{id} => $_ } @{ $inventory->{items} // [] };

  my (@deleted, @failed);
  for my $req (@$requested) {
    my $item = $current{ $req->{id} };
    eval {
      DCT::Error->throw("El elemento cambió o ya no está disponible. Vuelve a analizar.")
        unless $item && DCT::Scan::same_item($req, $item);
      DCT::Error->throw($item->{reason}) unless $item->{selectable};
      if (($item->{category} // '') eq 'backups' && !$backups_ack) {
        DCT::Error->throw("Debes confirmar que revisaste los respaldos seleccionados.");
      }
      if (($item->{category} // '') eq 'mail_date') {
        DCT::Error->throw("El mensaje no cumple el límite de fecha confirmado.")
          if !defined $mail_cutoff || ($item->{modified_at} // 0) >= $mail_cutoff;
      }
      # Archivos y correo: unlink seguro con huella (sin UAPI; DA no tiene expunge GUID).
      DCT::Path::unlink_relative($account, $item->{relative_path}, $item->{fingerprint});
      push @deleted, $item;
      1;
    } or do {
      my $err = "$@";
      $err =~ s/\s+$//;
      push @failed, {
        id            => $req->{id},
        path          => $req->{relative_path} // ($item ? $item->{relative_path} : ''),
        relative_path => ($item ? $item->{relative_path} : ($req->{relative_path} // '')),
        error         => "$err",
        category      => ($item ? $item->{category} : '') // '',
        bytes         => ($item ? $item->{reclaimable_bytes} : 0) // 0,
      };
    };
  }

  my @warnings = @{ $inventory->{warnings} // [] };
  my @audit;
  for my $item (@deleted) {
    push @audit, {
      id => $item->{id}, category => $item->{category}, relative_path => $item->{relative_path},
      bytes => $item->{reclaimable_bytes}, result => 'deleted',
    };
  }
  for my $row (@failed) {
    push @audit, {
      id => $row->{id}, category => $row->{category}, relative_path => $row->{relative_path} || $row->{path},
      bytes => $row->{bytes}, result => 'failed', error => $row->{error},
    };
  }
  if (@audit) {
    eval { DCT::Audit::append_events($account, \@audit, $actor, $via); 1 }
      or push @warnings, "$@";
  }

  my $cache = DCT::Quota::refresh_disk_usage();
  my $after = DCT::Quota::get_quota($account);
  my $delta;
  if (defined $before->{used_bytes} && defined $after->{used_bytes}) {
    $delta = $before->{used_bytes} - $after->{used_bytes};
  }
  my $est = 0;
  $est += $_->{reclaimable_bytes} for @deleted;
  return {
    deleted_ids                 => [ map { $_->{id} } @deleted ],
    failed                      => [ map { { id => $_->{id}, path => $_->{path} || $_->{relative_path}, error => $_->{error} } } @failed ],
    estimated_removed_bytes     => $est,
    quota_before                => $before,
    quota                       => $after,
    observed_quota_delta_bytes  => $delta,
    cache_refresh               => $cache,
    warnings                    => \@warnings,
  };
}

1;
