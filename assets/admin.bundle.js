
(function(){
"use strict";
const DCT_VERSION = "0.1.0";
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
    const cells = [a.user, a.domain||'—', a.plan||'—', a.diskused||'—', a.disklimit||'—'];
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

document.addEventListener('DOMContentLoaded', ()=>{
  $('reload-accounts')?.addEventListener('click', loadAccounts);
  $('account-search')?.addEventListener('input', renderAccounts);
  $('account-sort')?.addEventListener('change', renderAccounts);
  $('back-list')?.addEventListener('click', showList);
  document.getElementById('show-audit')?.addEventListener('click', openAudit);
  const foot = document.querySelector('.footer, .site-footer');
  if (foot){
    foot.replaceChildren();
    const s=document.createElement('span');
    s.append('DCT v'+DCT_VERSION+' - ');
    const a=document.createElement('a'); a.href='https://denialhost.com'; a.target='_blank'; a.rel='noopener noreferrer'; a.textContent='DenialHost';
    s.append(a); foot.append(s);
  }
  loadAccounts();
});
})();
