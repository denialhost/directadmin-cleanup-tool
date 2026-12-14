package DCT::UI;
use utf8;
use strict;
use warnings;
use File::Basename qw(dirname);
use File::Spec;

sub _root {
  # lib/DCT/UI.pm → plugin root
  return dirname(dirname(dirname(File::Spec->rel2abs(__FILE__))));
}

sub _read {
  my ($path) = @_;
  open my $fh, '<:raw', $path or return '';
  local $/;
  my $data = <$fh>;
  close $fh;
  $data //= '';
  # Assets are UTF-8: decode to characters so print_html (:encoding(UTF-8)) encodes exactly once.
  utf8::decode($data);
  return $data;
}

sub _read_bytes {
  my ($path) = @_;
  open my $fh, '<:raw', $path or return '';
  local $/;
  my $data = <$fh>;
  close $fh;
  return $data // '';
}

sub _inline_css {
  my $css = _read(File::Spec->catfile(_root(), 'assets', 'styles.css'));
  # Evitar que el contenido cierre el bloque style (ZWSP tras 'style').
  $css =~ s#</style#</style\x{200b}#gi;
  return $css;
}

sub _inline_js {
  my ($name) = @_;
  my $js = _read(File::Spec->catfile(_root(), 'assets', $name));
  $js =~ s#</script#</script\x{200b}#gi;
  return $js;
}

sub _icon_data_uri {
  my $svg = _read_bytes(File::Spec->catfile(_root(), 'images', 'icon.svg'));
  $svg =~ s/\s+/ /g;
  require MIME::Base64;
  return 'data:image/svg+xml;base64,' . MIME::Base64::encode_base64($svg, '');
}

