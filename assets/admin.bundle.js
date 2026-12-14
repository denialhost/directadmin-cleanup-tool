
(function(){
"use strict";
const DCT_VERSION = "0.2.0";
const $ = id => document.getElementById(id);
function node(tag, cls, text){const el=document.createElement(tag); if(cls)el.className=cls; if(text!=null)el.textContent=text; return el;}

function dctFetch(url, opts, ms){
  const ctl = typeof AbortController === 'function' ? new AbortController() : null;
  const timer = ctl ? setTimeout(()=>ctl.abort(), ms || 90000) : null;
  if (ctl) opts.signal = ctl.signal;
  return fetch(url, opts).then(r=>{ if(timer) clearTimeout(timer); return r; }, e=>{ if(timer) clearTimeout(timer); throw (e && e.name==='AbortError') ? new Error('La solicitud a DirectAdmin tardó demasiado y se canceló. Vuelve a intentarlo.') : new Error('No se pudo contactar con DirectAdmin: ' + (e && e.message || e)); });
}
function dctForm(body){ return 'payload=' + encodeURIComponent(JSON.stringify(body)); }
function apiBase(){
  if (window.DCT_CFG && window.DCT_CFG.api) return window.DCT_CFG.api;
  const path = location.pathname.replace(/\/+$/,'');
  if (/\/api\.raw$/i.test(path)) return path;
  return path.replace(/\/[^/]*$/,'') + '/api.raw';
}
async function request(action, body, user){
  const url = new URL(apiBase(), location.href);
  url.searchParams.set('action', action);
  if (body && window.DCT_CFG && window.DCT_CFG.csrf) url.searchParams.set('csrf', window.DCT_CFG.csrf);
  if (user) url.searchParams.set('user', user);
  const response = await dctFetch(url.toString(), {
    method: body ? 'POST' : 'GET',
    credentials: 'same-origin',
    cache: 'no-store',
    headers: body ? {'Content-Type':'application/x-www-form-urlencoded'} : {},
    body: body ? dctForm(body) : undefined
  }, 90000);
  let data; try { data = await response.json(); } catch { throw new Error('Sesión expirada o respuesta inválida.'); }
  if (!response.ok || data.error) throw new Error(data.error || 'Error');
  return data;
}
function formatBytes(value){
  if (value == null || !Number.isFinite(Number(value))) return '—';
  value = Number(value);
  if (value === 0) return '0 B';
  const n = Math.min(4, Math.max(0, Math.floor(Math.log(Math.abs(value))/Math.log(1024))));
  return `${(value/1024**n).toFixed(n?2:0)} ${['B','KiB','MiB','GiB','TiB'][n]}`;
}
/** DirectAdmin guarda cuota/uso en MB (user.conf / user.usage). */
function formatDiskMb(value, { asLimit = false } = {}){
  if (value == null || value === '') return '—';
  const raw = String(value).trim();
  if (!raw) return '—';
  if (/^(unlimited|inf|∞)$/i.test(raw)) return 'Ilimitado';
  const n = parseFloat(raw.replace(/,/g, '.').replace(/[^\d.]/g, ''));
  if (!Number.isFinite(n)) return raw;
  // quota/límite 0 en DA suele significar ilimitado; uso 0 es vacío
  if (n === 0) return asLimit ? 'Ilimitado' : '0 MB';
  if (Math.abs(n) >= 1024) {
    const gb = n / 1024;
    const text = Math.abs(gb - Math.round(gb)) < 0.05 ? String(Math.round(gb)) : gb.toFixed(1).replace(/\.0$/, '');
    return `${text} GB`;
  }
  const text = Math.abs(n - Math.round(n)) < 0.05 ? String(Math.round(n)) : n.toFixed(1).replace(/\.0$/, '');
  return `${text} MB`;
}
let accounts = [];
let currentUser = '';

function showList(){
  $('list-view').hidden = false;
  $('account-view').hidden = true;
  document.body.dataset.targetUser = '';
  currentUser = '';
}
function showAccount(user){
  currentUser = user;
  document.body.dataset.targetUser = user;
  $('list-view').hidden = true;
  $('account-view').hidden = false;
  $('current-user').textContent = user;
  $('banner-user').textContent = user;
  const at = $('account-title'); if (at) at.textContent = user;
  // Soft-navigate: load account view script region by triggering scan UI boot
  try { if (window.DCT_bootAccount) window.DCT_bootAccount(user); else throw new Error('La vista de cuenta no se inicializó.'); }
  catch (e) { const n = $('notice'); if (n) { n.textContent = 'No se pudo abrir la cuenta: ' + (e && e.message || e); n.classList.add('error'); n.hidden = false; } }
}

function renderAccounts(){
  const q = ($('account-search').value || '').toLowerCase();
  const sort = $('account-sort').value;
  let rows = accounts.filter(a => !q || `${a.user} ${a.domain} ${a.plan}`.toLowerCase().includes(q));
  rows.sort((a,b)=>{
    if (sort==='user') return a.user.localeCompare(b.user);
    if (sort==='domain') return (a.domain||'').localeCompare(b.domain||'');
    if (sort==='plan') return (a.plan||'').localeCompare(b.plan||'');
    const au = parseFloat(String(a.diskused).replace(/[^\d.]/g,''))||0;
    const bu = parseFloat(String(b.diskused).replace(/[^\d.]/g,''))||0;
    const al = parseFloat(String(a.disklimit).replace(/[^\d.]/g,''))||0;
    const bl = parseFloat(String(b.disklimit).replace(/[^\d.]/g,''))||0;
    if (sort==='usage') return ((bl?bu/bl:0) - (al?au/al:0)) * -1 || bu-au;
    return bu-au;
  });
  const tb = $('account-list');
  tb.replaceChildren();
  $('account-empty').hidden = rows.length > 0;
  for (const a of rows){
    const tr = document.createElement('tr');
    const cells = [a.user, a.domain||'—', a.plan||'—', formatDiskMb(a.diskused), formatDiskMb(a.disklimit, {asLimit:true})];
    for (const c of cells){ const td=document.createElement('td'); td.textContent=c; tr.append(td); }
    const td = document.createElement('td');
    const btn = node('button','button secondary','Revisar');
    btn.type='button';
    btn.addEventListener('click', ()=>showAccount(a.user));
    td.append(btn); tr.append(td);
    tb.append(tr);
  }
}

async function loadAccounts(){
  $('list-notice').hidden = true;
  try {
    const data = await request('accounts');
    accounts = data.accounts || [];
    renderAccounts();
    const fv = $('footer-version');
    if (fv) fv.textContent = 'DCT v' + (data.version || DCT_VERSION);
  } catch (e) {
    $('list-notice').hidden = false;
    $('list-notice').textContent = e.message;
  }
}

async function openAudit(){
  if (!currentUser) return;
  const dlg = $('audit-dialog');
  if (!dlg) return;
  try {
    const months = await request('audit_months', null, currentUser);
    const sel = $('audit-month');
    sel.replaceChildren();
    for (const m of (months.months || [])) {
      const opt = document.createElement('option');
      opt.value = m; opt.textContent = m; sel.append(opt);
    }
    async function loadMonth(){
      const month = sel.value || undefined;
      const data = await request('audit_read' + (month ? '' : ''), null, currentUser).catch(()=>null);
      // GET with query: rebuild
    }
    // Carga vía fetch manual con month en query
    async function load(){
      const url = new URL(apiBase(), location.href);
      url.searchParams.set('action','audit_read');
      url.searchParams.set('user', currentUser);
      if (sel.value) url.searchParams.set('month', sel.value);
      const res = await dctFetch(url, {credentials:'same-origin', cache:'no-store'}, 60000);
      const data = await res.json();
      const box = $('audit-list');
      box.replaceChildren();
      for (const ev of (data.events || [])) {
        const row = document.createElement('div');
        row.textContent = `${ev.ts || ''} · ${ev.actor || ''} · ${ev.result || ''} · ${ev.relative_path || ''} · ${ev.bytes || 0} B`;
        box.append(row);
      }
      if (!(data.events || []).length) {
        const empty = document.createElement('p');
        empty.textContent = 'Sin eventos en este mes.';
        box.append(empty);
      }
    }
    sel.onchange = load;
    await load();
    if (typeof dlg.showModal === 'function') dlg.showModal();
    else dlg.hidden = false;
  } catch (e) {
    alert(e.message);
  }
}


let updateState = null;
let updateBusy = false;

function renderUpdate(){
  const banner = $('update-banner');
  const apply = $('apply-update');
  const status = $('updates-status');
  if (!banner || !apply) return;
  if (!updateState) {
    banner.hidden = true;
    apply.hidden = true;
    apply.disabled = true;
    return;
  }
  if (status) {
    status.textContent = updateState.update_available
      ? `Instalada v${updateState.installed}. Disponible v${updateState.latest}.`
      : `Versión instalada: v${updateState.installed}. Estás al día (última publicada: v${updateState.latest}).`;
  }
  if (!updateState.update_available) {
    banner.hidden = true;
    apply.hidden = true;
    apply.disabled = true;
    return;
  }
  banner.hidden = false;
  $('update-title').textContent = `DCT v${updateState.latest} disponible`;
  $('update-message').textContent = `Tienes v${updateState.installed}. La actualización descarga el instalador verificado por SHA-256 desde GitHub.`;
  const meta = $('update-meta');
  if (meta) {
    const when = updateState.published_at ? ` · publicada ${updateState.published_at}` : '';
    meta.textContent = `${updateState.release_name || ''}${when}`;
  }
  apply.hidden = false;
  apply.disabled = updateBusy;
  apply.textContent = `Actualizar a v${updateState.latest}`;
}

async function checkUpdate(){
  if (updateBusy) return;
  const btn = $('check-update');
  const notice = $('list-notice');
  updateBusy = true;
  if (btn) { btn.disabled = true; btn.textContent = 'Buscando…'; }
  if (notice) notice.hidden = true;
  try {
    updateState = await request('update_check');
    renderUpdate();
    if (notice && !updateState.update_available) {
      notice.classList.remove('error');
      notice.textContent = `No hay actualizaciones. Última release: v${updateState.latest}.`;
      notice.hidden = false;
    }
  } catch (e) {
    updateState = null;
    renderUpdate();
    if (notice) {
      notice.classList.add('error');
      notice.textContent = e.message || 'No se pudo consultar GitHub.';
      notice.hidden = false;
    }
  } finally {
    updateBusy = false;
    if (btn) { btn.disabled = false; btn.textContent = 'Buscar actualización'; }
    renderUpdate();
  }
}

async function applyUpdate(){
  if (!updateState?.update_available || updateBusy) return;
  const latest = updateState.latest;
  if (!window.confirm(`¿Actualizar DCT a v${latest} ahora? Puede tardar hasta un minuto.`)) return;
  const btn = $('apply-update');
  const check = $('check-update');
  const banner = $('update-banner');
  const notice = $('list-notice');
  updateBusy = true;
  if (banner) banner.classList.add('busy');
  if (btn) { btn.disabled = true; btn.textContent = `Actualizando a v${latest}…`; }
  if (check) check.disabled = true;
  try {
    const result = await request('update_apply', {version: latest, confirm: true}, null);
    updateState = {update_available: false, installed: result.installed || latest, latest: result.installed || latest};
    renderUpdate();
    if (notice) {
      notice.classList.remove('error');
      notice.textContent = result.message || `DCT se actualizó a v${result.installed}. Recarga el panel.`;
      notice.hidden = false;
    }
    const fv = $('footer-version');
    if (fv) fv.textContent = 'DCT v' + (result.installed || latest);
  } catch (e) {
    if (notice) {
      notice.classList.add('error');
      notice.textContent = e.message || 'La actualización falló.';
      notice.hidden = false;
    }
  } finally {
    updateBusy = false;
    if (banner) banner.classList.remove('busy');
    if (check) check.disabled = false;
    renderUpdate();
  }
}


document.addEventListener('DOMContentLoaded', ()=>{
  $('reload-accounts')?.addEventListener('click', loadAccounts);
  $('check-update')?.addEventListener('click', checkUpdate);
  $('apply-update')?.addEventListener('click', applyUpdate);
  if ((document.body.dataset.via || document.querySelector('.dct-shell')?.dataset.via) === 'admin') {
    // Comprobación inicial no bloqueante; errores solo al pulsar Buscar.
  }
  $('account-search')?.addEventListener('input', renderAccounts);
  $('account-sort')?.addEventListener('change', renderAccounts);
  $('back-list')?.addEventListener('click', showList);
  document.getElementById('show-audit')?.addEventListener('click', openAudit);
  const foot = document.querySelector('.footer, .site-footer');
  if (foot){
    foot.replaceChildren();
    const s=document.createElement('span');
    s.append('DCT v'+DCT_VERSION+' · ');
    const a=document.createElement('a'); a.href='https://denialhost.com'; a.target='_blank'; a.rel='noopener noreferrer'; a.textContent='DenialHost';
    s.append(a); foot.append(s);
  }
  loadAccounts();
  const via = document.body.dataset.via || document.querySelector('.dct-shell')?.dataset.via;
  if (via === 'admin') {
    checkUpdate().catch(()=>{});
  }
});
})();
