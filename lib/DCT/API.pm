package DCT::API;
use utf8;
use strict;
use warnings;
use DCT;
use DCT::Account;
use DCT::Audit;
use DCT::Batch;
use DCT::Delete;
use DCT::Error;
use DCT::HTTP;
use DCT::Mail;
use DCT::Quota;
use DCT::Scan;
use DCT::UI;
use DCT::Update;

sub handle_page {
  my (%opts) = @_;
  my $via   = $opts{via} // 'user';
  my $mode  = $opts{mode} // 'user';  # user | admin
  eval {
    # Solo validar sesión; la página no necesita target todavía.
    my $remote = DCT::Account::remote_user();
    DCT::Error->throw("Sesión no autenticada.") unless length $remote;
    if ($via eq 'admin') {
      DCT::Error->throw("DCT admin requiere sesión administrativa.")
        unless $> == 0 || _is_admin_user($remote);
    }
    my $html = DCT::UI::render_page(mode => $mode, via => $via, version => DCT::VERSION);
    DCT::HTTP::print_html($html);
    1;
  } or do {
    my $err = "$@";
    $err =~ s/\s+$//;
    DCT::HTTP::print_html("<p>No se pudo cargar DCT: "
        . _escape($err)
        . "</p>");
  };
}

sub _escape {
  my ($s) = @_;
  $s =~ s/&/&amp;/g;
  $s =~ s/</&lt;/g;
  $s =~ s/>/&gt;/g;
  $s =~ s/"/&quot;/g;
  return $s;
}

