(function(){
"use strict";

const DCT_I18N = (window.DCT_CFG && window.DCT_CFG.messages) || {};
const DCT_LANG = (window.DCT_CFG && window.DCT_CFG.lang) || 'en';
const DCT_LOCALE = (window.DCT_CFG && window.DCT_CFG.locale) || (DCT_LANG === 'es' ? 'es-CL' : 'en-US');
const DCT_VERSION = (window.DCT_CFG && window.DCT_CFG.version) || "0.3.2";
function t(key, vars){
  let s = Object.prototype.hasOwnProperty.call(DCT_I18N, key) ? DCT_I18N[key] : key;
  if (vars) for (const k of Object.keys(vars)) s = s.replace(new RegExp('\\{'+k+'\\}','g'), String(vars[k]));
  return s;
}
function confirmDeleteWord(){ return t('confirm_delete_word'); }
function confirmMailWord(){ return t('confirm_mail_word'); }
// ---- model ----
const categories = {all:t('cat_all'),trash:t('cat_trash'),logs:t('cat_logs'),backups:t('cat_backups'),spam:t('cat_spam'),mail_trash:t('cat_mail_trash')};
const formatBytes = value => {
  if (value == null || !Number.isFinite(value)) return '—';
  if (value === 0) return '0 B';
  const n = Math.min(4, Math.max(0, Math.floor(Math.log(Math.abs(value)) / Math.log(1024))));
  return `${new Intl.NumberFormat(DCT_LOCALE,{maximumFractionDigits:n ? 2 : 0}).format(value / 1024 ** n)} ${['B','KiB','MiB','GiB','TiB'][n]}`;
};
const percent = (value, total) => total > 0 && value != null ? value / total * 100 : null;
const formatPercent = value => value == null ? '—' : `${new Intl.NumberFormat(DCT_LOCALE,{maximumFractionDigits:1}).format(value)} %`;
const storageCategories = {
  mail:{label:t('storage_mail'),color:'#4f82c9'}, web:{label:t('storage_web'),color:'#9274c7'},
  databases:{label:t('storage_databases'),color:'#d6a044'}, backups:{label:t('storage_backups'),color:'#6f9c69'},
  logs:{label:t('storage_logs'),color:'#c77e66'}, other:{label:t('storage_other'),color:'#8a969a'}
};
function storageSegments(quota, storage) {
  const valid=n=>Number.isFinite(n)&&n>=0;
  let known=storage?.status==='ok' && storage.basis==='allocated_bytes' && Array.isArray(storage.categories) && storage.categories.length>0
    && storage.categories.every(item=>storageCategories[item.key] && valid(item.bytes))
    && new Set(storage.categories.map(item=>item.key)).size===storage.categories.length;
  let rows=known ? storage.categories.map(item=>({...item,...storageCategories[item.key]})) : [];
  const used=valid(quota?.used_bytes)?quota.used_bytes:null;
  let measured=rows.reduce((sum,item)=>sum+item.bytes,0),inconsistent=false;
  if(known && used!==null && measured>used){
    const excess=measured-used,other=rows.find(item=>item.key==='other');
    if(excess<=Math.max(1048576,used*.01) && other?.bytes>=excess){other.bytes-=excess;measured=used;}
    else {known=false;inconsistent=true;}
  }
  if(!known){rows=used===null?[]:[{key:'unknown',label:t('storage_used'),color:'#8a969a',bytes:used}];measured=used||0;}
  const total=used===null?measured:used;
  if(known && total>measured) {
    const other=rows.find(item=>item.key==='other');
    if(other) other.bytes+=total-measured;
    else rows.push({key:'other',...storageCategories.other,bytes:total-measured});
  }
  const limit=valid(quota?.limit_bytes)&&quota.limit_bytes>0?quota.limit_bytes:null;
  const denominator=Math.max(limit||0,total);
  if(limit!==null) rows.push({key:'free',label:t('storage_free'),color:'#e9eee5',bytes:Math.max(0,limit-total)});
  return {known,total,denominator,inconsistent,discrepancy:inconsistent,segments:rows.map(item=>({...item,width:denominator>0?item.bytes/denominator*100:0}))};
}
function totals(items, selected, quota) {
  const picked = items.filter(i => selected.has(i.id) && i.selectable);
  const bytes = picked.reduce((n,i) => n + i.reclaimable_bytes, 0);
  const used = quota?.used_bytes;
  const limit = quota?.limit_bytes;
  const projectedUsed = used == null ? null : Math.max(0, used - bytes);
  return {picked, bytes, quotaPercent:percent(bytes,limit), usedPercent:percent(bytes,used),
    projectedUsed, projectedFree:limit == null || projectedUsed == null ? null : Math.max(0,limit - projectedUsed)};
}
function filterItems(items, {category='all',search='',age=0,sort='size',now=Date.now()/1000}={}) {
  const query=search.toLocaleLowerCase(DCT_LANG);
  return items.filter(i => (category === 'all' || i.category === category)
    && (!query || `${i.name} ${i.path} ${i.account || ''}`.toLocaleLowerCase(DCT_LANG).includes(query))
    && (!age || now - i.modified_at > age * 86400))
    .sort((a,b) => sort === 'oldest' ? a.modified_at - b.modified_at : sort === 'name'
      ? a.name.localeCompare(b.name,DCT_LANG) : b.reclaimable_bytes - a.reclaimable_bytes);
}

// Group presentation only. Selections and deletion requests keep each exact item.
function candidateRows(items, options={}) {
  const rows=[], groups=new Map();
  for (const item of filterItems(items.filter(i=>i.selectable), options)) {
    if (!['trash','spam','mail_trash'].includes(item.category)) {
      rows.push({...item,members:[item],grouped:false});
      continue;
    }
    const account=item.account || '';
    const key=JSON.stringify([item.category,account]);
    let group=groups.get(key);
    if (!group) {
      group={...item,id:`group:${key}`,name:item.category==='trash'?t('group_trash_name'):`${categories[item.category]} · ${account || t('group_main_account')}`,
        members:[],grouped:true,size_bytes:0,reclaimable_bytes:0,modified_at:0,paths:[]};
      groups.set(key,group);rows.push(group);
    }
    group.members.push(item);group.paths.push(item.path);
    group.size_bytes+=item.size_bytes;group.reclaimable_bytes+=item.reclaimable_bytes;
    group.modified_at=Math.max(group.modified_at,item.modified_at);
    if (item.risk==='review') group.risk='review';
  }
  for (const group of groups.values()) {
    const parents=group.paths.map(path=>path.split('/').slice(0,-1));
    // Keep a true shared prefix, even if later path components happen to match.
    let length=0;while(length<parents[0].length && parents.every(path=>path[length]===parents[0][length]))length++;
    group.path=parents[0].slice(0,length).join('/')+'/';
    group.relative_path=group.name;
    group.reason=t('group_reason',{count:group.members.length, kind: group.category==='trash'?t('kind_files'):t('kind_messages')});
    delete group.paths;
  }
  return filterItems(rows,{sort:options.sort || 'size'});
}
// ---- mail-model ----
function localDateString(date = new Date()) {
  return `${date.getFullYear()}-${String(date.getMonth()+1).padStart(2,'0')}-${String(date.getDate()).padStart(2,'0')}`;
}
function presetDate(preset, now = new Date()) {
  let year=now.getFullYear(), month=now.getMonth();
  if(preset==='month'){month--;if(month<0){month=11;year--;}}
  else if(preset==='year')year--;
  else throw new Error(t('err_period'));
  const day=Math.min(now.getDate(),new Date(year,month+1,0).getDate());
  return localDateString(new Date(year,month,day));
}
function cutoffFromDate(value, now = new Date()) {
  if(!/^\d{4}-\d{2}-\d{2}$/.test(value))throw new Error(t('err_date'));
  const [year,month,day]=value.split('-').map(Number);
  const local=new Date(year,month-1,day);
  if(year<1970 || localDateString(local)!==value || local>now)throw new Error(t('err_date_future'));
  // Freeze the first representable time if a daylight-saving change skips midnight.
  return {date:value,utc_offset_minutes:-local.getTimezoneOffset(),start_hour:local.getHours(),start_minute:local.getMinutes()};
}
function cutoffLabel(cutoff) {
  const [year,month,day]=cutoff.date.split('-');
  const offset=cutoff.utc_offset_minutes;
  const sign=offset<0?'−':'+';
  const hours=String(Math.floor(Math.abs(offset)/60)).padStart(2,'0');
  const minutes=String(Math.abs(offset)%60).padStart(2,'0');
  const time=`${String(cutoff.start_hour||0).padStart(2,'0')}:${String(cutoff.start_minute||0).padStart(2,'0')}`;
  return t('cutoff_at',{day,month,year,time,offset:`${sign}${hours}:${minutes}`});
}
function canConfirmMail({word,irreversible,allFolders,allAck,busy=false}) {
  return !busy && word===confirmMailWord() && irreversible===true && (!allFolders || allAck===true);
}
// ---- activity ----

function progressState(completed, total) {
  if (!Number.isFinite(total) || total <= 0) return {percent:null, completed:0, total:0};
  const done = Math.min(total, Math.max(0, Number.isFinite(completed) ? completed : 0));
  return {percent:Math.floor(done / total * 100), completed:done, total};
}

function groupFailures(failures = []) {
  const groups = new Map();
  for (const failure of failures) {
    const reason = String(failure.error || t('failure_default'));
    if (!groups.has(reason)) groups.set(reason, {reason, count:0, examples:[]});
    const group = groups.get(reason);
    group.count++;
    if (group.examples.length < 3 && failure.path) group.examples.push(String(failure.path));
  }
  return [...groups.values()];
}

function resultSummary({deleted=0, bytes=0, failed=0, mail=false, demo=false, interrupted=false}) {
  const single = mail ? t('unit_mail') : t('unit_item'), plural = mail ? t('unit_mails') : t('unit_items');
  const prefix = demo ? t('sim_prefix') : '';
  if (interrupted) return t('result_interrupted',{prefix, deleted});
  const word = deleted === 1 ? single + ' ' + t('word_deleted_one') : plural + ' ' + t('word_deleted_many');
  const result = deleted ? t('result_deleted',{deleted, word, bytes:formatBytes(bytes)}) : t('result_none',{single});
  return `${prefix}${result}${failed ? ' ' + t('pending_rescan',{n:failed}) : ''}`;
}

function renderDetails(container, messages = [], failures = []) {
  const doc = container.ownerDocument;
  const notes = [...new Set(messages.filter(Boolean).map(String))];
  const groups = groupFailures(failures);
  container.replaceChildren();
  container.hidden = !notes.length && !groups.length;
  if (container.hidden) return;
  const details = doc.createElement('details');
  details.className = 'result-details';
  const summary = doc.createElement('summary');
  summary.textContent = failures.length ? t('view_details',{n:failures.length}) : t('view_warnings',{n:notes.length});
  const content = doc.createElement('div');
  content.className = 'result-details-content';
  for (const text of notes.slice(0, 5)) {
    const paragraph = doc.createElement('p'); paragraph.textContent = text; content.append(paragraph);
  }
  for (const group of groups.slice(0, 5)) {
    const paragraph = doc.createElement('p');
    const reason = doc.createElement('strong'); reason.textContent = `${group.count} · ${group.reason}`;
    paragraph.append(reason); content.append(paragraph);
    const examples = doc.createElement('ul');
    for (const path of group.examples) { const item = doc.createElement('li'); item.textContent = path; examples.append(item); }
    content.append(examples);
  }
  const hint = doc.createElement('p'); hint.textContent = t('details_help');
  content.append(hint);
  const download = doc.createElement('button');
  download.type = 'button'; download.className = 'text-button'; download.textContent = t('download_full_report');
  download.addEventListener('click', () => {
    const report = [...notes, ...failures.map(f => `${f.path || ''}: ${f.error || ''}`)].join('\n');
    const url = URL.createObjectURL(new Blob([report], {type:'text/plain;charset=utf-8'}));
    const anchor = doc.createElement('a'); anchor.href = url; anchor.download = t('download_report_filename'); anchor.click();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  });
  details.append(summary, content, download); container.append(details);
}

function createActivity(doc = document) {
  const dialog = doc.getElementById('activity');
  const active = new Map();
  dialog.addEventListener('cancel', event => { if (active.size) event.preventDefault(); });
  function render() {
    doc.querySelector('main').setAttribute('aria-busy', String(active.size > 0));
    if (!active.size) { if (dialog.open) dialog.close(); return; }
    const state = [...active.values()].at(-1);
    const progress = progressState(state.completed, state.total);
    doc.getElementById('activity-title').textContent = state.title;
    doc.getElementById('activity-message').textContent = state.message;
    const bar = doc.getElementById('activity-progress');
    const label = doc.getElementById('activity-count');
    if (bar) bar.hidden = progress.percent === null;
    if (label) label.hidden = progress.percent === null;
    if (progress.percent !== null) {
      if (bar) bar.value = progress.percent;
      if (label) label.textContent = t('activity_count_label',{pct:progress.percent,completed:progress.completed.toLocaleString(DCT_LOCALE),total:progress.total.toLocaleString(DCT_LOCALE)});
    }
    if (!dialog.open) dialog.showModal();
  }
  return {
    begin(state) { const ticket = Symbol(); active.set(ticket, state); render(); return ticket; },
    update(ticket, state) { if (active.has(ticket)) { active.set(ticket, {...active.get(ticket), ...state}); render(); } },
    end(ticket) { active.delete(ticket); render(); }
  };
}
const folderLabel=name=>{
  const short=name.startsWith('INBOX.')?name.slice(6):name;
  return ({inbox:t('folder_inbox'),sent:t('folder_sent'),drafts:t('folder_drafts'),trash:t('folder_trash_short'),spam:t('cat_spam'),junk:t('cat_spam'),archive:t('folder_archive_short')})[short.toLowerCase()]||short.replaceAll('.',' / ');
};

function setupMailCleanup(host) {
  const $=id=>document.getElementById(id);
  const state={accounts:[],selected:new Set(),preview:null,loading:true,busy:host.isBusy()};
  const el=(tag,cls,text)=>{const n=document.createElement(tag);if(cls)n.className=cls;if(text!=null)n.textContent=text;return n;};
  const scope=()=>document.querySelector('input[name="mail-scope"]:checked').value;
  function notice(text,error=false){$('mail-notice').textContent=text;$('mail-notice').classList.toggle('error',error);$('mail-notice').hidden=false;}
  function invalidate(){state.preview=null;$('mail-preview-result').hidden=true;$('mail-preview-empty').hidden=false;$('mail-review').disabled=true;$('mail-notice').hidden=true;}
  function currentCutoff(){return cutoffFromDate($('mail-date').value);}
  function updateDate(){
    $('mail-date').max=localDateString();$('mail-date').min='1970-01-02';
    if($('mail-preset').value!=='custom')$('mail-date').value=presetDate($('mail-preset').value);
    try{$('mail-cutoff-help').textContent=t('mail_cutoff_help',{label:cutoffLabel(currentCutoff())});}
    catch(err){$('mail-cutoff-help').textContent=err.message;}
    invalidate();controls();
  }
  function shownAccounts(){const query=$('mail-account-search').value.toLocaleLowerCase(DCT_LANG);return state.accounts.filter(a=>a.address.toLocaleLowerCase(DCT_LANG).includes(query));}
  function renderAccounts(){
    $('mail-accounts').replaceChildren();const shown=shownAccounts();
    for(const account of shown){
      const label=el('label','mail-account'),checkbox=el('input');checkbox.type='checkbox';checkbox.checked=state.selected.has(account.address);checkbox.disabled=state.busy||state.loading;checkbox.setAttribute('aria-label',t('select_mail',{address:account.address}));
      const info=el('span','mail-account-info');info.append(el('strong','',account.address));if(account.main)info.append(el('small','',t('group_main_account')));
      label.append(checkbox,el('span','mail-account-icon','✉'),info);checkbox.addEventListener('change',()=>{checkbox.checked?state.selected.add(account.address):state.selected.delete(account.address);invalidate();renderAccounts();controls();});$('mail-accounts').append(label);
    }
    if(!shown.length)$('mail-accounts').append(el('p','mail-help',state.loading?t('mail_loading'):t('no_matching_accounts')));
    const ids=new Set(shown.map(a=>a.address)),hidden=[...state.selected].filter(a=>!ids.has(a)).length;
    $('mail-account-count').textContent=t('mail_accounts_selected',{n:state.selected.size,total:state.accounts.length})+(hidden?t('mail_outside_filter',{n:hidden}):'');
    const all=shown.length>0&&shown.every(a=>state.selected.has(a.address));
    $('mail-select-visible').textContent=all?t('deselect_visible'):t('mail_select_vis');
    $('mail-select-visible').disabled=state.busy||state.loading||!shown.length;
  }
  function controls(){
    for(const id of ['mail-reload','mail-preset','mail-account-search'])$(id).disabled=state.busy||state.loading;
    $('mail-date').disabled=state.busy||state.loading||$('mail-preset').value!=='custom';
    for(const radio of document.querySelectorAll('input[name="mail-scope"]'))radio.disabled=state.busy;
    let valid=true;try{currentCutoff();}catch{valid=false;}
    $('mail-preview').disabled=state.busy||state.loading||!state.selected.size||!valid;
    $('mail-review').disabled=state.busy||!state.preview?.items.length;
    validateConfirm();
  }
  async function loadAccounts(){
    if(host.isBusy()&&!state.loading)return;
    const ticket=host.activity.begin({title:t('preparing_mail'),message:t('mail_wait_accounts')});
    state.loading=true;invalidate();renderAccounts();controls();
    try{const data=await host.request('mail_accounts');state.accounts=data.accounts;const allowed=new Set(data.accounts.map(a=>a.address));state.selected=new Set([...state.selected].filter(a=>allowed.has(a)));}
    catch(err){notice(err.message,true);}
    finally{state.loading=false;renderAccounts();controls();host.activity.end(ticket);}
  }
  function renderPreview(){
    const result=state.preview;$('mail-preview-empty').hidden=true;$('mail-preview-result').hidden=false;
    $('mail-preview-caption').textContent=t('mail_preview_caption',{kind:result.partial?t('mail_preview_partial'):t('mail_preview_full'),label:cutoffLabel(result.cutoff),scope:result.scope==='all'?t('all_folders_label'):t('scope_spam_trash')});
    $('mail-message-total').textContent=result.messages.toLocaleString(DCT_LOCALE);$('mail-estimate').textContent=formatBytes(result.estimated_bytes);
    const pct=percent(result.estimated_bytes,result.quota?.limit_bytes);
    $('mail-estimate-percent').textContent=pct==null?t('quota_pct_na'):t('mail_quota_est',{pct:formatPercent(pct)});
    $('mail-preview-accounts').replaceChildren();
    for(const account of result.accounts){
      const detail=el('details','mail-account-result'),summary=el('summary');summary.append(el('strong','',account.address),el('span','',t('mail_account_line',{n:account.messages,bytes:formatBytes(account.estimated_bytes)})));detail.append(summary);
      const folders=el('div','mail-folder-list');
      for(const folder of account.folders){const row=el('div','breakdown-row');row.title=folder.name;row.append(el('span','',folderLabel(folder.name)),el('span','',`${folder.messages} · ${formatBytes(folder.bytes)}`));folders.append(row);}
      if(!account.messages)folders.append(el('p','mail-help',t('mail_none_found')));
      detail.append(folders);$('mail-preview-accounts').append(detail);
    }
    const warnings=[...(result.warnings||[]),...(result.quota?.error?[result.quota.error]:[])];
    renderDetails($('mail-preview-warnings'),warnings);
    controls();
  }
  async function preview(){
    if(host.isBusy()||$('mail-preview').disabled)return;
    let cutoff;try{cutoff=currentCutoff();}catch(err){notice(err.message,true);return;}
    const ticket=host.activity.begin({title:t('mail_preview_title'),message:t('mail_preview_wait')});
    host.setBusy(true);invalidate();
    try{state.preview=await host.request('mail_preview',{accounts:[...state.selected],cutoff,scope:scope()});host.onQuota(state.preview.quota);renderPreview();$('mail-notice').hidden=true;}
    catch(err){notice(err.message,true);}finally{host.setBusy(false);host.activity.end(ticket);}
  }
  function review(){
    if(!state.preview?.items.length||host.isBusy())return;
    const result=state.preview;
    $('mail-confirm-summary').textContent=t('mail_confirm_summary',{n:result.messages,label:cutoffLabel(result.cutoff),scope:result.scope==='all'?t('all_folders_label'):t('scope_spam_trash')});
    $('mail-confirm-list').replaceChildren();
    for(const account of result.accounts.filter(a=>a.messages)){
      const row=el('div','confirm-item');row.append(el('span','',t('mail_confirm_account_line',{address:account.address,n:account.messages,folders:account.folders.map(f=>folderLabel(f.name)).join(', ')})),el('strong','',formatBytes(account.estimated_bytes)));$('mail-confirm-list').append(row);
    }
    $('mail-irreversible-ack').checked=false;$('mail-all-ack').checked=false;$('mail-all-ack-row').hidden=result.scope!=='all';$('mail-confirm-word').value='';validateConfirm();$('mail-confirmation').showModal();$('mail-irreversible-ack').focus();
  }
  function validateConfirm(){
    $('mail-confirm-delete').disabled=!canConfirmMail({word:$('mail-confirm-word').value,irreversible:$('mail-irreversible-ack').checked,allFolders:state.preview?.scope==='all',allAck:$('mail-all-ack').checked,busy:state.busy});
  }
  async function remove(event){
    event.preventDefault();if($('mail-confirm-delete').disabled||!state.preview)return;
    const frozen=state.preview,ack=$('mail-all-ack').checked;
    $('mail-confirmation').close();host.setBusy(true);
    const ticket=host.activity.begin({title:host.demo?t('sim_delete'):t('mail_deleting'),message:t('mail_deleting_msg'),completed:0,total:frozen.items.length});
    let deleted=0,estimated=0,failures=[];const warnings=[];let lastRefresh=null;
    try{
      for(let offset=0;offset<frozen.items.length;offset+=DCT_BATCH){
        const result=await host.request('mail_delete',{items:frozen.items.slice(offset,offset+DCT_BATCH).map(slimItem),cutoff:frozen.cutoff,scope:frozen.scope,confirm:confirmMailWord(),irreversible_ack:true,all_folders_ack:ack});
        deleted+=result.deleted_ids.length;estimated+=result.estimated_removed_bytes;failures.push(...result.failed);warnings.push(...(result.warnings||[]));if(result.quota?.error)warnings.push(result.quota.error);host.onResult(result);lastRefresh=result.cache_refresh;host.cacheNotice(lastRefresh);
        host.activity.update(ticket,{completed:Math.min(offset+DCT_BATCH,frozen.items.length),message:t('progress_pending',{deleted,pending:failures.length})});
      }
      if(lastRefresh&&host.followCacheRefresh){
        host.activity.update(ticket,{message:t('cache_regen')});
        await host.followCacheRefresh(lastRefresh);
      }
      invalidate();
      notice(resultSummary({deleted,bytes:estimated,failed:failures.length,mail:true,demo:host.demo}),!!failures.length);
      if(failures.length||warnings.length){$('mail-preview-result').hidden=false;$('mail-preview-caption').textContent=t('op_result');$('mail-message-total').textContent=String(deleted);$('mail-estimate').textContent=formatBytes(estimated);$('mail-estimate-percent').textContent=t('mail_size_note');$('mail-preview-accounts').replaceChildren();$('mail-preview-empty').hidden=true;
        renderDetails($('mail-preview-warnings'),warnings,failures);}
    }catch(err){invalidate();notice(resultSummary({deleted,mail:true,demo:host.demo,interrupted:true})+t('reason_prefix')+(err&&err.message||err),true);$('mail-preview-result').hidden=false;$('mail-preview-empty').hidden=true;$('mail-preview-accounts').replaceChildren();$('mail-message-total').textContent=String(deleted);$('mail-estimate').textContent=formatBytes(estimated);$('mail-preview-caption').textContent=t('partial_result');$('mail-estimate-percent').textContent=t('only_confirmed');renderDetails($('mail-preview-warnings'),[...warnings,err.message],failures);}
    finally{host.setBusy(false);host.activity.end(ticket);}
  }
  $('mail-preset').addEventListener('change',updateDate);$('mail-date').addEventListener('change',updateDate);
  for(const input of document.querySelectorAll('input[name="mail-scope"]'))input.addEventListener('change',()=>{invalidate();controls();});
  $('mail-account-search').addEventListener('input',renderAccounts);
  $('mail-select-visible').addEventListener('click',()=>{const rows=shownAccounts(),all=rows.every(a=>state.selected.has(a.address));for(const row of rows)all?state.selected.delete(row.address):state.selected.add(row.address);invalidate();renderAccounts();controls();});
  $('mail-reload').addEventListener('click',loadAccounts);$('mail-preview').addEventListener('click',preview);$('mail-review').addEventListener('click',review);
  for(const button of document.querySelectorAll('.mail-close'))button.addEventListener('click',()=>$('mail-confirmation').close());
  for(const id of ['mail-irreversible-ack','mail-all-ack'])$(id).addEventListener('change',validateConfirm);
  $('mail-confirm-word').addEventListener('input',validateConfirm);$('mail-confirm-form').addEventListener('submit',remove);
  updateDate();if(!host.deferInitial)loadAccounts();
  return {setBusy(value){state.busy=value;renderAccounts();controls();},invalidate,reload:loadAccounts};
}
// ---- app ----
const $ = id => document.getElementById(id);
const demo = false;
const state={items:[],selected:new Set(),quota:{},category:'all',page:0,pageSize:9,busy:false,scannedAt:0,storage:{status:'loading'},storageStale:false,scanJob:null,analysisToken:null,scanStop:false};
let storageSequence=0;
let mailControls;
const activity = createActivity();
const icons={trash:'♧',logs:'≡',backups:'▤',spam:'✉',mail_trash:'✉'};
const riskText={review:t('risk_review'),protected:t('risk_protected')};
function node(tag, cls, text) { const el=document.createElement(tag); if(cls)el.className=cls;if(text!=null)el.textContent=text;return el; }
function memberCount(item){const count=item.members.length;const kind=item.category==='trash'?(count===1?t('kind_file'):t('kind_files')):(count===1?t('kind_message'):t('kind_messages'));return `${count} ${kind}`;}
function message(text,error=false){$('notice').textContent=text;$('notice').classList.toggle('error',error);$('notice').hidden=false;}
function warnings(messages=[],failures=[]){renderDetails($('warnings'),messages,failures);}
function spamItems(){return state.items.filter(item=>item.selectable&&item.category==='spam');}
function cacheNotice(refresh){
  if(!refresh)return;
  $('cache-notice').hidden=false;$('cache-message').textContent=refresh.message;
  if(refresh.status==='built'){
    $('cache-retry').textContent=t('cache_retry_other');
    return;
  }
  if(refresh.status==='building'){
    $('cache-retry').textContent=t('cache_retrying');
    return;
  }
  const seconds=Math.max(1,refresh.retry_after_seconds||30);
  $('cache-retry').textContent=t('cache_retry_wait',{seconds});
}
async function followCacheRefresh(initial){
  let refresh=initial;
  for(let attempt=0;attempt<8&&refresh&&['building','cleared','pending'].includes(refresh.status);attempt++){
    cacheNotice(refresh);
    await new Promise(resolve=>setTimeout(resolve,Math.max(1000,(refresh.retry_after_seconds||3)*1000)));
    const data=await request('refresh',{poll:true});
    refresh=data.cache_refresh;state.quota=data.quota;
    if(data.storage){state.storage=data.storage;state.storageStale=false;renderStorage();}
    renderQuota();
  }
  cacheNotice(refresh);
  return refresh;
}

// DirectAdmin drops POST bodies > 131072 bytes: send only the fields the server revalidates, in small batches.
function slimItem(i){ const o={}; for (const k of ['id','relative_path','account','mailbox_guid','uid','uid_validity','fingerprint']) if (i[k] !== undefined) o[k]=i[k]; return o; }
const DCT_BATCH = 100;
function dctFetch(url, opts, ms){
  const ctl = typeof AbortController === 'function' ? new AbortController() : null;
  const timer = ctl ? setTimeout(()=>ctl.abort(), ms || 90000) : null;
  if (ctl) opts.signal = ctl.signal;
  return fetch(url, opts).then(r=>{ if(timer) clearTimeout(timer); return r; }, e=>{ if(timer) clearTimeout(timer); throw (e && e.name==='AbortError') ? new Error(t('request_timeout')) : new Error(t('request_contact',{error:(e && e.message || e)})); });
}
function dctForm(body){ return 'payload=' + encodeURIComponent(JSON.stringify(body)); }
function apiBase(){
  if (window.DCT_CFG && window.DCT_CFG.api) return window.DCT_CFG.api;
  // /CMD_PLUGINS[_ADMIN|_RESELLER]/dct/... → sibling api.raw
  const path = location.pathname.replace(/\/+$/,'');
  if (/\/api\.raw$/i.test(path)) return path;
  return path.replace(/\/[^/]*$/,'') + '/api.raw';
}
function targetUser(){
  return document.body.dataset.targetUser || '';
}
async function request(action,body){
  const url = new URL(apiBase(), location.href);
  url.search = '';
  url.searchParams.set('action', action);
  if (body && window.DCT_CFG && window.DCT_CFG.csrf) url.searchParams.set('csrf', window.DCT_CFG.csrf);
  const user = targetUser();
  if (user) url.searchParams.set('user', user);
  const response = await dctFetch(url.toString(), {
    method: body ? 'POST' : 'GET',
    credentials: 'same-origin',
    cache: 'no-store',
    headers: body ? {'Content-Type':'application/x-www-form-urlencoded'} : {},
    body: body ? dctForm(body) : undefined
  }, 90000);
  let data;
  try { data = await response.json(); }
  catch { throw new Error(t('session_maybe_expired')); }
  if (!response.ok || data.error) throw new Error(data.error || t('request_failed'));
  return data;
}
function filters(){return {category:state.category,search:$('search').value,age:Number($('age').value),sort:$('sort').value};}
async function batchRequest(action,body){
  for(let attempt=0;;attempt++){
    try{return await request(action,body);}
    catch(err){if(attempt>=5||!err.message.includes(t('busy_other_batch')))throw err;await new Promise(resolve=>setTimeout(resolve,1000));}
  }
}
function visible(){return candidateRows(state.items,filters());}
function renderStorage(){
  const report=storageSegments(state.quota,state.storage);
  $('storage-bar').replaceChildren();$('storage-legend').replaceChildren();
  const descriptions=[];
  for(const item of report.segments){
    const text=`${item.label}: ${formatBytes(item.bytes)}`;
    const segment=node('span','storage-segment');segment.style.width=`${item.width}%`;segment.style.backgroundColor=item.color;segment.title=text;
    $('storage-bar').append(segment);
    const entry=node('span','storage-key'),dot=node('i','storage-dot');dot.style.backgroundColor=item.color;
    entry.append(dot,node('span','',item.label),node('strong','',formatBytes(item.bytes)));$('storage-legend').append(entry);descriptions.push(text);
  }
  $('storage-bar').setAttribute('aria-label',descriptions.join('. ')||t('storage_checking'));
  $('storage-bar').setAttribute('aria-busy',String(state.storage.status==='loading'));
  $('storage-refresh').disabled=state.storage.status==='loading';
  $('usage-caption').textContent=state.quota.used_bytes==null?t('usage_unavailable'):state.quota.limit_bytes?t('used_currently',{pct:formatPercent(percent(state.quota.used_bytes,state.quota.limit_bytes))}):t('usage_current');
  $('storage-note').textContent=state.storage.status==='loading'?t('storage_note_loading2'):report.inconsistent?
    t('storage_mismatch'):!report.known?
    t('storage_unavailable'):
    state.storage.source==='filesystem/du'?(state.storage.message||t('storage_note_fs_du')):
    t('storage_note_ok');
}
async function loadStorage(){
  const sequence=++storageSequence;state.storageStale=false;state.storage={status:'loading'};renderStorage();
  try{const data=await request('storage');if(sequence===storageSequence)state.storage=data.storage;}
  catch{if(sequence===storageSequence)state.storage={status:'unavailable'};}
  finally{if(sequence===storageSequence){renderStorage();renderQuota();}}
}
function renderQuota(){
  const q=state.quota;
  const measured=(state.storage&&state.storage.status==='ok'&&Number.isFinite(state.storage.total_bytes))?state.storage.total_bytes:null;
  const usedB=(q.used_bytes==null)?measured:q.used_bytes;
  $('quota-limit').textContent=q.limit_bytes != null ? formatBytes(q.limit_bytes) : q.unlimited ? t('unlimited') : q.unavailable ? t('unavailable') : q.source ? t('undefined') : '—';
  $('quota-used').textContent=formatBytes(usedB);
  $('quota-free').textContent=q.limit_bytes != null ? formatBytes(q.free_bytes) : q.unlimited ? t('no_limit') : '—';
  $('quota-used-percent').textContent=q.limit_bytes ? t('of_quota',{pct:formatPercent(percent(usedB,q.limit_bytes))}) : q.unlimited ? t('quota_unlimited') : (q.used_bytes==null&&usedB!=null) ? t('quota_disk_measured') : q.error ? t('quota_unavailable_msg') : t('quota_from_da');
  $('quota-free-percent').textContent=q.limit_bytes ? t('available_pct',{pct:formatPercent(percent(q.free_bytes,q.limit_bytes))}) : q.unlimited ? t('quota_unlimited_plan') : t('no_quota_pct');
  const candidates=state.items.filter(i=>i.selectable);
  const total=candidates.reduce((n,i)=>n+i.reclaimable_bytes,0);
  $('recoverable').textContent=formatBytes(total);
  $('recoverable-detail').textContent=t('candidates_savings',{n:candidates.length});
  $('usage-caption').textContent=q.limit_bytes ? t('used_currently',{pct:formatPercent(percent(q.used_bytes,q.limit_bytes))}) : q.unlimited ? t('quota_unlimited') : t('usage_no_finite');
}
function renderTabs(){
  $('categories').replaceChildren();
  const rows=candidateRows(state.items);
  for(const [key,label] of Object.entries(categories)){
    const button=node('button','category-tab',label);button.type='button';button.setAttribute('aria-pressed',String(state.category===key));
    button.append(node('span','',String(key==='all'?rows.length:rows.filter(i=>i.category===key).length)));
    button.disabled=state.busy;
    button.addEventListener('click',()=>{state.category=key;state.page=0;renderTabs();renderTable();renderSelection();});
    $('categories').append(button);
  }
}
function renderTable(){
  const filtered=visible(),pages=Math.max(1,Math.ceil(filtered.length/state.pageSize));state.page=Math.min(state.page,pages-1);
  const page=filtered.slice(state.page*state.pageSize,(state.page+1)*state.pageSize);
  $('file-list').replaceChildren();
  for(const item of page){
    const selected=item.members.filter(member=>state.selected.has(member.id)).length;
    const row=node('tr',item.grouped?'is-group':'');row.classList.toggle('is-selected',selected>0);
    const checkCell=node('td','check-cell'),check=node('input');check.type='checkbox';check.checked=selected===item.members.length;check.indeterminate=selected>0&&!check.checked;check.disabled=state.busy;check.setAttribute('aria-label',t('select_item',{path:item.relative_path}));check.title=item.reason;
    check.addEventListener('change',()=>{for(const member of item.members)check.checked?state.selected.add(member.id):state.selected.delete(member.id);renderTable();renderSelection();});checkCell.append(check);
    const fileCell=node('td'),name=node('div','file-name'),info=node('div','file-info');info.append(node('strong','',item.grouped?item.name:item.account?t('message_uid',{account:item.account,uid:item.uid}):item.name));if(item.grouped)info.append(node('span','group-count',memberCount(item)));const path=node('code','',item.path);path.title=item.path;info.append(path);name.append(node('span',`file-symbol ${item.category}`,icons[item.category]||'▤'),info);fileCell.append(name);fileCell.title=item.reason;
    const days=Math.max(0,Math.floor((Date.now()/1000-item.modified_at)/86400));
    const date=node('td','modified',new Date(item.modified_at*1000).toLocaleDateString(DCT_LOCALE,{day:'2-digit',month:'short',year:'numeric'}));date.append(node('small','',t('relative_ago',{n:days, unit: days===1?t('unit_day'):t('unit_days')})));
    const size=node('td','size-cell size-value',formatBytes(item.reclaimable_bytes));size.title=t('logical_size',{bytes:formatBytes(item.size_bytes)});
    const risk=node('td'),badge=node('span',`badge ${item.risk}`,riskText[item.risk]);badge.title=item.reason;risk.append(badge);row.append(checkCell,fileCell,date,size,risk);$('file-list').append(row);
  }
  $('empty').hidden=filtered.length>0;
  const elements=filtered.reduce((sum,row)=>sum+row.members.length,0);
  $('visible-count').textContent=t('rows_elements',{rows:filtered.length,elements})+(state.category!=='all'?t('in_category',{category:categories[state.category].toLocaleLowerCase(DCT_LANG)}):'');
  $('page-info').textContent=filtered.length?t('page_showing',{from:state.page*state.pageSize+1,to:Math.min((state.page+1)*state.pageSize,filtered.length),total:filtered.length}):t('page_empty');
  $('previous-page').disabled=state.busy||!state.page;$('next-page').disabled=state.busy||state.page>=pages-1;
  updateSelectAll();
}
function updateSelectAll(){
  const eligible=visible().flatMap(row=>row.members),count=eligible.filter(i=>state.selected.has(i.id)).length;
  $('select-all').checked=eligible.length>0&&count===eligible.length;
  $('select-all').indeterminate=count>0&&count<eligible.length;
  $('select-all').disabled=state.busy||!eligible.length;
}
function renderSelection(){
  const tot=totals(state.items,state.selected,state.quota);
  $('selected-size').textContent=formatBytes(tot.bytes);$('selected-quota-percent').textContent=formatPercent(tot.quotaPercent);$('selected-used-percent').textContent=formatPercent(tot.usedPercent);
  $('projected-free').textContent=formatBytes(tot.projectedFree);
  $('selected-count').textContent=tot.picked.length?t('elements_selected',{n:tot.picked.length}):t('plan_none');
  const shownIds=new Set(visible().flatMap(row=>row.members.map(i=>i.id)));const hidden=tot.picked.filter(i=>!shownIds.has(i.id)).length;
  $('hidden-selected').textContent=hidden?t('hidden_outside_filter',{n:hidden}):'';
  $('review').disabled=state.busy||!tot.picked.length;
  $('clear-selection').disabled=state.busy||!tot.picked.length;
  $('select-spam').disabled=state.busy||!spamItems().length;
  $('empty-spam').disabled=state.busy||!spamItems().length;
  $('selection-breakdown').replaceChildren();
  for(const [key,label] of Object.entries(categories)){
    if(key==='all')continue;
    const bytes=tot.picked.filter(i=>i.category===key).reduce((n,i)=>n+i.reclaimable_bytes,0);
    const row=node('div','breakdown-row');row.append(node('span','',label),node('strong','',formatBytes(bytes)));$('selection-breakdown').append(row);
  }
  const limit=state.quota.limit_bytes;
  const used=state.quota.used_bytes;
  const current=limit>0 && used!=null ? Math.min(100,Math.max(0,used/limit*100)) : 0;
  const projected=limit>0&&tot.projectedUsed!=null ? Math.min(100,Math.max(0,tot.projectedUsed/limit*100)) : 0;
  // Over-quota usage must be removed before the bar can show newly free quota.
  $('bar-used').style.width=`${projected}%`;$('bar-selected').style.width=`${Math.max(0,current-projected)}%`;
  $('usage-bar').setAttribute('aria-label',t('usage_bar_aria',{used:formatBytes(used),selected:formatBytes(tot.bytes),free:formatBytes(tot.projectedFree)}));
  $('projected-label').textContent=tot.picked.length&&limit?t('projected_free_est',{pct:formatPercent(percent(tot.projectedFree,limit))}):t('projected_pick');
  $('usage-projection').hidden=!tot.picked.length;
  renderStorage();
}
function render(){renderQuota();renderTabs();renderTable();renderSelection();}
function busy(value){state.busy=value;document.body.classList.toggle('loading',value);$('scan').disabled=value;$('refresh-quota').disabled=value;if($('reset-demo'))$('reset-demo').disabled=value;$('select-spam').disabled=value||!spamItems().length;$('empty-spam').disabled=value||!spamItems().length;for(const id of ['search','age','sort'])$(id).disabled=value;mailControls?.setBusy(value);render();if(!value&&state.storageStale&&state.scannedAt)loadStorage();}
async function scan(){
  if(state.busy)return;
  const ticket=activity.begin({title:t('activity_title_default'),message:t('activity_preparing')});
  try{state.scanStop=false;busy(true);}catch(err){activity.end(ticket);message(t('ui_internal_error',{error:(err&&err.message||err)}),true);return;}
  $('notice').hidden=true;$('activity-stop').hidden=false;$('activity-stop').disabled=false;$('activity-stop').textContent=t('pause_scan');
  try{
    if(!state.scanJob){
      const data=await batchRequest('scan_start',{});state.scanJob=data.scan;state.analysisToken=null;state.items=[];state.selected.clear();state.quota=data.quota;
      $('account-name').textContent=data.scan.account.username;$('analysis-account').textContent=t('analyzed_account',{user:data.scan.account.username});render();
    }
    while(!state.scanJob.done&&!state.scanStop){
      const p=state.scanJob;
      activity.update(ticket,{title:p.phase==='files'?t('reviewing_files'):t('reviewing_mail'),message:p.phase==='files'?
        t('scan_progress_cont',{files:p.files_visited.toLocaleString(DCT_LOCALE),dirs:p.directories.toLocaleString(DCT_LOCALE)}):
        t('mail_accounts_progress',{done:p.mail_accounts_done,total:p.mail_accounts_total,visited:p.mail_visited.toLocaleString(DCT_LOCALE)})});
      const data=await batchRequest('scan_step',{token:p.token});state.scanJob=data.scan;
    }
    if(state.scanStop){message(t('scan_paused'));return;}
    let offset=0;const items=[];
    do{
      activity.update(ticket,{title:t('preparing_results'),message:t('items_prepared',{ready:items.length.toLocaleString(DCT_LOCALE),total:state.scanJob.candidates.toLocaleString(DCT_LOCALE)})});
      const data=await batchRequest('scan_results',{token:state.scanJob.token,offset});items.push(...data.items);if(data.quota)state.quota=data.quota;offset=data.next_offset;
    }while(offset!==null);
    const p=state.scanJob;state.items=items;state.analysisToken=p.token;state.scannedAt=p.created;state.storageStale=true;state.page=0;state.scanJob=null;
    $('scan-meta').textContent=t('scan_meta_done',{status:p.partial?t('scan_partial'):t('scan_complete'),when:new Date(p.created*1000).toLocaleString(DCT_LOCALE),visited:p.visited.toLocaleString(DCT_LOCALE)});
    warnings([...p.warnings,...(state.quota.error?[state.quota.error]:[])]);
  }catch(err){if(err.message===t('err_scan_expired')||err.message===t('err_scan_gone')||/venció|ya no está disponible|expired|no longer available/i.test(err.message))state.scanJob=null;message(err.message,true);if(!state.scannedAt)$('account-name').textContent=t('account_pending');}
  finally{$('activity-stop').hidden=true;$('scan').textContent=state.scanJob?t('continue_scan'):t('rescan');busy(false);activity.end(ticket);}
}
function review(){
  const tot=totals(state.items,state.selected,state.quota);if(!tot.picked.length)return;
  $('confirm-summary').textContent=t('confirm_summary',{count:tot.picked.length, bytes:formatBytes(tot.bytes), pct:formatPercent(tot.quotaPercent)});
  $('confirm-list').replaceChildren();
  for(const item of candidateRows(tot.picked)){const row=node('div','confirm-item');row.append(node('span','',item.grouped?`${item.name} · ${memberCount(item)} · ${item.path}`:item.path),node('strong','',formatBytes(item.reclaimable_bytes)));$('confirm-list').append(row);}
  $('backup-ack-row').hidden=!tot.picked.some(i=>i.category==='backups');$('backup-ack').checked=false;$('confirm-word').value='';validateConfirm();$('confirmation').showModal();$('confirm-word').focus();
}
function validateConfirm(){ $('confirm-delete').disabled=state.busy||$('confirm-word').value!==confirmDeleteWord()||(!$('backup-ack-row').hidden&&!$('backup-ack').checked); }
async function performDelete(event){
  event.preventDefault();if($('confirm-delete').disabled)return;
  const items=totals(state.items,state.selected,state.quota).picked;
  const backupAck=$('backup-ack').checked;
  mailControls?.invalidate();
  $('confirmation').close();busy(true);
  const ticket=activity.begin({title:demo?t('sim_cleanup'):t('freeing_space'),message:t('validating_selection'),completed:0,total:items.length});
  let deleted=0,estimated=0,failures=[];const notices=[];let lastRefresh=null;
  try{
    for(let offset=0;offset<items.length;offset+=DCT_BATCH){
      const result=await request('delete',{items:items.slice(offset,offset+DCT_BATCH).map(slimItem),confirm:confirmDeleteWord(),backups_ack:backupAck,analysis_token:state.analysisToken});
      const ids=new Set(result.deleted_ids);deleted+=ids.size;estimated+=result.estimated_removed_bytes;failures.push(...result.failed);
      state.items=state.items.filter(i=>!ids.has(i.id));for(const id of ids)state.selected.delete(id);state.quota=result.quota;
      for(const failure of result.failed)state.selected.delete(failure.id);
      notices.push(...(result.warnings||[]));if(result.quota?.error)notices.push(result.quota.error);render();
      lastRefresh=result.cache_refresh;cacheNotice(lastRefresh);
      activity.update(ticket,{completed:Math.min(offset+DCT_BATCH,items.length),message:t('progress_pending',{deleted,pending:failures.length})});
    }
    if(lastRefresh){
      activity.update(ticket,{message:t('cache_rebuild')});
      await followCacheRefresh(lastRefresh);
    }
    message(resultSummary({deleted,bytes:estimated,failed:failures.length,demo}),!!failures.length);
    warnings(notices,failures);
  }catch(err){message(resultSummary({deleted,demo,interrupted:true})+t('reason_prefix')+(err&&err.message||err),true);warnings([...notices,err.message],failures);state.selected.clear();}
  finally{state.storageStale=true;busy(false);activity.end(ticket);}
}
$('scan').addEventListener('click',scan);
$('activity-stop').addEventListener('click',()=>{state.scanStop=true;$('activity-stop').disabled=true;$('activity-stop').textContent=t('pausing_scan');});
$('storage-refresh').addEventListener('click',loadStorage);
$('refresh-quota').textContent=t('refresh_quota');
$('refresh-quota').addEventListener('click',async()=>{
  if(state.busy)return;
  const ticket=activity.begin({title:t('activity_quota'),message:t('activity_quota_msg')});
  busy(true);
  try{
    const data=await request('refresh',{});
    state.quota=data.quota;
    if(data.storage){state.storage=data.storage;state.storageStale=false;renderStorage();}
    else state.storageStale=true;
    await followCacheRefresh(data.cache_refresh);
    data.quota.error?message(t('quota_refresh_fail'),true):message(t('quota_refresh_ok'));
    warnings(data.quota.error?[data.quota.error]:[]);
  }catch(err){message(t('quota_update_fail'),true);warnings([err.message]);}
  finally{busy(false);activity.end(ticket);}
});
$('select-all').addEventListener('change',()=>{for(const item of visible().flatMap(row=>row.members))$('select-all').checked?state.selected.add(item.id):state.selected.delete(item.id);renderTable();renderSelection();});
$('select-spam').addEventListener('click',()=>{const items=spamItems();if(!items.length)return;for(const item of items)state.selected.add(item.id);state.category='spam';state.page=0;render();});
$('empty-spam').addEventListener('click',()=>{const items=spamItems();if(!items.length)return;state.selected=new Set(items.map(item=>item.id));state.category='spam';state.page=0;render();review();});
$('clear-selection').addEventListener('click',()=>{state.selected.clear();renderTable();renderSelection();});
for(const id of ['search','age','sort'])$(id).addEventListener(id==='search'?'input':'change',()=>{state.page=0;renderTable();renderSelection();});
$('previous-page').addEventListener('click',()=>{state.page--;renderTable();});$('next-page').addEventListener('click',()=>{state.page++;renderTable();});
$('review').addEventListener('click',review);for(const button of document.querySelectorAll('.close-dialog'))button.addEventListener('click',()=>$('confirmation').close());
$('confirm-word').addEventListener('input',validateConfirm);$('backup-ack').addEventListener('change',validateConfirm);$('confirm-form').addEventListener('submit',performDelete);
if(demo){$('demo-banner').hidden=false;$('reset-demo').addEventListener('click',async()=>{try{await request('reset',{});mailControls?.invalidate();scan();}catch(err){message(err.message,true);}});}
mailControls=setupMailCleanup({request,demo,deferInitial:(document.body.dataset.mode||'user')!=='user',isBusy:()=>state.busy,setBusy:busy,cacheNotice,followCacheRefresh,activity,
  onQuota(quota){state.quota=quota;render();},
  onResult(result){const ids=new Set(result.deleted_ids);state.items=state.items.filter(i=>!ids.has(i.id));for(const id of ids)state.selected.delete(id);state.quota=result.quota;state.storageStale=true;render();}
});
window.DCT_bootAccount = function(user){
  document.body.dataset.targetUser = user || '';
  state.items=[]; state.selected.clear(); state.analysisToken=null; state.scanJob=null; state.quota={}; state.storage={status:'loading'};
  Promise.resolve(scan()).catch(err=>{message(err&&err.message||String(err),true);}).then(()=>{if(mailControls&&mailControls.reload)mailControls.reload();});
};
// En modo admin/reseller no analizar hasta elegir cuenta.
if ((document.body.dataset.mode || 'user') === 'user') {
  scan();
}
// Footer credit

(function patchFooter(){
  const foot = document.querySelector('.footer, .site-footer');
  if (!foot) return;
  foot.replaceChildren();
  const left = document.createElement('span');
  left.append('DCT v' + DCT_VERSION + ' · ');
  const a = document.createElement('a');
  a.href = 'https://denialhost.com';
  a.target = '_blank';
  a.rel = 'noopener noreferrer';
  a.textContent = 'DenialHost';
  left.append(a);
  const right = document.createElement('span');
  right.textContent = t('footer_units_note');
  foot.append(left, right);
})();

})();