sub _user_main_html {
  my (%opts) = @_;
  my $chip = $opts{chip} // 'Usuario';
  my $crumb = $opts{crumb} // '<span>DirectAdmin</span><span>›</span><span>Archivos</span><span>›</span><strong>Limpieza de espacio</strong><a class="mail-shortcut" href="#mail-cleanup">Correos por fecha ↓</a>';
  my $banner = $opts{banner} // '';
  return <<"HTML";
  <header class="topbar"><a class="brand" href="?" aria-label="DCT, inicio"><img src="$opts{icon}" alt="" width="34" height="34"><strong>DCT<span>DirectAdmin Cleanup Tool</span></strong></a><div class="account-chip"><span class="status-dot"></span><span id="account-name">Preparando cuenta…</span><span class="chip-label">$chip</span></div></header>
  <main>
    $banner
    <nav class="breadcrumb" aria-label="Ubicación">$crumb</nav>
    <div class="page-heading"><div><div class="eyebrow">UN POCO DE ORDEN. MÁS ESPACIO.</div><h1>Haz espacio para lo que viene<span>.</span></h1><p>Descubre qué ocupa tu cuenta y decide qué puedes dejar atrás.</p><p id="analysis-account">Identificando la cuenta…</p></div><button id="scan" class="button secondary" type="button"><span aria-hidden="true">↻</span> Volver a analizar</button></div>
    <div id="notice" class="notice" role="status" aria-live="polite" hidden></div>
    <div id="warnings" class="warnings" hidden></div>
    <section class="stats" aria-label="Espacio de tu cuenta">
      <article class="stat"><div class="stat-label">ESPACIO ASIGNADO <span class="stat-symbol">▦</span></div><strong id="quota-limit">—</strong><span>Cuota de tu plan de hosting</span></article>
      <article class="stat"><div class="stat-label">ESPACIO OCUPADO <span class="stat-symbol violet">◕</span></div><strong id="quota-used">—</strong><span id="quota-used-percent">Consultando DirectAdmin…</span></article>
      <article class="stat"><div class="stat-label">ESPACIO LIBRE <span class="stat-symbol">◌</span></div><strong id="quota-free">—</strong><span id="quota-free-percent">Disponible en tu cuenta</span></article>
      <article class="stat recoverable"><div class="stat-label">PODRÍAS RECUPERAR <span class="stat-symbol">✧</span></div><strong id="recoverable">—</strong><span id="recoverable-detail">Analizando candidatos…</span></article>
    </section>
    <section class="usage-panel" aria-labelledby="usage-title">
      <div class="usage-top"><h2 id="usage-title">Así se distribuye tu espacio</h2><span id="usage-caption">Consultando cuota</span></div>
      <div id="storage-bar" class="storage-bar" role="img" aria-label="Consultando uso por categoría" aria-busy="true"></div>
      <div id="storage-legend" class="storage-legend"></div>
      <div class="storage-meta"><p id="storage-note" role="status">Consultando el uso por categoría…</p><button id="storage-refresh" class="text-button" type="button" disabled>Actualizar desglose ↻</button></div>
      <div id="usage-projection" class="usage-projection" hidden>
        <div class="usage-top"><h3>Con tu selección</h3><span id="projected-label">Selecciona archivos para ver el cambio</span></div>
        <div class="usage-bar" role="img" id="usage-bar" aria-label="Uso de espacio proyectado"><div id="bar-used" class="bar-used"></div><div id="bar-selected" class="bar-selected"></div></div>
        <div class="usage-bottom"><div class="legend"><span><i class="dot occupied"></i>Ocupado después de limpiar</span><span><i class="dot selected"></i>Tu selección</span><span><i class="dot free"></i>Libre actual</span></div></div>
      </div>
    </section>
    <div id="cache-notice" class="cache-notice" role="status" hidden><strong>Actualización de cuota</strong><p id="cache-message"></p><span id="cache-retry"></span></div>
    <div class="workspace">
      <section class="explorer" aria-labelledby="explorer-title">
        <div class="explorer-header"><div><h2 id="explorer-title">Encuentra tu próximo espacio libre</h2><p id="scan-meta">Preparando el análisis de tu cuenta…</p></div><span class="readonly-label"><span aria-hidden="true">◎</span> Tú decides qué se elimina</span></div>
        <div class="category-tabs" id="categories" role="group" aria-label="Filtrar por categoría"></div>
        <div class="toolbar"><label class="search"><span aria-hidden="true">⌕</span><input id="search" type="search" placeholder="Buscar archivo o ubicación…" aria-label="Buscar archivo o ubicación"></label><select id="age" aria-label="Filtrar por última modificación"><option value="0">Cualquier fecha</option><option value="7">Más de 7 días</option><option value="30">Más de 30 días</option><option value="90">Más de 90 días</option></select><select id="sort" aria-label="Ordenar archivos"><option value="size">Mayor tamaño primero</option><option value="oldest">Más antiguos primero</option><option value="name">Nombre A–Z</option></select></div>
        <div class="selection-strip"><span id="visible-count">Cargando…</span><div class="selection-actions"><button id="select-spam" class="text-button" type="button" disabled>Seleccionar spam</button><button id="empty-spam" class="text-button" type="button" disabled>Vaciar spam…</button><button id="clear-selection" class="text-button" disabled>Limpiar selección</button></div></div>
        <div class="table-wrap"><table><thead><tr><th class="check-cell"><input type="checkbox" id="select-all" aria-label="Seleccionar candidatos visibles"></th><th>Archivo o grupo / ubicación</th><th>Última modificación</th><th class="size-cell">En disco</th><th>Revisión</th></tr></thead><tbody id="file-list"></tbody></table></div>
        <div id="empty" class="empty" hidden><div>◌</div><h3>No hay archivos con este filtro</h3><p>Prueba otra categoría, fecha o búsqueda.</p></div>
        <div class="table-footer"><span id="page-info">—</span><div><button id="previous-page" class="page-button" aria-label="Página anterior">←</button><button id="next-page" class="page-button" aria-label="Página siguiente">→</button></div></div>
        <div class="explorer-note"><span aria-hidden="true">ⓘ</span><p>Solo mostramos candidatos a limpieza. Spam y papeleras se agrupan por cuenta; los filtros definen los elementos incluidos en cada grupo. Conservamos los respaldos más recientes y los registros que podrían estar activos.</p></div>
      </section>
      <aside class="plan" aria-labelledby="plan-title"><div class="plan-eyebrow"><i class="dot selected"></i> TU PLAN DE LIMPIEZA</div><h2 id="plan-title">Un poco más de aire.</h2><p>Marca los elementos que revisaste y mira cómo cambia tu cuenta.</p><div class="plan-amount"><strong id="selected-size" aria-live="polite">0 B</strong><span>de ahorro estimado</span></div><div class="plan-percent"><span><strong id="selected-quota-percent">0 %</strong> de tu cuota</span><span><strong id="selected-used-percent">0 %</strong> de lo ocupado</span></div><div class="plan-breakdown" id="selection-breakdown"></div><div class="plan-after"><span>Libre después de limpiar</span><strong id="projected-free">—</strong></div><button id="review" class="button primary" disabled>Revisar y liberar espacio <span aria-hidden="true">↗</span></button><div class="plan-caption"><span id="selected-count">Ningún elemento seleccionado</span><span id="hidden-selected"></span></div><div class="plan-note"><span aria-hidden="true">♧</span><p>Primero revisas. Después confirmas.<br>El borrado es permanente.</p></div><button id="refresh-quota" class="text-button refresh-quota" type="button">Actualizar cuota de DirectAdmin ↻</button></aside>
    </div>
    <section id="mail-cleanup" class="mail-cleanup" aria-labelledby="mail-title">
      <div class="mail-heading"><div><div class="eyebrow">OPCIÓN ADICIONAL</div><h2 id="mail-title">Limpia tu correo por fecha.</h2><p>Elige las cuentas, revisa los mensajes antiguos y confirma qué quieres eliminar.</p></div><span class="mail-permanent-tag">Borrado permanente</span></div>
      <div class="mail-warning"><strong>Esta decisión es definitiva.</strong> Los mensajes no se enviarán a la papelera y podrías no tener forma de recuperarlos. Guarda una copia de los correos que necesites conservar.</div>
      <div class="mail-layout"><div class="mail-settings">
        <div class="mail-step"><span>1</span><h3>Selecciona las cuentas de correo</h3><button id="mail-reload" class="text-button" type="button">Actualizar lista ↻</button></div>
        <label class="search mail-account-search"><span aria-hidden="true">⌕</span><input id="mail-account-search" type="search" placeholder="Buscar cuenta de correo…" aria-label="Buscar cuenta de correo"></label>
        <div class="mail-account-actions"><span id="mail-account-count">Cargando cuentas…</span><button id="mail-select-visible" type="button" class="text-button">Seleccionar cuentas visibles</button></div>
        <div id="mail-accounts" class="mail-accounts" role="group" aria-label="Cuentas de correo"></div>
        <div class="mail-step"><span>2</span><h3>Define hasta qué fecha limpiar</h3></div>
        <div class="mail-date-controls"><label for="mail-preset">Antigüedad<select id="mail-preset"><option value="month">Más de 1 mes</option><option value="year" selected>Más de 1 año</option><option value="custom">Antes de una fecha…</option></select></label><label for="mail-date">Correos anteriores al<input id="mail-date" type="date" disabled></label></div>
        <p id="mail-cutoff-help" class="mail-help"></p>
        <fieldset class="mail-scope"><legend>Carpetas que se revisarán</legend><label><input type="radio" name="mail-scope" value="spam_trash" checked>Solo spam y papelera</label><label><input type="radio" name="mail-scope" value="all">Todas las carpetas <small>Incluye recibidos, enviados y borradores.</small></label></fieldset>
        <button id="mail-preview" class="button secondary" type="button" disabled>Revisar correos antes de borrar <span aria-hidden="true">→</span></button>
      </div><div class="mail-review-panel"><div class="mail-step"><span>3</span><h3>Revisa el alcance de la limpieza</h3></div>
        <div id="mail-notice" class="notice" role="status" aria-live="polite" hidden></div>
        <div id="mail-preview-empty" class="mail-preview-empty"><span aria-hidden="true">✉</span><h3>Primero, una vista previa.</h3><p>Verás cuántos mensajes se identificaron en cada cuenta y cuánto espacio podrías recuperar.</p></div>
        <div id="mail-preview-result" hidden><p id="mail-preview-caption" class="mail-help"></p><div class="mail-metrics"><div><strong id="mail-message-total">0</strong><span>correos identificados</span></div><div><strong id="mail-estimate">0 B</strong><span>de ahorro estimado</span></div></div><p id="mail-estimate-percent" class="mail-help"></p><div id="mail-preview-accounts" class="mail-preview-accounts"></div><div id="mail-preview-warnings" class="warnings" hidden></div><p class="mail-help">Solo se borrarán los mensajes de esta vista previa. Si cambias las cuentas, las carpetas o la fecha, deberás volver a revisarlos.</p><button id="mail-review" type="button" class="button danger" disabled>Revisar borrado definitivo →</button></div>
      </div></div>
    </section>
    <footer class="footer"><span>DCT</span><span>DenialHost</span></footer>
  </main>
HTML
}