sub _is_admin_user {
  my ($user) = @_;
  my $conf = DCT::Account::read_user_conf($user);
  return ($conf->{usertype} // '') eq 'admin';
}

sub handle_api {
  my (%opts) = @_;
  my $via = $opts{via} // 'user';
  my $query = DCT::HTTP::parse_query();
  my $action = $query->{action} // '';

  eval {
    # Identidad: siempre desde el entorno de DirectAdmin (USERNAME), nunca desde la query.
    my $remote = DCT::Account::remote_user();
    DCT::Error->throw("Sesión no autenticada.") unless length $remote;
    DCT::Error->throw("Solo admin puede usar este nivel.")
      if $via eq 'admin' && !_is_admin_user($remote);

    # Actualizaciones: solo admin/root, sin impersonar otra cuenta.
    if ($via eq 'admin' && $action eq 'update_check' && ($ENV{REQUEST_METHOD} // 'GET') eq 'GET') {
      DCT::Error->throw("Solo admin root puede comprobar actualizaciones.") unless $> == 0;
      return DCT::HTTP::print_raw(body => DCT::Update::check_for_update());
    }
    if ($via eq 'admin' && $action eq 'update_apply') {
      DCT::Error->throw("Solo admin root puede actualizar DCT.") unless $> == 0;
      DCT::HTTP::check_post();
      my $raw = DCT::HTTP::read_body();
      DCT::Error->throw("El tamaño de la solicitud no es válido.")
        unless length($raw) > 0 && length($raw) <= 1_048_576;
      my $payload = DCT::HTTP::decode_json_body($raw);
      DCT::Error->throw("Confirma la actualización para continuar.")
        unless $payload->{confirm};
      return DCT::HTTP::print_raw(body => DCT::Update::apply_update($payload->{version}));
    }

    if ($action eq 'accounts' && ($via eq 'admin' || $via eq 'reseller')
      && ($ENV{REQUEST_METHOD} // 'GET') eq 'GET')
    {
      if ($via eq 'admin') {
        DCT::Error->throw("Solo admin root puede listar todas las cuentas.") unless $> == 0;
      }
      my $accounts = DCT::Account->list_accounts_for(via => $via);
      return DCT::HTTP::print_raw(body => { accounts => $accounts, version => DCT::VERSION });
    }

    my $target = $query->{user} // '';
    my $account;
    if (($via eq 'admin' || $via eq 'reseller') && length $target) {
      $account = DCT::Account->resolve(via => $via, target => $target);
      # Como root, leer antes de bajar privilegios lo que el usuario no puede leer (my.cnf de DA).
      DCT::Quota::preload_databases($account) if $action eq 'storage' || $action eq 'refresh';
      $account->drop_privileges;
    }
    else {
      # Nivel usuario: proceso debe ser el propio usuario.
      if ($via eq 'admin' || $via eq 'reseller') {
        # Acciones de listado ya manejadas; el resto requiere ?user=
        DCT::Error->throw("Indica una cuenta de DirectAdmin válida.")
          unless $action eq '';
      }
      $account = DCT::Account->resolve(via => 'user');
    }

    my $method = $ENV{REQUEST_METHOD} // 'GET';

    if ($action eq 'quota' && $method eq 'GET') {
      return DCT::HTTP::print_raw(body => {
        quota   => DCT::Quota::get_quota($account),
        account => { username => $account->{username} },
      });
    }
    if ($action eq 'storage' && $method eq 'GET') {
      return DCT::HTTP::print_raw(body => { storage => DCT::Quota::get_storage($account) });
    }
    if ($action eq 'scan' && $method eq 'GET') {
      my $result = DCT::Scan->new($account)->scan;
      $result->{quota} = DCT::Quota::get_quota($account);
      return DCT::HTTP::print_raw(body => $result);
    }
    if ($action eq 'audit_months' && $method eq 'GET') {
      return DCT::HTTP::print_raw(body => { months => DCT::Audit::list_months($account) });
    }
    if ($action eq 'audit_read' && $method eq 'GET') {
      return DCT::HTTP::print_raw(body => DCT::Audit::read_month($account, $query->{month}));
    }
    if ($action eq 'mail_accounts' && $method eq 'GET') {
      return DCT::HTTP::print_raw(body => { accounts => DCT::Scan::list_mail_accounts($account) });
    }
    if ($action eq 'refresh') {
      DCT::HTTP::check_post();
      my $raw = DCT::HTTP::read_body();
      my $payload = length($raw) ? DCT::HTTP::decode_json_body($raw) : {};
      my $refresh = DCT::Quota::refresh_disk_usage();
      return DCT::HTTP::print_raw(body => {
        cache_refresh => $refresh,
        quota         => DCT::Quota::get_quota($account),
        storage       => DCT::Quota::get_storage($account),
      });
    }
    if ($action eq 'scan_start' || $action eq 'scan_step' || $action eq 'scan_results'
      || $action eq 'delete' || $action eq 'mail_preview' || $action eq 'mail_delete')
    {
      DCT::HTTP::check_post();
      my $raw = DCT::HTTP::read_body();
      DCT::Error->throw("La solicitud no llegó completa a DirectAdmin (vacía o demasiado grande). Vuelve a intentarlo con menos elementos.")
        unless length($raw) > 0 && length($raw) <= 1_048_576;
      my $payload = DCT::HTTP::decode_json_body($raw);
      my $actor =
          ($via eq 'admin' || $via eq 'reseller')
        ? "$via:" . (DCT::Account::remote_user() || 'unknown')
        : "user:" . $account->{username};

      if ($action eq 'scan_start') {
        my $job = DCT::Batch->new($account);
        return DCT::HTTP::print_raw(body => { scan => $job->start, quota => DCT::Quota::get_quota($account) });
      }
      if ($action eq 'scan_step') {
        my $job = DCT::Batch->new($account);
        return DCT::HTTP::print_raw(body => { scan => $job->step($payload->{token}) });
      }
      if ($action eq 'scan_results') {
        my $job = DCT::Batch->new($account);
        my $result = $job->results($payload->{token}, $payload->{offset} // 0);
        $result->{quota} = DCT::Quota::get_quota($account) if !($payload->{offset} // 0);
        return DCT::HTTP::print_raw(body => $result);
      }
      if ($action eq 'delete') {
        if ($payload->{analysis_token}) {
          my $job = DCT::Batch->new($account);
          my $approved = $job->approved($payload->{analysis_token}, $payload->{items});
          # Revalidar huellas sin re-escanear todo el home.
          my $inventory = { items => $approved, warnings => [] };
          return DCT::HTTP::print_raw(body => DCT::Delete::delete_selected(
            account   => $account,
            items     => $payload->{items},
            confirm   => $payload->{confirm},
            backups_ack => $payload->{backups_ack},
            actor     => $actor,
            via       => $via,
            inventory => $inventory,
          ));
        }
        return DCT::HTTP::print_raw(body => DCT::Delete::delete_selected(
          account     => $account,
          items       => $payload->{items},
          confirm     => $payload->{confirm},
          backups_ack => $payload->{backups_ack},
          actor       => $actor,
          via         => $via,
        ));
      }
      if ($action eq 'mail_preview') {
        return DCT::HTTP::print_raw(body => DCT::Mail::preview_mail_by_date(
          $account, $payload->{accounts}, $payload->{cutoff}, $payload->{scope},
        ));
      }
      if ($action eq 'mail_delete') {
        return DCT::HTTP::print_raw(body => DCT::Mail::delete_mail_by_date(
          account          => $account,
          items            => $payload->{items},
          cutoff           => $payload->{cutoff},
          scope            => $payload->{scope},
          confirm          => $payload->{confirm},
          irreversible_ack => $payload->{irreversible_ack},
          all_folders_ack  => $payload->{all_folders_ack},
          actor            => $actor,
          via              => $via,
        ));
      }
    }

    return DCT::HTTP::print_raw(status => '404 Not Found', body => { error => 'Operación no disponible.' });
  } or do {
    my $err = $@;
    if (ref $err && $err->isa('DCT::Error') || (ref $err eq 'DCT::Error')) {
      return DCT::HTTP::json_error('400 Bad Request', "$err");
    }
    if (!ref $err && $err =~ /DCT::Error/) {
      # stringified
    }
    my $msg = "$err";
    $msg =~ s/\s+$//;
    if ($msg =~ /CleanupError|DCT::Error|Selecciona|Confirma|Escribe|inválid|no válido|no coincide|no pertenece|no está|No se pudo|Solo |Sesión|Indica|Cuenta|Ruta|Análisis|Mes |Actor |Origen |Límite |El /i) {
      return DCT::HTTP::json_error('400 Bad Request', $msg);
    }
    return DCT::HTTP::json_error(
      '500 Internal Server Error',
      'No se pudo completar la operación. Vuelve a analizar o contacta al administrador.'
    );
  };
}

1;
