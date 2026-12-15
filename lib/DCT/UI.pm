package DCT::UI;
use utf8;
use strict;
use warnings;
use File::Basename qw(dirname);
use File::Spec;
use JSON::PP;
use DCT;
use DCT::I18N qw(t detect locale messages_hash);

sub _root {
  return dirname(dirname(dirname(File::Spec->rel2abs(__FILE__))));
}

sub _read {
  my ($path) = @_;
  open my $fh, '<:raw', $path or return '';
  local $/;
  my $data = <$fh>;
  close $fh;
  $data //= '';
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

sub _esc {
  my ($s) = @_;
  $s //= '';
  $s =~ s/&/&amp;/g;
  $s =~ s/</&lt;/g;
  $s =~ s/>/&gt;/g;
  $s =~ s/"/&quot;/g;
  return $s;
}

sub _cfg_script {
  my ($via) = @_;
  require DCT::HTTP;
  my $json = JSON::PP->new->ascii->allow_nonref;
  my $payload = {
    api      => DCT::HTTP::api_url($via),
    csrf     => DCT::HTTP::csrf_token(),
    lang     => detect(),
    locale   => locale(),
    version  => DCT::VERSION,
    messages => messages_hash(),
  };
  return '<script>window.DCT_CFG=' . $json->encode($payload) . ';</script>';
}

sub _user_main_html {
  my (%opts) = @_;
  my $chip  = _esc($opts{chip} // t('plugin_chip_user'));
  my $crumb = $opts{crumb} // (
      '<span>DirectAdmin</span><span>›</span><span>'
    . _esc(t('crumb_files'))
    . '</span><span>›</span><strong>'
    . _esc(t('crumb_cleanup'))
    . '</strong><a class="mail-shortcut" href="#mail-cleanup">'
    . _esc(t('mail_shortcut'))
    . '</a>'
  );
  my $banner = $opts{banner} // '';
  my $icon   = $opts{icon} // '';
  my $word   = _esc(t('confirm_delete_word'));
  return
    '<header class="topbar"><a class="brand" href="?" aria-label="DCT"><img src="'
  . $icon
  . '" alt="" width="34" height="34"><strong>DCT<span>'
  . _esc(t('brand_subtitle'))
  . '</span></strong></a><div class="account-chip"><span class="status-dot"></span><span id="account-name">'
  . _esc(t('preparing_account'))
  . '</span><span class="chip-label">'
  . $chip
  . '</span></div></header>'
  . '<main>'
  . $banner
  . '<nav class="breadcrumb" aria-label="'
  . _esc(t('location_aria'))
  . '">'
  . $crumb
  . '</nav>'
  . '<div class="page-heading"><div><div class="eyebrow">'
  . _esc(t('eyebrow_order'))
  . '</div><h1>'
  . _esc(t('hero_title'))
  . '<span>.</span></h1><p>'
  . _esc(t('hero_lead'))
  . '</p><p id="analysis-account">'
  . _esc(t('identifying_account'))
  . '</p></div><button id="scan" class="button secondary" type="button"><span aria-hidden="true">↻</span> '
  . _esc(t('rescan'))
  . '</button></div>'
  . '<div id="notice" class="notice" role="status" aria-live="polite" hidden></div>'
  . '<div id="warnings" class="warnings" hidden></div>'
  . '<section class="stats" aria-label="'
  . _esc(t('stats_aria'))
  . '">'
  . '<article class="stat"><div class="stat-label">'
  . _esc(t('stat_assigned'))
  . ' <span class="stat-symbol">▦</span></div><strong id="quota-limit">'
  . _esc(t('dash'))
  . '</strong><span>'
  . _esc(t('stat_assigned_hint'))
  . '</span></article>'
  . '<article class="stat"><div class="stat-label">'
  . _esc(t('stat_used'))
  . ' <span class="stat-symbol violet">◕</span></div><strong id="quota-used">'
  . _esc(t('dash'))
  . '</strong><span id="quota-used-percent">'
  . _esc(t('stat_used_loading'))
  . '</span></article>'
  . '<article class="stat"><div class="stat-label">'
  . _esc(t('stat_free'))
  . ' <span class="stat-symbol">◌</span></div><strong id="quota-free">'
  . _esc(t('dash'))
  . '</strong><span id="quota-free-percent">'
  . _esc(t('stat_free_hint'))
  . '</span></article>'
  . '<article class="stat recoverable"><div class="stat-label">'
  . _esc(t('stat_recoverable'))
  . ' <span class="stat-symbol">✧</span></div><strong id="recoverable">'
  . _esc(t('dash'))
  . '</strong><span id="recoverable-detail">'
  . _esc(t('stat_recoverable_loading'))
  . '</span></article>'
  . '</section>'
  . '<section class="usage-panel" aria-labelledby="usage-title">'
  . '<div class="usage-top"><h2 id="usage-title">'
  . _esc(t('usage_title'))
  . '</h2><span id="usage-caption">'
  . _esc(t('usage_caption_loading'))
  . '</span></div>'
  . '<div id="storage-bar" class="storage-bar" role="img" aria-label="'
  . _esc(t('storage_bar_loading'))
  . '" aria-busy="true"></div>'
  . '<div id="storage-legend" class="storage-legend"></div>'
  . '<div class="storage-meta"><p id="storage-note" role="status">'
  . _esc(t('storage_note_loading'))
  . '</p><button id="storage-refresh" class="text-button" type="button" disabled>'
  . _esc(t('storage_refresh'))
  . '</button></div>'
  . '<div id="usage-projection" class="usage-projection" hidden>'
  . '<div class="usage-top"><h3>'
  . _esc(t('usage_with_selection'))
  . '</h3><span id="projected-label">'
  . _esc(t('projected_pick'))
  . '</span></div>'
  . '<div class="usage-bar" role="img" id="usage-bar" aria-label="'
  . _esc(t('projected_usage_label'))
  . '"><div id="bar-used" class="bar-used"></div><div id="bar-selected" class="bar-selected"></div></div>'
  . '<div class="usage-bottom"><div class="legend"><span><i class="dot occupied"></i>'
  . _esc(t('legend_after'))
  . '</span><span><i class="dot selected"></i>'
  . _esc(t('legend_selected'))
  . '</span><span><i class="dot free"></i>'
  . _esc(t('legend_free_now'))
  . '</span></div></div></div></section>'
  . '<div id="cache-notice" class="cache-notice" role="status" hidden><strong>'
  . _esc(t('cache_notice_title'))
  . '</strong><p id="cache-message"></p><span id="cache-retry"></span></div>'
  . '<div class="workspace"><section class="explorer" aria-labelledby="explorer-title">'
  . '<div class="explorer-header"><div><h2 id="explorer-title">'
  . _esc(t('explorer_title'))
  . '</h2><p id="scan-meta">'
  . _esc(t('scan_meta_loading'))
  . '</p></div><span class="readonly-label"><span aria-hidden="true">◎</span> '
  . _esc(t('you_decide'))
  . '</span></div>'
  . '<div class="category-tabs" id="categories" role="group" aria-label="'
  . _esc(t('filter_category'))
  . '"></div>'
  . '<div class="toolbar"><label class="search"><span aria-hidden="true">⌕</span><input id="search" type="search" placeholder="'
  . _esc(t('search_file_ph'))
  . '" aria-label="'
  . _esc(t('search_file_aria'))
  . '"></label><select id="age" aria-label="'
  . _esc(t('filter_age'))
  . '"><option value="0">'
  . _esc(t('age_any'))
  . '</option><option value="7">'
  . _esc(t('age_7'))
  . '</option><option value="30">'
  . _esc(t('age_30'))
  . '</option><option value="90">'
  . _esc(t('age_90'))
  . '</option></select><select id="sort" aria-label="'
  . _esc(t('sort_files'))
  . '"><option value="size">'
  . _esc(t('sort_size'))
  . '</option><option value="oldest">'
  . _esc(t('sort_oldest'))
  . '</option><option value="name">'
  . _esc(t('sort_name'))
  . '</option></select></div>'
  . '<div class="selection-strip"><span id="visible-count">'
  . _esc(t('loading'))
  . '</span><div class="selection-actions"><button id="select-spam" class="text-button" type="button" disabled>'
  . _esc(t('select_spam'))
  . '</button><button id="empty-spam" class="text-button" type="button" disabled>'
  . _esc(t('empty_spam'))
  . '</button><button id="clear-selection" class="text-button" disabled>'
  . _esc(t('clear_selection'))
  . '</button></div></div>'
  . '<div class="table-wrap"><table><thead><tr><th class="check-cell"><input type="checkbox" id="select-all" aria-label="'
  . _esc(t('select_visible'))
  . '"></th><th>'
  . _esc(t('col_file'))
  . '</th><th>'
  . _esc(t('col_modified'))
  . '</th><th class="size-cell">'
  . _esc(t('col_ondisk'))
  . '</th><th>'
  . _esc(t('col_review'))
  . '</th></tr></thead><tbody id="file-list"></tbody></table></div>'
  . '<div id="empty" class="empty" hidden><div>◌</div><h3>'
  . _esc(t('empty_filter_title'))
  . '</h3><p>'
  . _esc(t('empty_filter_body'))
  . '</p></div>'
  . '<div class="table-footer"><span id="page-info">'
  . _esc(t('dash'))
  . '</span><div><button id="previous-page" class="page-button" aria-label="'
  . _esc(t('page_prev'))
  . '">←</button><button id="next-page" class="page-button" aria-label="'
  . _esc(t('page_next'))
  . '">→</button></div></div>'
  . '<div class="explorer-note"><span aria-hidden="true">ⓘ</span><p>'
  . _esc(t('explorer_note'))
  . '</p></div></section>'
  . '<aside class="plan" aria-labelledby="plan-title"><div class="plan-eyebrow"><i class="dot selected"></i> '
  . _esc(t('plan_eyebrow'))
  . '</div><h2 id="plan-title">'
  . _esc(t('plan_title'))
  . '</h2><p>'
  . _esc(t('plan_lead'))
  . '</p><div class="plan-amount"><strong id="selected-size" aria-live="polite">0 B</strong><span>'
  . _esc(t('plan_savings'))
  . '</span></div><div class="plan-percent"><span><strong id="selected-quota-percent">0 %</strong> '
  . _esc(t('plan_of_quota'))
  . '</span><span><strong id="selected-used-percent">0 %</strong> '
  . _esc(t('plan_of_used'))
  . '</span></div><div class="plan-breakdown" id="selection-breakdown"></div><div class="plan-after"><span>'
  . _esc(t('plan_free_after'))
  . '</span><strong id="projected-free">'
  . _esc(t('dash'))
  . '</strong></div><button id="review" class="button primary" disabled>'
  . _esc(t('plan_review_btn'))
  . ' <span aria-hidden="true">↗</span></button><div class="plan-caption"><span id="selected-count">'
  . _esc(t('plan_none'))
  . '</span><span id="hidden-selected"></span></div><div class="plan-note"><span aria-hidden="true">♧</span><p>'
  . join('<br>', map { _esc($_) } split /\n/, t('plan_note'))
  . '</p></div><button id="refresh-quota" class="text-button refresh-quota" type="button">'
  . _esc(t('refresh_quota'))
  . '</button></aside></div>'
  . '<section id="mail-cleanup" class="mail-cleanup" aria-labelledby="mail-title">'
  . '<div class="mail-heading"><div><div class="eyebrow">'
  . _esc(t('mail_eyebrow'))
  . '</div><h2 id="mail-title">'
  . _esc(t('mail_title'))
  . '</h2><p>'
  . _esc(t('mail_lead'))
  . '</p></div><span class="mail-permanent-tag">'
  . _esc(t('mail_permanent_tag'))
  . '</span></div>'
  . '<div class="mail-warning"><strong>'
  . _esc(t('mail_warning_strong'))
  . '</strong>'
  . _esc(t('mail_warning_body'))
  . '</div>'
  . '<div class="mail-layout"><div class="mail-settings">'
  . '<div class="mail-step"><span>1</span><h3>'
  . _esc(t('mail_step1'))
  . '</h3><button id="mail-reload" class="text-button" type="button">'
  . _esc(t('mail_reload'))
  . '</button></div>'
  . '<label class="search mail-account-search"><span aria-hidden="true">⌕</span><input id="mail-account-search" type="search" placeholder="'
  . _esc(t('mail_search_ph'))
  . '" aria-label="'
  . _esc(t('mail_search_aria'))
  . '"></label>'
  . '<div class="mail-account-actions"><span id="mail-account-count">'
  . _esc(t('mail_loading_accounts'))
  . '</span><button id="mail-select-visible" type="button" class="text-button">'
  . _esc(t('mail_select_visible'))
  . '</button></div>'
  . '<div id="mail-accounts" class="mail-accounts" role="group" aria-label="'
  . _esc(t('mail_accounts_aria'))
  . '"></div>'
  . '<div class="mail-step"><span>2</span><h3>'
  . _esc(t('mail_step2'))
  . '</h3></div>'
  . '<div class="mail-date-controls"><label for="mail-preset">'
  . _esc(t('mail_age'))
  . '<select id="mail-preset"><option value="month">'
  . _esc(t('mail_preset_month'))
  . '</option><option value="year" selected>'
  . _esc(t('mail_preset_year'))
  . '</option><option value="custom">'
  . _esc(t('mail_preset_custom'))
  . '</option></select></label><label for="mail-date">'
  . _esc(t('mail_before'))
  . '<input id="mail-date" type="date" disabled></label></div>'
  . '<p id="mail-cutoff-help" class="mail-help"></p>'
  . '<fieldset class="mail-scope"><legend>'
  . _esc(t('mail_folders_legend'))
  . '</legend><label><input type="radio" name="mail-scope" value="spam_trash" checked>'
  . _esc(t('mail_scope_spam'))
  . '</label><label><input type="radio" name="mail-scope" value="all">'
  . _esc(t('mail_scope_all'))
  . ' <small>'
  . _esc(t('mail_scope_all_hint'))
  . '</small></label></fieldset>'
  . '<button id="mail-preview" class="button secondary" type="button" disabled>'
  . _esc(t('mail_preview_btn'))
  . ' <span aria-hidden="true">→</span></button>'
  . '</div><div class="mail-review-panel"><div class="mail-step"><span>3</span><h3>'
  . _esc(t('mail_step3'))
  . '</h3></div>'
  . '<div id="mail-notice" class="notice" role="status" aria-live="polite" hidden></div>'
  . '<div id="mail-preview-empty" class="mail-preview-empty"><span aria-hidden="true">✉</span><h3>'
  . _esc(t('mail_preview_empty_title'))
  . '</h3><p>'
  . _esc(t('mail_preview_empty_body'))
  . '</p></div>'
  . '<div id="mail-preview-result" hidden><p id="mail-preview-caption" class="mail-help"></p><div class="mail-metrics"><div><strong id="mail-message-total">0</strong><span>'
  . _esc(t('mail_identified'))
  . '</span></div><div><strong id="mail-estimate">0 B</strong><span>'
  . _esc(t('plan_savings'))
  . '</span></div></div><p id="mail-estimate-percent" class="mail-help"></p><div id="mail-preview-accounts" class="mail-preview-accounts"></div><div id="mail-preview-warnings" class="warnings" hidden></div><p class="mail-help">'
  . _esc(t('mail_preview_note'))
  . '</p><button id="mail-review" type="button" class="button danger" disabled>'
  . _esc(t('mail_review_btn'))
  . '</button></div></div></div></section>'
  . '<footer class="footer"><span>DCT</span><span>DenialHost</span></footer></main>';
}

sub _dialogs {
  my $del  = _esc(t('confirm_delete_word'));
  my $mail = _esc(t('confirm_mail_word'));
  my $type_del = _esc(t('confirm_type_label', word => t('confirm_delete_word')));
  $type_del =~ s/\Q$del\E/<strong>$del<\/strong>/;
  my $type_mail = _esc(t('mail_confirm_type_label', word => t('confirm_mail_word')));
  $type_mail =~ s/\Q$mail\E/<strong>$mail<\/strong>/;
  # Rebuild labels with strong tags properly
  $type_del = t('confirm_type_label', word => '___');
  $type_del = _esc($type_del);
  $type_del =~ s/___/<strong>$del<\/strong>/;
  $type_mail = t('mail_confirm_type_label', word => '___');
  $type_mail = _esc($type_mail);
  $type_mail =~ s/___/<strong>$mail<\/strong>/;

  return
    '<dialog id="confirmation" aria-labelledby="confirm-title"><form id="confirm-form"><div class="dialog-heading"><span class="dialog-icon">↗</span><button type="button" class="close-dialog" aria-label="'
  . _esc(t('close_confirm'))
  . '">×</button></div><div class="eyebrow">'
  . _esc(t('confirm_eyebrow'))
  . '</div><h2 id="confirm-title">'
  . _esc(t('confirm_title'))
  . '</h2><p id="confirm-summary"></p><div id="confirm-list" class="confirm-list"></div><p class="delete-warning">'
  . _esc(t('confirm_warning'))
  . '</p><label id="backup-ack-row" class="check-label" hidden><input type="checkbox" id="backup-ack">'
  . _esc(t('backup_ack'))
  . '</label><label class="confirm-label" for="confirm-word">'
  . $type_del
  . '</label><input id="confirm-word" class="confirm-word" autocomplete="off" spellcheck="false"><div class="dialog-actions"><button type="button" class="button secondary close-dialog">'
  . _esc(t('confirm_back'))
  . '</button><button type="submit" id="confirm-delete" class="button danger" disabled>'
  . _esc(t('confirm_delete_btn'))
  . '</button></div></form></dialog>'
  . '<dialog id="mail-confirmation" aria-labelledby="mail-confirm-title"><form id="mail-confirm-form"><div class="dialog-heading"><span class="dialog-icon">✉</span><button type="button" class="mail-close" aria-label="'
  . _esc(t('mail_close_confirm'))
  . '">×</button></div><div class="eyebrow">'
  . _esc(t('mail_confirm_eyebrow'))
  . '</div><h2 id="mail-confirm-title">'
  . _esc(t('mail_confirm_title'))
  . '</h2><p id="mail-confirm-summary"></p><div id="mail-confirm-list" class="confirm-list"></div><p class="delete-warning"><strong>'
  . _esc(t('mail_confirm_warn_strong'))
  . '</strong>'
  . _esc(t('mail_confirm_warn_body'))
  . '</p><label class="check-label"><input id="mail-irreversible-ack" type="checkbox">'
  . _esc(t('mail_irreversible_ack'))
  . '</label><label id="mail-all-ack-row" class="check-label" hidden><input id="mail-all-ack" type="checkbox">'
  . _esc(t('mail_all_ack'))
  . '</label><label for="mail-confirm-word" class="confirm-label">'
  . $type_mail
  . '</label><input id="mail-confirm-word" class="confirm-word" autocomplete="off" spellcheck="false"><div class="dialog-actions"><button class="button secondary mail-close" type="button">'
  . _esc(t('mail_confirm_cancel'))
  . '</button><button id="mail-confirm-delete" type="submit" class="button danger" disabled>'
  . _esc(t('mail_confirm_delete_btn'))
  . '</button></div></form></dialog>'
  . '<dialog id="activity" class="activity-dialog" aria-labelledby="activity-title" aria-describedby="activity-message activity-count" tabindex="-1">'
  . '<div class="activity-dots" aria-hidden="true"><span></span><span></span><span></span></div>'
  . '<h2 id="activity-title">'
  . _esc(t('activity_title_default'))
  . '</h2><p id="activity-message" role="status" aria-live="polite">'
  . _esc(t('activity_message_default'))
  . '</p><progress id="activity-progress" max="100" value="0" aria-label="'
  . _esc(t('activity_progress'))
  . '" hidden></progress><p id="activity-count" class="activity-count" aria-live="polite" hidden></p>'
  . '<p class="activity-help">'
  . _esc(t('activity_help'))
  . '</p><button id="activity-stop" class="button secondary" type="button" hidden>'
  . _esc(t('activity_pause'))
  . '</button></dialog>'
  . '<dialog id="audit-dialog" aria-labelledby="audit-title"><form method="dialog"><div class="dialog-heading"><span class="dialog-icon">☰</span><button type="submit" class="close-dialog" aria-label="'
  . _esc(t('audit_close'))
  . '">×</button></div><div class="eyebrow">'
  . _esc(t('audit_eyebrow'))
  . '</div><h2 id="audit-title">'
  . _esc(t('audit_title'))
  . '</h2><label>'
  . _esc(t('audit_month'))
  . ' <select id="audit-month"></select></label><div id="audit-list" class="confirm-list"></div><div class="dialog-actions"><button class="button secondary" value="cancel">'
  . _esc(t('audit_close'))
  . '</button></div></form></dialog>';
}

sub render_page {
  my (%opts) = @_;
  my $mode    = $opts{mode} // 'user';
  my $via     = $opts{via} // 'user';
  my $version = $opts{version} // DCT::VERSION;
  DCT::I18N::reset_cache();
  my $css      = _inline_css();
  my $icon     = _icon_data_uri();
  my $js_user  = _inline_js('app.bundle.js');
  my $js_admin = _inline_js('admin.bundle.js');
  my $cfg      = _cfg_script($via);
  my $lang     = detect();

  if ($mode eq 'user') {
    my $body    = _user_main_html(icon => $icon, chip => t('plugin_chip_user'));
    my $dialogs = _dialogs();
    return qq{<div class="dct-root" id="dct-app" lang="$lang">\n$cfg\n<style>\n$css\n</style>\n}
      . qq{<div class="dct-shell" data-demo="false" data-mode="user" data-via="user" data-lang="$lang">\n}
      . $body
      . $dialogs
      . qq{\n</div>\n<script>\n}
      . q{(function(){var s=document.querySelector('#dct-app .dct-shell'); if(s){document.body.dataset.demo=s.dataset.demo; document.body.dataset.mode=s.dataset.mode; document.body.dataset.via=s.dataset.via; document.body.dataset.lang=s.dataset.lang; document.body.classList.add('dct-root');}})();}
      . "\n$js_user\n</script>\n</div>\n";
  }

  my $level_key = $via eq 'reseller' ? 'plugin_chip_reseller' : 'plugin_chip_admin';
  my $level     = t($level_key);
  my $session   = $via eq 'reseller' ? t('session_reseller') : t('session_admin');
  my $account_body = _user_main_html(
    icon   => $icon,
    chip   => $level,
    crumb  => '<button id="back-list" class="text-button" type="button">'
      . _esc(t('back_accounts'))
      . '</button><span>›</span><strong id="current-user">'
      . _esc(t('dash'))
      . '</strong><button id="show-audit" class="text-button" type="button" style="margin-left:auto">'
      . _esc(t('show_audit'))
      . '</button>',
    banner => '<div class="admin-banner" role="status">'
      . t('admin_banner_html', level => _esc($level))
      . '</div>',
  );
  my $dialogs  = _dialogs();
  my $admin_js = $js_admin . "\n" . $js_user;
  my $upd_status = _esc(t('updates_status', version => $version));
  return qq{<div class="dct-root" id="dct-app" lang="$lang">\n$cfg\n<style>\n$css\n</style>\n}
    . qq{<div class="dct-shell" data-demo="false" data-mode="$via" data-via="$via" data-lang="$lang">\n}
    . '<header class="topbar"><div class="brand"><img src="'
    . $icon
    . '" alt="" width="34" height="34"><strong>DCT<span>'
    . _esc($level)
    . ' · DirectAdmin</span></strong></div><div class="account-chip"><span class="status-dot"></span><span id="session-label">'
    . _esc($session)
    . '</span></div></header>'
    . '<section id="list-view">'
    . '<div class="page-heading"><div><div class="eyebrow">'
    . _esc(t('admin_eyebrow'))
    . '</div><h1>'
    . _esc(t('admin_title'))
    . '</h1><p>'
    . _esc(t('admin_lead'))
    . '</p></div><button id="reload-accounts" class="button secondary" type="button">'
    . _esc(t('reload_accounts'))
    . '</button></div>'
    . '<div id="list-notice" class="notice" role="status" hidden></div>'
    . '<section id="updates-panel" class="updates-panel" aria-labelledby="updates-title">'
    . '<div class="updates-top"><div><div class="eyebrow">'
    . _esc(t('updates_eyebrow'))
    . '</div><h2 id="updates-title">'
    . _esc(t('updates_title'))
    . '</h2><p id="updates-status">'
    . $upd_status
    . '</p></div><div class="updates-actions">'
    . '<button id="check-update" class="button secondary" type="button">'
    . _esc(t('check_update'))
    . '</button><button id="apply-update" class="button primary" type="button" hidden disabled>'
    . _esc(t('apply_update_now'))
    . '</button></div></div>'
    . '<div id="update-banner" class="update-banner" role="status" hidden><div><strong id="update-title">'
    . _esc(t('update_available_title'))
    . '</strong><p id="update-message"></p><p id="update-meta" class="mail-help"></p></div></div></section>'
    . '<div class="toolbar"><label class="search"><span aria-hidden="true">⌕</span><input id="account-search" type="search" placeholder="'
    . _esc(t('search_account_ph'))
    . '" aria-label="'
    . _esc(t('search_account_aria'))
    . '"></label><label class="sort-label">'
    . _esc(t('sort_label'))
    . '<select id="account-sort" aria-label="'
    . _esc(t('sort_accounts'))
    . '"><option value="usage" selected>'
    . _esc(t('sort_usage_pct'))
    . '</option><option value="disk">'
    . _esc(t('sort_disk'))
    . '</option><option value="user">'
    . _esc(t('sort_user'))
    . '</option><option value="domain">'
    . _esc(t('sort_domain'))
    . '</option><option value="plan">'
    . _esc(t('sort_plan'))
    . '</option></select></label></div>'
    . '<div class="table-wrap"><table><thead><tr><th>'
    . _esc(t('col_account'))
    . '</th><th>'
    . _esc(t('col_domain'))
    . '</th><th>'
    . _esc(t('col_plan'))
    . '</th><th>'
    . _esc(t('col_usage'))
    . '</th><th>'
    . _esc(t('col_quota'))
    . '</th><th></th></tr></thead><tbody id="account-list"></tbody></table></div>'
    . '<p id="account-empty" class="empty" hidden>'
    . _esc(t('accounts_empty'))
    . '</p>'
    . '<footer class="site-footer"><span id="footer-version">DCT v'
    . _esc($version)
    . '</span><span></span></footer></section>'
    . '<section id="account-view" hidden>'
    . $account_body
    . '</section>'
    . $dialogs
    . qq{\n</div>\n<script>\n}
    . q{(function(){var s=document.querySelector('#dct-app .dct-shell'); if(s){document.body.dataset.demo=s.dataset.demo; document.body.dataset.mode=s.dataset.mode; document.body.dataset.via=s.dataset.via; document.body.dataset.lang=s.dataset.lang; document.body.classList.add('dct-root');}})();}
    . "\n$admin_js\n</script>\n</div>\n";
}

1;