sub _dialogs {
  return <<'HTML';
  <dialog id="confirmation" aria-labelledby="confirm-title"><form id="confirm-form"><div class="dialog-heading"><span class="dialog-icon">↗</span><button type="button" class="close-dialog" aria-label="Cerrar confirmación">×</button></div><div class="eyebrow">REVISA TU SELECCIÓN</div><h2 id="confirm-title">Listo para hacer espacio.</h2><p id="confirm-summary"></p><div id="confirm-list" class="confirm-list"></div><p class="delete-warning">Se eliminarán permanentemente los elementos de esta lista. No podrán recuperarse desde la papelera.</p><label id="backup-ack-row" class="check-label" hidden><input type="checkbox" id="backup-ack">Revisé los respaldos seleccionados y confirmé que tengo una copia vigente.</label><label class="confirm-label" for="confirm-word">Escribe <strong>ELIMINAR</strong> para continuar</label><input id="confirm-word" class="confirm-word" autocomplete="off" spellcheck="false"><div class="dialog-actions"><button type="button" class="button secondary close-dialog">Volver a revisar</button><button type="submit" id="confirm-delete" class="button danger" disabled>Eliminar permanentemente</button></div></form></dialog>
  <dialog id="mail-confirmation" aria-labelledby="mail-confirm-title"><form id="mail-confirm-form"><div class="dialog-heading"><span class="dialog-icon">✉</span><button type="button" class="mail-close" aria-label="Cerrar confirmación de correos">×</button></div><div class="eyebrow">DECISIÓN DEFINITIVA</div><h2 id="mail-confirm-title">Estos correos se eliminarán para siempre.</h2><p id="mail-confirm-summary"></p><div id="mail-confirm-list" class="confirm-list"></div><p class="delete-warning"><strong>No se enviarán a la papelera.</strong> Podrías no tener ninguna forma de recuperarlos. Este plugin no crea un respaldo antes de borrar.</p><label class="check-label"><input id="mail-irreversible-ack" type="checkbox">Entiendo que el borrado es permanente y que podría no ser posible recuperar estos correos.</label><label id="mail-all-ack-row" class="check-label" hidden><input id="mail-all-ack" type="checkbox">Confirmo que revisé el alcance: incluye recibidos, enviados, borradores y otras carpetas de las cuentas indicadas.</label><label for="mail-confirm-word" class="confirm-label">Escribe <strong>ELIMINAR CORREOS</strong> para confirmar</label><input id="mail-confirm-word" class="confirm-word" autocomplete="off" spellcheck="false"><div class="dialog-actions"><button class="button secondary mail-close" type="button">Cancelar y conservar correos</button><button id="mail-confirm-delete" type="submit" class="button danger" disabled>Eliminar correos definitivamente</button></div></form></dialog>
  <dialog id="activity" class="activity-dialog" aria-labelledby="activity-title" aria-describedby="activity-message activity-count" tabindex="-1">
    <div class="activity-dots" aria-hidden="true"><span></span><span></span><span></span></div>
    <h2 id="activity-title">Generando tu análisis</h2>
    <p id="activity-message" role="status" aria-live="polite">Espera mientras revisamos tus archivos y correos.</p>
    <progress id="activity-progress" max="100" value="0" aria-label="Elementos procesados" hidden></progress>
    <p id="activity-count" class="activity-count" aria-live="polite" hidden></p>
    <p class="activity-help">Mantén esta ventana abierta mientras terminamos.</p>
    <button id="activity-stop" class="button secondary" type="button" hidden>Pausar análisis</button>
  </dialog>
  <dialog id="audit-dialog" aria-labelledby="audit-title">
    <form method="dialog"><div class="dialog-heading"><span class="dialog-icon">☰</span><button type="submit" class="close-dialog" aria-label="Cerrar">×</button></div>
    <div class="eyebrow">AUDITORÍA</div><h2 id="audit-title">Borrados de esta cuenta</h2>
    <label>Mes <select id="audit-month"></select></label>
    <div id="audit-list" class="confirm-list"></div>
    <div class="dialog-actions"><button class="button secondary" value="cancel">Cerrar</button></div></form>
  </dialog>
HTML
}

