// Commun à /partenaire/ et /admin/. Adresse et clé PUBLIQUE (publishable) du projet Supabase Team LC Sport.
const SUPABASE_URL = '';
const SUPABASE_KEY = '';

const $ = id => document.getElementById(id);
const esc = v => String(v == null ? '' : v).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const eur = n => n == null ? '' : Number(n).toLocaleString('fr-FR', { style: 'currency', currency: 'EUR' });
const jour = s => new Date(s).toLocaleDateString('fr-FR', { day: 'numeric', month: 'long', year: 'numeric' });
const pl = (n, s) => n + ' ' + s + (n > 1 ? 's' : '');
const STATUTS = { recue: 'Reçue', validee: 'Validée', commandee: 'Commandée', preparee: 'Préparée', livree: 'Livrée', annulee: 'Annulée' };
const badge = s => `<span class="st st-${esc(s)}">${esc(STATUTS[s] || s)}</span>`;
const perso = l => [l.perso_nom && `Nom : <b>${esc(l.perso_nom)}</b>`, l.perso_num && `N° / initiales : <b>${esc(l.perso_num)}</b>`].filter(Boolean).join(' · ');

async function rpc(fn, args) {
  let res;
  try {
    res = await fetch(SUPABASE_URL + '/rest/v1/rpc/' + fn, { method: 'POST',
      headers: { apikey: SUPABASE_KEY, Authorization: 'Bearer ' + SUPABASE_KEY, 'Content-Type': 'application/json' }, body: JSON.stringify(args || {}) });
  } catch (e) { throw new Error('Connexion au serveur impossible : vérifiez votre accès internet puis réessayez.'); }
  const txt = await res.text();
  if (!res.ok) { let m = txt; try { m = JSON.parse(txt).message || txt; } catch (e) {} throw new Error(m); }
  return txt ? JSON.parse(txt) : null;
}
// Jeton gardé le temps de l'onglet, ou sur l'appareil avec « Rester connecté »
const jeton = cle => ({
  get() { try { return sessionStorage.getItem(cle) || localStorage.getItem(cle) || ''; } catch (e) { return ''; } },
  set(j, garder) { try { sessionStorage.setItem(cle, j); garder ? localStorage.setItem(cle, j) : localStorage.removeItem(cle); } catch (e) {} },
  off() { try { sessionStorage.removeItem(cle); localStorage.removeItem(cle); } catch (e) {} }
});
let toastT;
function toast(m, err) {
  let t = $('toast'); if (!t) { t = document.createElement('div'); t.id = 'toast'; t.setAttribute('role', 'status'); }
  (document.querySelector('dialog[open]') || document.body).appendChild(t);   // visible aussi au-dessus d'une fenêtre
  t.textContent = m; t.className = err ? 'err' : ''; t.hidden = false;
  clearTimeout(toastT); toastT = setTimeout(() => { t.hidden = true; }, err ? 6000 : 2500);
}
