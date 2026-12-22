// The page served by the hub: bags, stock, grind settings, latest shots.
#pragma once
#include <Arduino.h>

static const char PAGE[] PROGMEM = R"HTML(<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Café</title>
<link href="https://fonts.googleapis.com/css2?family=Doto:wght@900&family=Space+Grotesk:wght@400;500;700&family=Space+Mono:wght@400;700&display=swap" rel="stylesheet">
<style>
:root{--ink:#000;--paper:#fff;--red:#E5402A;--mute:#5a5a5a}
*{box-sizing:border-box}
body{margin:0;background:var(--paper);color:var(--ink);font-family:'Space Grotesk',system-ui,sans-serif;font-size:17px}
main{max-width:560px;margin:0 auto;padding:0 16px 48px}
.bar{display:flex;gap:10px;align-items:center;padding:14px 0;border-bottom:2px solid var(--ink);font-family:'Space Mono',monospace;font-size:12px;letter-spacing:1px;text-transform:uppercase}
.pill{background:var(--ink);color:var(--paper);padding:4px 10px;font-weight:700}
.lab{font-family:'Space Mono',monospace;font-size:11px;letter-spacing:2px;text-transform:uppercase;color:var(--mute)}
h2{font-family:'Space Mono',monospace;font-size:12px;letter-spacing:2px;text-transform:uppercase;margin:32px 0 0;padding-bottom:8px;border-bottom:2px solid var(--ink)}
.hero{display:flex;gap:16px;align-items:flex-end;justify-content:space-between;padding:20px 0}
.hero>div:last-child{flex:none;white-space:nowrap}
.hero .name{font-size:44px;font-weight:700;letter-spacing:-1.5px;line-height:1}
.num{font-family:'Doto',monospace;font-weight:900;line-height:.95;letter-spacing:-2px}
.row{display:grid;grid-template-columns:1fr auto auto;gap:14px;align-items:center;padding:14px 0;border-bottom:1px solid var(--ink)}
.row.on{background:var(--ink);color:var(--paper);margin:0 -16px;padding:14px 16px}
.row.on .lab{color:#cfcfcf}
.row b{font-size:22px}
.stock{display:grid;grid-template-columns:repeat(10,1fr);gap:2px;height:10px;margin-top:6px;max-width:180px}
.stock i{border:1.5px solid currentColor}.stock i.f{background:currentColor}
button{font:700 12px 'Space Mono',monospace;letter-spacing:1px;text-transform:uppercase;min-height:44px;padding:0 14px;border:2px solid var(--ink);background:var(--paper);color:var(--ink);cursor:pointer}
button.main{background:var(--ink);color:var(--paper)}
.row.on button{border-color:var(--paper);background:var(--ink);color:var(--paper)}
form{display:grid;grid-template-columns:1fr 1fr;gap:12px;padding:16px 0}
label{display:flex;flex-direction:column;gap:4px}
label.wide{grid-column:1/-1}
input{font:500 17px 'Space Grotesk',sans-serif;min-height:44px;padding:0 10px;border:2px solid var(--ink);border-radius:0;background:var(--paper);color:var(--ink);width:100%}
.shot{display:grid;grid-template-columns:auto 1fr auto;gap:12px;align-items:baseline;padding:12px 0;border-bottom:1px solid var(--ink)}
.tag{font:700 12px 'Space Mono',monospace;padding:2px 8px;border:2px solid var(--ink)}
.tag.bad{background:var(--red);border-color:var(--red);color:#000}
.empty{padding:16px 0;color:var(--mute)}
.wide{grid-column:1/-1}
details.wide{border-top:1px solid var(--ink);padding:4px 0}
details.wide>summary{cursor:pointer;min-height:44px;padding:12px 0;font-weight:700}
.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:12px;padding:6px 0}
.hero>div,.row>div,.shot span,label,details,form>*{min-width:0;overflow-wrap:anywhere}
textarea,select{width:100%;padding:8px;font:inherit;color:inherit;background:var(--paper);border:2px solid currentColor;border-radius:0;min-height:44px}
.recipe{border-top:1px solid;padding:12px 0;line-height:1.55}
.recipe span{display:inline-block;margin-right:10px}
.recipe p{margin:4px 0}
a{color:inherit;text-underline-offset:3px}
#notice{position:sticky;bottom:10px;background:var(--ink);color:var(--paper);padding:12px}
#notice:empty{display:none}
button:disabled{opacity:.55}
@media(max-width:480px){
  .hero{align-items:center;gap:12px}.hero .name{font-size:30px}.hero .num{font-size:46px!important}
  .row{grid-template-columns:1fr 1fr;gap:8px}.row>div{grid-column:1/-1}
  .shot{grid-template-columns:1fr auto;gap:6px}.shot .lab{grid-column:1/-1}
  .bar{letter-spacing:0}.tag{max-width:96px}.lab{letter-spacing:1px}
}
</style>
</head>
<body>
<main>
<div class="bar"><span class="pill" id="machine">…</span><span id="sensors"></span><span style="flex:1"></span><span id="date"></span></div>
<div id="hero"></div>
<h2 data-en="My coffees">Mes cafés</h2>
<div id="cafes"></div>
<div id="archived"></div>
<h2 id="formTitle">Nouveau sachet</h2>
<form id="form">
<input type="hidden" name="id">
<label class="wide"><span class="lab" data-en="Name">Nom</span><input name="name" required maxlength="96" autocomplete="off"></label>
<label class="wide"><span class="lab" data-en="Roaster">Torréfacteur</span><input name="roaster" maxlength="96"></label>
<label><span class="lab" data-en="Origin">Origine</span><input name="origin" maxlength="96" autocomplete="off"></label>
<label><span class="lab" data-en="Roasted on">Torréfié le</span><input name="roast" type="date"></label>
<label><span class="lab" data-en="Bag (g)">Sachet (g)</span><input name="bag" type="number" inputmode="decimal" min="1" max="5000" step="any" required value="250"></label>
<label><span class="lab" data-en="Left (g)">Reste (g)</span><input name="stock" type="number" inputmode="decimal" min="0" max="5000" step="any" required value="250"></label>
<label class="wide"><span class="lab" data-en="Price per bag">Prix du sachet</span><input name="price" type="number" min="0" max="10000" step="0.01" inputmode="decimal"></label>
<label><span class="lab" id="grindLabel" data-en="Grind">Mouture</span><input name="grind" type="number" inputmode="decimal" step="any"></label>
<label><span class="lab">Dose (g)</span><input name="dose" type="number" inputmode="decimal" min="5" max="30" step="0.5" value="18"></label>
<label><span class="lab" data-en="Target yield (g)">En tasse (g)</span><input name="target_y" type="number" min="5" max="150" step="any" inputmode="decimal" placeholder="2 × dose"></label>
<label><span class="lab" data-en="Target time (s)">Durée cible (s)</span><input name="target_s" type="number" min="12" max="90" step="any" inputmode="decimal" placeholder="25–30"></label>
<details class="wide">
<summary data-en="Origin and roasting">Terroir et torréfaction</summary>
<div class="grid">
<label><span class="lab" data-en="Region">Région</span><input name="region" maxlength="96"></label>
<label><span class="lab" data-en="Variety">Variété</span><input name="variety" maxlength="96"></label>
<label><span class="lab" data-en="Process">Procédé</span><input name="process" maxlength="96"></label>
<label><span class="lab">Altitude</span><input name="altitude" maxlength="64" placeholder="1 500–1 900 m"></label>
<label><span class="lab" data-en="Roast level">Torréfaction</span>
<select name="roast_level"><option value="">—</option>
<option value="light" data-en="Light">Claire</option><option value="medium-light" data-en="Medium-light">Mi-claire</option>
<option value="medium" data-en="Medium">Moyenne</option><option value="medium-dark" data-en="Medium-dark">Mi-foncée</option>
<option value="dark" data-en="Dark">Foncée</option></select></label>
<label><span class="lab" data-en="Bean size">Taille du grain</span><input name="bean_size" maxlength="64"></label>
<label><span class="lab" data-en="Rest min (days)">Repos min (j)</span><input name="rest_min" type="number" min="1" max="365"></label>
<label><span class="lab" data-en="Rest max (days)">Repos max (j)</span><input name="rest_max" type="number" min="1" max="365"></label>
<label class="wide"><span class="lab" data-en="Product page">Fiche produit</span><input name="source" type="url" pattern="https?://.+" maxlength="384"></label>
</div></details>
<details class="wide">
<summary data-en="Flavour and brewing methods">Dégustation et préparation</summary>
<div class="grid">
<label class="wide"><span class="lab" data-en="Aromas, separated by commas">Arômes séparés par des virgules</span><input name="aromas" maxlength="180"></label>
<label><span class="lab" data-en="Acidity / 5">Acidité / 5</span><input name="acidity" type="number" min="1" max="5"></label>
<label><span class="lab" data-en="Body / 5">Corps / 5</span><input name="body" type="number" min="1" max="5"></label>
<label><span class="lab" data-en="Sweetness / 5">Sucrosité / 5</span><input name="sweetness" type="number" min="1" max="5"></label>
<label class="wide"><span class="lab" data-en="Methods, separated by commas">Méthodes séparées par des virgules</span><input name="methods" maxlength="100" placeholder="Espresso, Latte, Filter"></label>
<label><span class="lab" data-en="Filter dose (g)">Dose filtre (g)</span><input type="number" min="0.1" max="500" step="any" name="filter_g"></label>
<label><span class="lab" data-en="Water (ml)">Eau (ml)</span><input type="number" min="1" max="5000" step="any" name="filter_ml"></label>
<label><span class="lab" data-en="Filter time (s)">Durée filtre (s)</span><input type="number" min="1" max="3600" step="any" name="filter_s"></label>
<label class="wide"><span class="lab">Notes</span><textarea rows="3" name="notes" maxlength="360"></textarea></label>
</div></details>
<button class="main" type="submit" data-en="Save">Enregistrer</button>
<button type="button" id="cancel" data-en="Cancel">Annuler</button>
<button type="button" id="archive" class="wide" hidden data-en="Archive this bag (finished)" style="grid-column:1/-1">Archiver ce sachet (terminé)</button>
</form>
<h2 data-en="Latest shots">Derniers shots</h2>
<div id="shots"></div>
<div id="notice" role="status"></div>
</main>
<script>
const $ = (id) => document.getElementById(id);
const esc = (s) => String(s ?? '').replace(/[&<>"]/g, (c) => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
let state = null;
const en = () => !!state && state.lang === 'en';
const T = (f, e) => en() ? e : f;
const mark = (n) => n == null ? '–' : fr(n, state.grinder?.decimals ?? 1);
const money = (n) => fr(n, 2) + ' ' + (state.currency || '€');
const fr = (n, d = 1) => en() ? Number(n).toFixed(d) : Number(n).toFixed(d).replace('.', ',');
let editing = null, original = {}, creationKey = null, posting = false, change = 0;
const form = $('form');
const fields = [...form.querySelectorAll('[name]')];
const notice = text => { $('notice').textContent = text; };

function recipe(c) {
  const dose = c.dose || 18;
  const cost = c.price > 0 && c.bag > 0 ? money(c.price * dose / c.bag) + T('/tasse', '/cup') : '';
  const flavours = [[T('Acidité', 'Acidity'), c.acidity], [T('Corps', 'Body'), c.body], [T('Sucrosité', 'Sweetness'), c.sweetness]]
    .filter(([,n]) => n).map(([label,n]) => label + ' ' + n + '/5').join(' · ');
  const info = [c.roaster, c.origin, c.region, c.altitude, c.variety, c.process, c.bean_size, c.roast_level ?
    [...form.elements.roast_level.options].find(o => o.value === c.roast_level)?.textContent : null].filter(Boolean).join(' · ');
  const filter = [c.filter_g && c.filter_g+' g', c.filter_ml && c.filter_ml+' ml', c.filter_s && c.filter_s+' s'].filter(Boolean).join(' · ');
  const rest = [c.rest_min,c.rest_max].filter(Boolean).join('–');
  const more = [info, c.aromas, flavours, c.methods, filter && T('Filtre ', 'Filter ') + filter,
    rest && T('Repos ', 'Rest ') + rest + T(' jours',' days'), c.notes].filter(Boolean).map(x => '<p>'+esc(x)+'</p>').join('');
  const link = /^https?:\/\//i.test(c.source || '') ? '<a rel="noopener noreferrer" target="_blank" href="'+esc(c.source)+'">'+T('Fiche produit','Product page')+'</a>' : '';
  return '<div class="recipe"><span><b>'+fr(dose)+' g → '+fr(c.target_y || 2*dose)+' g · '+(c.target_s || '25–30')+' s</b></span>'+cost+
    (more || link ? '<details><summary>'+T('Voir la fiche','Bag details')+'</summary>'+more+link+'</details>' : '')+'</div>';
}

function bars(c) {
  const full = Math.round(10 * Math.min(1, (c.stock || 0) / (c.bag || 250)));
  return '<div class="stock">' + Array.from({length: 10}, (_, i) => `<i class="${i < full ? 'f' : ''}"></i>`).join('') + '</div>';
}

function render() {
  const s = state, names = en() ? {off: 'Off', heating: 'Heating', ready: s.sensors.has_plug === false ? 'In use' : 'Ready', unknown: 'No plug'} : {off: 'Éteinte', heating: 'Chauffe', ready: s.sensors.has_plug === false ? 'En service' : 'Prête', unknown: 'Prise absente'};
  document.documentElement.lang = en() ? 'en' : 'fr';
  for (const el of document.querySelectorAll('[data-en]')) { el.dataset.fr ??= el.textContent; el.textContent = en() ? el.dataset.en : el.dataset.fr; }
  if (s.grinder) {
    const input = form.elements.grind;
    $('grindLabel').textContent = T('Mouture · ', 'Grind · ') + s.grinder.name;
    input.min = s.grinder.min;
    input.max = s.grinder.max;
    input.placeholder = mark(s.grinder.start);
  }
  $('formTitle').textContent = editing ? T('Modifier ', 'Edit ') + editing : T('Nouveau sachet', 'New bag');
  $('machine').textContent = names[s.machine] || '…';
  $('sensors').textContent = (s.sensors.scale ? T('balance ok', 'scale ok') : T('balance éteinte', 'scale off')) + (s.sensors.imu ? '' : T(' · capteur absent', ' · no sensor'));
  $('date').textContent = s.date || '';
  const c = s.coffee;
  const expanded = $('hero').querySelector('details')?.open;
  $('hero').innerHTML = c ? `<div class="hero"><div><div class="lab">${T('Café en cours', 'Current coffee')}</div><div class="name">${esc(c.name)}</div>
    <div>${esc(c.origin || '')}${c.roast_days >= 0 ? T(' · torréfié il y a ' + c.roast_days + ' j', ' · roasted ' + c.roast_days + ' d ago') : ''}</div>
    <div class="lab" style="margin-top:10px">${T('Il reste', 'Left:')} ${Math.round(c.stock)} g · ${T('environ', 'about')} ${Math.floor(c.stock / (c.dose || 18))} ${T('cafés', 'coffees')}</div></div>
    <div style="text-align:right"><div class="lab">${c.estimated ? T('Essai initial', 'First try') : T('Mouture', 'Grind')}</div><div class="num" style="font-size:72px">${mark(c.grind)}</div></div></div>`
    : `<div class="empty">${T('Ajoute ton premier sachet ci-dessous : il apparaîtra sur le Dial et sur l\'écran.', 'Add your first bag below: it will show on the Dial and on the screen.')}</div>`;
  if (c) {
    $('hero').insertAdjacentHTML('beforeend', recipe(c));
    if (expanded) $('hero').querySelector('details')?.setAttribute('open','');
  }
  $('cafes').innerHTML = s.cafes.map((k) => `<div class="row ${c && k.id === c.id ? 'on' : ''}">
    <div><b>${esc(k.name)}</b><div class="lab">${T('mouture', 'grind')} ${mark(k.grind)} · ${Math.round(k.stock)} g</div>${bars(k)}</div>
    <button data-edit="${k.id}">${T('Modifier', 'Edit')}</button>
    ${c && k.id === c.id ? `<span class="lab">${T('en cours', 'current')}</span>` : `<button data-use="${k.id}">${T('Choisir', 'Select')}</button>`}</div>`).join('');
  const old = s.archived || [];
  const wasOpen = $('archived').querySelector('details')?.open;
  $('archived').innerHTML = old.length ? `<details${wasOpen ? ' open' : ''}><summary class="lab" style="padding:14px 0;cursor:pointer">${T('Sachets terminés', 'Finished bags')} (${old.length})</summary>` + old.map((k) => `<div class="row">
    <div><b>${esc(k.name)}</b><div class="lab">${T('mouture', 'grind')} ${mark(k.grind)}</div></div><span></span>
    <button data-restore="${k.id}">${T('Reprendre', 'Restore')}</button></div>`).join('') + '</details>' : '';
}

async function load() {
  const was = state && state.lang;
  if (posting) return;
  const before = change;
  try {
    const next = await (await fetch('/api/state')).json();
    if (before !== change) return;
    state = next;
    render();
  } catch {
    $('machine').textContent = T('Hors ligne','Offline');
    return;
  }
  if (was && was !== state.lang) loadShots();
}

async function loadShots() {
  if (state?.mode === 'running') return;
  let lines;
  try {
    const response = await fetch('/api/shots');
    if (!response.ok) return;
    lines = await response.json();
  } catch { return; }
  const milk = new Set(lines.filter((l) => l.k === 'milk').map((l) => l.ref));
  const shots = lines.filter((l) => !l.k).reverse().slice(0, 30);
  $('shots').innerHTML = shots.length ? shots.map((x) => {
    const d = x.t > 1e9 ? new Date(x.t * 1000).toLocaleString(en() ? 'en-GB' : 'fr-FR', {day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit'}) : '';
    const v = x.partial ? `<span class="tag">${T('à vérifier', 'check yield')}</span>` : x.v > 0 ? `<span class="tag bad">${T('trop lent', 'too slow')}</span>` : x.v < 0 ? `<span class="tag bad">${T('trop rapide', 'too fast')}</span>` : `<span class="tag">${T('dans la cible', 'on target')}</span>`;
    return `<div class="shot"><span class="lab">${d}</span><span><b>${esc(x.n || T('Sans café', 'No coffee'))}</b>${x.inferred && milk.has(x.t) ? ' · Latte' : x.b ? ' · ' + esc(x.b) : (x.milk || milk.has(x.t)) ? ' · latte' : ''}<br>
      ${x.y != null ? fr(x.y) + T(' g en ', ' g in ') : ''}${fr(x.s, 0)} s${x.cost != null ? ' · ' + money(x.cost) : ''}${x.g != null ? T(' · mouture ', ' · grind ') + mark(x.g) : ''}</span>${v}</div>`;
  }).join('') : `<div class="empty">${T('Aucun shot enregistré pour l\'instant.', 'No shot logged yet.')}</div>`;
}

async function post(url, body) {
  if (posting) return false;
  posting = true;
  change++;
  const buttons = [...document.querySelectorAll('button')];
  buttons.forEach(b => b.disabled = true);
  notice('');
  try {
    const submit = () => fetch(url, {method: 'POST', body: JSON.stringify(body)});
    let response = await submit();
    if (response.status === 409 && body.creation_id) {
      if (!confirm(T('Un sachet de ce nom et de ce poids est déjà en stock. Ajouter un autre sachet ?', 'A bag with this name and weight is already in stock. Add another bag?'))) return false;
      body.allow_duplicate = true;
      response = await submit();
    }
    if (!response.ok) throw Error();
    state = await response.json();
    render();
    return true;
  } catch {
    notice(T('Enregistrement impossible. Vérifie la connexion et les champs.', 'Unable to save. Check the connection and fields.'));
    return false;
  } finally {
    buttons.forEach(b => b.disabled = false);
    posting = false;
  }
}

function resetForm() {
  form.reset();
  form.elements.id.value = '';
  editing = creationKey = null;
  original = {};
  form.querySelectorAll('details').forEach(el => el.open = false);
  $('archive').hidden = true;
  $('formTitle').textContent = T('Nouveau sachet', 'New bag');
  notice('');
}

$('cafes').addEventListener('click', (e) => {
  const b = e.target.closest('button');
  if (!b) return;
  if (b.dataset.use) post('/api/cafes', {id: +b.dataset.use, active: true});
  if (b.dataset.edit) {
    const k = state.cafes.find(x => x.id === +b.dataset.edit);
    resetForm();
    for (const field of fields) {
      field.value = k[field.name] ?? '';
      original[field.name] = field.value;
    }
    editing = k.name;
    $('archive').hidden = false;
    $('formTitle').textContent = T('Modifier ', 'Edit ') + k.name;
    form.scrollIntoView({behavior: 'smooth'});
  }
});
$('cancel').addEventListener('click', resetForm);
$('archive').addEventListener('click', async () => {
  if (await post('/api/cafes', {id: +form.elements.id.value, archived: true})) resetForm();
});
$('archived').addEventListener('click', (e) => {
  const b = e.target.closest('button');
  if (b && b.dataset.restore) post('/api/cafes', {id: +b.dataset.restore, archived: false});
});
form.elements.bag.addEventListener('input', () => {
  if (!editing && !form.elements.stock.dataset.changed) form.elements.stock.value = form.elements.bag.value;
});
form.elements.stock.addEventListener('input', () => form.elements.stock.dataset.changed = '1');
form.addEventListener('reset', () => delete form.elements.stock.dataset.changed);
form.addEventListener('invalid', e => e.target.closest('details')?.setAttribute('open',''), true);
form.addEventListener('submit', async e => {
  e.preventDefault();
  const id = +form.elements.id.value;
  const body = {};
  if (id) body.id = id;
  else {
    // Reuse the key after a lost reply, including on a local network without HTTPS.
    creationKey ??= [...crypto.getRandomValues(new Uint8Array(16))].map(x => x.toString(16).padStart(2,'0')).join('');
    body.creation_id = creationKey;
  }
  for (const field of fields) {
    const k = field.name;
    if (k === 'id' || (id ? original[k] === field.value : !field.value)) continue;
    body[k] = field.type === 'number' ? +field.value : field.value.trim();
  }
  if (!form.elements.name.value.trim()) { form.elements.name.focus(); return; }
  if (await post('/api/cafes', body)) resetForm();
});
load(); loadShots();
setInterval(load, 4000); setInterval(loadShots, 30000);
</script>
</body>
</html>)HTML";