sub render_page {
  my (%opts) = @_;
  my $mode    = $opts{mode} // 'user';
  my $via     = $opts{via} // 'user';
  my $version = $opts{version} // '0.2.0';
  my $css     = _inline_css();
  my $icon    = _icon_data_uri();
  my $js_user = _inline_js('app.bundle.js');
  my $js_admin = _inline_js('admin.bundle.js');
  require DCT::HTTP;
  my $cfg = '<script>window.DCT_CFG={api:' . JSON::PP->new->ascii->allow_nonref->encode(DCT::HTTP::api_url($via)) . ',csrf:' . JSON::PP->new->ascii->allow_nonref->encode(DCT::HTTP::csrf_token()) . '};</script>';

  if ($mode eq 'user') {
    my $body = _user_main_html(icon => $icon, chip => 'Usuario');
    my $dialogs = _dialogs();
    return <<"HTML";
<div class="dct-root" id="dct-app">
$cfg
<style>
$css
</style>
<div class="dct-shell" data-demo="false" data-mode="user" data-via="user">
$body
$dialogs
</div>
<script>
(function(){var s=document.querySelector('#dct-app .dct-shell'); if(s){document.body.dataset.demo=s.dataset.demo; document.body.dataset.mode=s.dataset.mode; document.body.dataset.via=s.dataset.via; document.body.classList.add('dct-root');}})();
$js_user
</script>
</div>
HTML
  }

  # Admin / reseller: listado + vista de cuenta (misma UI de usuario)
  my $level = $via eq 'reseller' ? 'Reseller' : 'Admin';
  my $account_body = _user_main_html(
    icon   => $icon,
    chip   => $level,
    crumb  => '<button id="back-list" class="text-button" type="button">← Cuentas</button><span>›</span><strong id="current-user">—</strong><button id="show-audit" class="text-button" type="button" style="margin-left:auto">Ver auditoría</button>',
    banner => '<div class="admin-banner" role="status">Actuando como <strong>'
      . $level
      . '</strong> sobre la cuenta <strong id="banner-user">—</strong>. El borrado es permanente y queda auditado.</div>',
  );
  # Quitar header duplicado del account body — lo envolvemos
  my $dialogs = _dialogs();
  my $admin_js = $js_admin . "\n" . $js_user;
  return <<"HTML";
<div class="dct-root" id="dct-app">
$cfg
<style>
$css
</style>
<div class="dct-shell" data-demo="false" data-mode="$via" data-via="$via">
  <header class="topbar"><div class="brand"><img src="$icon" alt="" width="34" height="34"><strong>DCT<span>$level · DirectAdmin</span></strong></div><div class="account-chip"><span class="status-dot"></span><span id="session-label">Sesión $level</span></div></header>
  <section id="list-view">
    <div class="page-heading"><div><div class="eyebrow">LIMPIEZA POR CUENTA</div><h1>Revisa el espacio de tus clientes</h1><p>Analiza y borra candidatos dentro del home de cada cuenta. No modifica rutas del sistema.</p></div><button id="reload-accounts" class="button secondary" type="button">Actualizar listado ↻</button></div>
    <div id="list-notice" class="notice" role="status" hidden></div>
    <section id="updates-panel" class="updates-panel" aria-labelledby="updates-title">
      <div class="updates-top">
        <div>
          <div class="eyebrow">MANTENIMIENTO</div>
          <h2 id="updates-title">Actualizaciones</h2>
          <p id="updates-status">Versión instalada: v$version. Comprueba si hay una release nueva en GitHub.</p>
        </div>
        <div class="updates-actions">
          <button id="check-update" class="button secondary" type="button">Buscar actualización</button>
          <button id="apply-update" class="button primary" type="button" hidden disabled>Actualizar ahora</button>
        </div>
      </div>
      <div id="update-banner" class="update-banner" role="status" hidden>
        <div>
          <strong id="update-title">Nueva versión disponible</strong>
          <p id="update-message"></p>
          <p id="update-meta" class="mail-help"></p>
        </div>
      </div>
    </section>
    <div class="toolbar"><label class="search"><span aria-hidden="true">⌕</span><input id="account-search" type="search" placeholder="Buscar usuario o dominio…" aria-label="Buscar cuenta"></label><label class="sort-label">Ordenar<select id="account-sort" aria-label="Ordenar cuentas"><option value="usage" selected>% de uso</option><option value="disk">Disco usado</option><option value="user">Cuenta</option><option value="domain">Dominio</option><option value="plan">Plan</option></select></label></div>
    <div class="table-wrap"><table><thead><tr><th>Cuenta</th><th>Dominio</th><th>Plan</th><th>Uso</th><th>Cuota</th><th></th></tr></thead><tbody id="account-list"></tbody></table></div>
    <p id="account-empty" class="empty" hidden>No hay cuentas para mostrar.</p>
    <footer class="site-footer"><span id="footer-version">DCT v$version</span><span></span></footer>
  </section>
  <section id="account-view" hidden>
$account_body
  </section>
$dialogs
</div>
<script>
(function(){var s=document.querySelector('#dct-app .dct-shell'); if(s){document.body.dataset.demo=s.dataset.demo; document.body.dataset.mode=s.dataset.mode; document.body.dataset.via=s.dataset.via; document.body.classList.add('dct-root');}})();
$admin_js
</script>
</div>
HTML
}

1;
