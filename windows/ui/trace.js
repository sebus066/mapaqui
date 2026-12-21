// Tracés : dessin sur la carte, panneau, profil, et parcours présents sur l'appareil. Même déroulement que `ModeleTrace.swift`.
'use strict';

// Nom, km/h sur le plat, montée en m/h, longueur proposée et la plus grande pour une boucle (km).
const ACTIVITES = { pied: ['À pied', 4.5, 500, 10, 40], route: ['Vélo de route', 22, 800, 50, 120], vtt: ['VTT', 13, 550, 25, 80] };
const t = { etat: { nom: 'Mon tracé', etapes: [], troncons: [] }, activite: 'pied', suivre: true, calcul: 0, remarque: null, envoye: false, points: [], cumul: [], avant: [], apres: [], sauve: false, boucle: null };
/** Réglages de l'utilisateur, gardés d'une ouverture à l'autre. */
const reglages = (() => { try { return JSON.parse(localStorage.getItem('trace')) ?? {}; } catch { return {}; } })();
reglages.allures ??= {}; reglages.longueurs ??= {};
const garderReglages = () => localStorage.setItem('trace', JSON.stringify(reglages));
const allure = () => reglages.allures[t.activite] ?? { plat: ACTIVITES[t.activite][1], montee: ACTIVITES[t.activite][2] };
const longueurBoucle = () => reglages.longueurs[t.activite] ?? ACTIVITES[t.activite][3];
const COULEURS_PENTES = ['#2E9E4F', '#E8B90C', '#F07F1A', '#D62B1F', '#7A1030'];
/** 0 : moins de 5 %, 1 : 5 à 10 %, 2 : 10 à 15 %, 3 : 15 à 20 %, 4 : 20 % et plus. Montée ou descente. */
const classePente = p => { const x = Math.abs(p); return x < 5 ? 0 : x < 10 ? 1 : x < 15 ? 2 : x < 20 ? 3 : 4; };
/** Pente en %, lissée sur une centaine de mètres, pour chaque point. */
function pentes() {
  if (!altitudesT()) return null;
  const c = t.cumul, e = t.points.map(x => x.ele), n = e.length;
  let a = 0, b = 0;
  return c.map((_, i) => {
    while (c[i] - c[a] > 50) a++;
    b = Math.max(b, i);
    while (b < n - 1 && c[b] - c[i] < 50) b++;
    const d = c[b] - c[a];
    return d > 1 ? (e[b] - e[a]) / d * 100 : 0;
  });
}
/** Parcours de l'appareil : { n: 'lecture', p }, { n: 'prete', l } ou { n: 'souci', t }. */
let surMontre = { n: 'lecture', p: 0 }, lectureTraces = false;
const choixTraces = new Set();

const kmT = d => (d / 1000).toLocaleString('fr-FR', { minimumFractionDigits: d < 1e5 ? 1 : 0, maximumFractionDigits: d < 1e5 ? 1 : 0 }) + ' km';
const dureeT = s => { const n = Math.round(s / 60); return n < 60 ? `${n} min` : `${Math.floor(n / 60)} h ${String(n % 60).padStart(2, '0')}`; };
function metres(a, b) {
  let dl = b.lon - a.lon;
  if (dl > 180) dl -= 360; else if (dl < -180) dl += 360;
  return Math.hypot(dl * 111320 * Math.cos((a.lat + b.lat) / 2 * Math.PI / 180), (b.lat - a.lat) * 111195);
}
const memePoint = (a, b) => a && b && a.lat === b.lat && a.lon === b.lon;
const altitudesT = () => t.points.length > 1 && t.points.every(p => p.ele != null);
/** On ne compte un changement de sens qu'au-delà de 5 m, sinon le bruit s'additionne. */
function denivele() {
  if (!altitudesT()) return null;
  let haut = 0, bas = 0, r = t.points[0].ele;
  for (const { ele: x } of t.points) { if (x - r >= 5) { haut += x - r; r = x; } else if (r - x >= 5) { bas += r - x; r = x; } }
  return [haut, bas];
}
function dureeEstimee() {
  const { plat: v, montee: vm } = allure();
  let s = t.cumul.at(-1) / (v / 3.6);
  if (altitudesT()) for (let i = 1; i < t.points.length; i++) s += Math.max(0, t.points[i].ele - t.points[i - 1].ele) / (vm / 3600);
  return s;
}
const videT = () => !t.etat.etapes.length, pretT = () => t.points.length > 1 && !t.calcul;
const enBoucle = () => t.etat.etapes.length > 2 && metres(t.etat.etapes[0], t.etat.etapes.at(-1)) < 30;
const peutEnvoyerTrace = () => !occupe() && etatMontre()?.marque === 'garmin';
const empriseT = () => t.points.length < 2 ? null : t.points.reduce((z, p) => ({ ouest: Math.min(z.ouest, p.lon - .002), est: Math.max(z.est, p.lon + .002), sud: Math.min(z.sud, p.lat - .002), nord: Math.max(z.nord, p.lat + .002) }), { ouest: 180, est: -180, sud: 90, nord: -90 });

// MARK: Modifications

function changerT(e) { t.avant.push(t.etat); if (t.avant.length > 100) t.avant.shift(); t.apres = []; poserT(e); }
function poserT(e) { t.etat = { ...e, nom: e.nom || t.etat.nom }; t.sauve = false; assembler(); garderT(); afficherTrace(); }
function assembler() {
  t.points = [];
  for (const x of t.etat.troncons) t.points = t.points.concat(memePoint(t.points.at(-1), x[0]) ? x.slice(1) : x);
  let d = 0;
  t.cumul = t.points.map((p, i) => i ? d += metres(t.points[i - 1], p) : 0);
  t.envoye = false;
}
const garderT = () => invoke('garder_trace', { etat: t.etat });
function annulerT() { if (t.avant.length && !t.calcul) { t.apres.push(t.etat); t.remarque = null; poserT(t.avant.pop()); } }
function retablirT() { if (t.apres.length && !t.calcul) { t.avant.push(t.etat); t.remarque = null; poserT(t.apres.pop()); } }

/** Un calcul à la fois. « Arrêter » rend la main tout de suite ; le résultat tardif est ignoré. */
let numeroT = 0;
async function calculer(f) {
  if (t.calcul) return;
  const n = t.calcul = ++numeroT;
  t.remarque = null;
  afficherTrace();
  try {
    const e = await f(async (a, b, libre, eviter = []) => {
      const r = await invoke('troncon', { demande: { a, b, activite: t.activite, suivre: t.suivre, eviter, libre } });
      if (r.remarque && t.calcul === n) t.remarque = r.remarque;
      return r.points;
    });
    if (t.calcul !== n) return;
    t.calcul = 0;
    changerT(e);
  } catch (e) {
    if (t.calcul !== n) return;
    t.calcul = 0;
    if (!e?.annule) t.remarque = e?.message ?? String(e);
    afficherTrace();
  }
}
function arreterT() { t.calcul = 0; invoke('arreter_trace'); afficherTrace(); }

/** Le premier point se pose sur le chemin en même temps que le premier tronçon. */
function accrocherDepart(e, i) { if (i === 0 && e.troncons.length) e.etapes[0] = e.troncons[0][0]; }
const copieT = () => ({ nom: t.etat.nom, etapes: [...t.etat.etapes], troncons: [...t.etat.troncons], garde: t.etat.garde });

function ajouterEtape(p, eviter = []) {
  if (t.calcul) return;
  const d = t.etat.etapes.at(-1);
  if (!d) { t.remarque = null; return changerT({ nom: t.etat.nom, etapes: [p], troncons: [] }); }
  if (metres(d, p) <= 5) return;
  calculer(async relier => {
    const e = copieT(), x = await relier(d, p, e.etapes.length === 1, eviter);
    e.etapes.push(x.at(-1)); e.troncons.push(x); accrocherDepart(e, 0);
    return e;
  });
}
function deplacerEtape(i, p) {
  calculer(async relier => {
    const e = copieT();
    e.etapes[i] = p;
    if (i > 0) { e.troncons[i - 1] = await relier(e.etapes[i - 1], p, i === 1); e.etapes[i] = e.troncons[i - 1].at(-1); if (i === 1) accrocherDepart(e, 0); }
    if (i < e.troncons.length) { e.troncons[i] = await relier(e.etapes[i], e.etapes[i + 1], i === 0); accrocherDepart(e, i); e.etapes[i + 1] = e.troncons[i].at(-1); }
    // L'étape suivante a pu glisser sur le chemin : la suite repart du même endroit.
    if (i + 1 < e.troncons.length && !memePoint(e.troncons[i + 1][0], e.etapes[i + 1])) e.troncons[i + 1] = [e.etapes[i + 1], ...e.troncons[i + 1]];
    return e;
  });
}
function supprimerEtape(i) {
  calculer(async relier => {
    const e = copieT();
    e.etapes.splice(i, 1);
    if (i === 0) e.troncons.shift();
    else if (i > e.troncons.length - 1) e.troncons.pop();
    else { e.troncons[i - 1] = await relier(e.etapes[i - 1], e.etapes[i], i === 1); e.troncons.splice(i, 1); accrocherDepart(e, i - 1); }
    return e;
  });
}
const retourner = l => l.map(x => [...x].reverse()).reverse();
function allerRetour() { const e = copieT(); e.troncons.push(...retourner(e.troncons)); e.etapes.push(...e.etapes.slice(0, -1).reverse()); changerT(e); }
function inverser() { const e = copieT(); e.etapes.reverse(); e.troncons = retourner(e.troncons); changerT(e); }

// MARK: Boucle automatique

const CAPS = [0, 120, 240, 60, 180, 300];
const direction = cap => ['le nord', 'le nord-est', "l'est", 'le sud-est', 'le sud', 'le sud-ouest', "l'ouest", 'le nord-ouest'][Math.round(cap / 45) % 8];
/** La boucle affichée est celle qui vient d'être proposée. */
const boucleAffichee = () => t.boucle && t.boucle.etat === t.etat ? t.boucle.cap : null;
function proposerBoucle(autre) {
  if (t.calcul) return;
  const depart = t.etat.etapes[0];
  if (!depart) { t.remarque = "Clique d'abord sur la carte pour poser le départ."; return afficherTrace(); }
  const cap = autre ? CAPS[(CAPS.indexOf(boucleAffichee()) + 1) % CAPS.length] : CAPS[0], km = longueurBoucle(), activite = t.activite, nom = t.etat.nom;
  calculer(async () => {
    const r = await invoke('boucle', { demande: { depart, km, cap, activite } });
    if (!r.etapes) throw { message: `Pas de boucle trouvée vers ${direction(cap)}. Essaie une autre direction ou une autre longueur.` };
    if (r.remarque) t.remarque = r.remarque;
    const e = { nom, etapes: r.etapes, troncons: r.troncons };
    setTimeout(() => { if (t.etat.etapes === e.etapes) { t.boucle = { etat: t.etat, cap }; Carte.montrer(empriseT()); afficherTrace(); } });
    return e;
  });
}

// MARK: Mes tracés

let mesTraces = [];
async function enregistrerT() {
  if (!pretT()) return;
  const g = await invoke('garder_gardee', { trace: { id: t.etat.garde ?? crypto.randomUUID(), nom: t.etat.nom.trim() || 'Mon tracé', activite: t.activite, etapes: t.etat.etapes, troncons: t.etat.troncons } }).catch(erreur);
  if (!g) return;
  t.etat = { ...t.etat, garde: g.id }; t.sauve = true; garderT(); afficherTrace();
}
async function ouvrirMesTraces() { mesTraces = await invoke('mes_traces').catch(() => []); $('#mes-traces').showModal(); afficherMesTraces(); }
function ouvrirGardee(g) {
  if (t.calcul) return;
  $('#mes-traces').close(); t.remarque = null; t.activite = g.activite;
  changerT({ nom: g.nom, etapes: g.etapes, troncons: g.troncons, garde: g.id });
  t.sauve = true; afficherTrace(); Carte.montrer(empriseT());
}
async function oublierGardee(g) {
  if (await demander(`Supprimer « ${g.nom} » ?`, 'Il sera effacé du PC. Les copies déjà envoyées sur un appareil ne changent pas.', [{ t: 'Annuler' }, { t: 'Supprimer le tracé', genre: 'danger' }]) !== 1) return $('#mes-traces').open || ouvrirMesTraces();
  await invoke('oublier_gardee', { id: g.id }).catch(erreur);
  if (t.etat.garde === g.id) { t.etat = { ...t.etat, garde: undefined }; t.sauve = false; garderT(); afficherTrace(); }
  mesTraces = await invoke('mes_traces').catch(() => []);
  if (!$('#mes-traces').open) $('#mes-traces').showModal();
  afficherMesTraces();
}
function afficherMesTraces() {
  const jour = s => new Date(s * 1000).toLocaleDateString('fr-FR', { day: 'numeric', month: 'short', year: 'numeric' });
  $('#mes-traces').replaceChildren(
    h('header', {}, h('h3', {}, 'Mes tracés')),
    h('div.corps', {}, mesTraces.length ? mesTraces.map(g => h('div.fiche' + (g.id === t.etat.garde ? '.choisi' : ''), { ondblclick: () => ouvrirGardee(g) }, icone('trace'),
      h('div', {}, h('b', {}, g.nom), h('small.nombre', {}, [kmT(g.distance), g.montee != null && `${Math.round(g.montee)} m de montée`, ACTIVITES[g.activite][0], jour(g.date)].filter(Boolean).join('  ·  '))),
      h('button.bouton.mini', { disabled: !!t.calcul, onclick: () => ouvrirGardee(g) }, 'Ouvrir'),
      h('button', { title: 'Supprimer ce tracé du PC', 'aria-label': `Supprimer ${g.nom}`, onclick: () => oublierGardee(g) }, icone('poubelle'))))
      : h('div.vide', {}, icone('trace'), h('b', {}, 'Aucun tracé rangé'), 'Dessine ou importe un tracé, puis clique sur « Enregistrer » pour le retrouver ici.')),
    h('footer', {}, h('div.rang', {}, h('span'), h('button.bouton', { onclick: () => $('#mes-traces').close() }, 'Fermer'))));
}

// MARK: Rythme

function ouvrirRythme() {
  const a = allure(), d = $('#rythme'), pied = t.activite === 'pied';
  const champ = (id, v, min, max, pas, unite, titre) => h('label.rang', {}, h('span', {}, titre), h('span', {}, h('input', { id, type: 'number', value: v, min, max, step: pas }), ' ', unite));
  d.replaceChildren(h('h3', {}, `Mon rythme, ${ACTIVITES[t.activite][0].toLowerCase()}`),
    champ('r-plat', a.plat, 1, 60, pied ? .5 : 1, 'km/h', 'Sur le plat'), champ('r-montee', a.montee, 100, 2000, 50, 'm/h', 'En montée'),
    h('p.aide', {}, "La durée ajoute le temps de montée au temps sur le plat. L'appareil s'en sert aussi pour son partenaire virtuel."),
    h('div.boutons', {}, h('button.bouton', { onclick: () => { delete reglages.allures[t.activite]; garderReglages(); d.close(); bilanDessine = null; afficherTrace(); } }, 'Rythme moyen'),
      h('button.bouton', { onclick: () => d.close() }, 'Annuler'),
      h('button.bouton.principal', { onclick: () => {
        const plat = +$('#r-plat').value, montee = +$('#r-montee').value;
        if (plat >= 1 && plat <= 60 && montee >= 100 && montee <= 2000) { reglages.allures[t.activite] = { plat, montee }; garderReglages(); }
        d.close(); bilanDessine = null; afficherTrace();
      } }, 'Valider')));
  d.showModal();
}

// MARK: Fichiers et envoi

async function ouvrirTrace(r) {
  if (t.calcul) return;
  t.remarque = r.autres > 0 ? `Ce fichier contient ${r.autres + 1} tracés : le plus long est ouvert.` : null;
  changerT({ nom: r.nom, etapes: [r.points[0], r.points.at(-1)], troncons: [r.points] });
  Carte.montrer(empriseT());
  if (r.points[0].ele != null) return;
  const n = t.calcul = ++numeroT;
  afficherTrace();
  const p = await invoke('altitudes', { points: r.points }).catch(() => null);
  if (t.calcul !== n) return;
  t.calcul = 0;
  if (p) { t.etat = { ...t.etat, troncons: [p] }; assembler(); garderT(); } else t.remarque = "Le relief ne répond pas : pas d'altitude sur ce tracé.";
  afficherTrace();
}
async function importerT() { const r = await invoke('importer_trace').catch(erreur); if (r) ouvrirTrace(r); }
const traceT = () => ({ nom: t.etat.nom.trim() || 'Mon tracé', points: t.points });
const exporterT = genre => invoke('exporter_trace', { trace: traceT(), activite: t.activite, allure: allure(), genre }).catch(erreur);
async function envoyerT() {
  if (!pretT() || !peutEnvoyerTrace() || t.envoye) return;
  const etat = t.etat;
  if (await echange({ n: 'transfert', t: 'Envoi du tracé' }, 'envoyer_trace', { trace: traceT(), activite: t.activite, allure: allure() }) && t.etat === etat) { t.envoye = true; afficherTrace(); afficherAction(); }
}

// MARK: Affichage

/** Petit menu sous un bouton, ou à l'endroit du clic. */
function menu(x, y, lignes) {
  fermerMenu();
  const d = h('div.menu', { id: 'menu', role: 'menu' }, lignes.map(([n, f]) => h('button', { role: 'menuitem', onclick: () => { fermerMenu(); f(); } }, n)));
  (document.querySelector('dialog[open]') ?? document.body).append(d);
  d.style.left = Math.max(8, Math.min(x, innerWidth - d.offsetWidth - 8)) + 'px';
  d.style.top = (y + d.offsetHeight + 8 > innerHeight ? Math.max(8, y - d.offsetHeight - 40) : y) + 'px';
  d.firstChild.focus();
}
function fermerMenu() { const d = $('#menu'); d?.remove(); return !!d; }
const menuSous = (b, l) => { const r = b.getBoundingClientRect(); menu(r.left, r.bottom + 4, l); };
addEventListener('pointerdown', e => { if (!e.target.closest?.('#menu')) fermerMenu(); }, true);
addEventListener('keydown', e => {
  const d = $('#menu');
  if (!d) return;
  if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); fermerMenu(); }
  if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); const l = [...d.children], i = l.indexOf(document.activeElement); l.at((i + (e.key === 'ArrowDown' ? 1 : -1)) % l.length)?.focus(); }
}, true);

const aideT = () => {
  const n = t.etat.etapes.length;
  if (!n) return 'Clique sur la carte pour poser le départ.';
  if (n > 1) return 'Clique pour continuer. Glisse un point pour le déplacer, clic droit pour le supprimer.';
  return t.suivre && t.activite === 'route' ? 'Clique plus loin : le tracé reste sur le goudron et les pistes cyclables.'
    : t.suivre && t.activite === 'vtt' ? 'Clique plus loin : le tracé préfère les pistes et les sentiers.' : 'Clique plus loin pour poser le point suivant.';
};
function afficherTrace() {
  const pe = reglages.pentes ? pentes() : null;
  if (m.onglet === 'trace') Carte.tracer({ points: t.points, etapes: t.etat.etapes, actif: !t.calcul, couleurs: pe && t.points.slice(1).map((_, i) => COULEURS_PENTES[classePente((pe[i] + pe[i + 1]) / 2)]) });
  if ($('#nom-trace').value !== t.etat.nom) $('#nom-trace').value = t.etat.nom;
  presser($('#activite'), t.activite); presser($('#suivre'), t.suivre ? 'chemins' : 'droite');
  $('#aide-trace').replaceChildren(...(t.calcul ? [h('span.rond'), h('span', {}, 'Calcul du chemin…'), h('button.bouton.mini', { onclick: arreterT }, 'Arrêter')] : [h('span', {}, aideT())]));
  $('#remarque').hidden = !t.remarque;
  $('#remarque span').textContent = t.remarque ?? '';
  const pret = pretT(), actifs = { annuler: t.avant.length && !t.calcul, retablir: t.apres.length && !t.calcul, effacer: !videT() && !t.calcul, boucler: pret && !enBoucle(), retour: pret && !enBoucle(), inverser: pret, importer: !t.calcul, exporter: pret, enregistrer: pret && !t.sauve, ouvrir: !t.calcul, proposer: !t.calcul && !videT() };
  $('#t-enregistrer').textContent = t.sauve ? 'Enregistré' : 'Enregistrer';
  const b = boucleAffichee(), lg = $('#longueur');
  if (document.activeElement !== lg) lg.value = longueurBoucle();
  lg.max = ACTIVITES[t.activite][4]; lg.step = t.activite === 'pied' ? 1 : 5;
  $('#t-proposer').textContent = b === null ? 'Proposer' : 'Une autre';
  $('#t-proposer').title = b === null ? 'Calculer une boucle depuis le départ' : 'Essayer une autre direction';
  $('#aide-boucle').textContent = videT() ? 'Clique sur la carte pour poser le départ, puis demande une boucle.'
    : b !== null ? `Boucle vers ${direction(b)}, ${kmT(t.cumul.at(-1))}. Tu peux encore la modifier sur la carte.` : 'Part du premier point du tracé et remplace le reste. « Annuler » le rend.';
  for (const k in actifs) $(`#t-${k}`).disabled = !actifs[k];
  $('#bilan').hidden = t.points.length < 2;
  if (t.points.length > 1) afficherBilan();
  if (m.onglet === 'trace') afficherAction();
}

let bilanDessine = null;
function afficherBilan() {
  const cle = [t.points, t.activite, reglages.pentes];
  if (bilanDessine && cle.every((x, i) => x === bilanDessine[i])) return;
  bilanDessine = cle;
  const d = denivele(), v = (n, x) => h('div', {}, h('b.nombre', {}, x), h('small', {}, n));
  $('#chiffres').replaceChildren(v('Distance', kmT(t.cumul.at(-1))), v('Montée', d ? `${Math.round(d[0])} m` : '–'), v('Descente', d ? `${Math.round(d[1])} m` : '–'), v('Durée estimée', dureeT(dureeEstimee())));
  const a = reglages.allures[t.activite], perso = a && `Ton rythme : ${a.plat.toLocaleString('fr-FR')} km/h sur le plat, ${a.montee} m de montée par heure`;
  $('#ligne-rythme').replaceChildren(h('small', {}, perso || `Rythme moyen ${t.activite === 'pied' ? "d'un randonneur" : "d'un cycliste"}`), h('button.lien', { onclick: ouvrirRythme }, 'Mon rythme…'));
  $('#profil').replaceChildren(...(d ? profil() : []));
  $('#ligne-pentes').hidden = !d;
  $('#pentes').checked = !!reglages.pentes;
  $('#legende-pentes').hidden = !reglages.pentes;
}

/** Profil d'altitude. Le point survolé est montré sur la carte. */
function profil() {
  const p = t.points, c = t.cumul, L = 320, H = 130, g = 40, b = 20, e = p.map(x => x.ele), mini = e.reduce((a, x) => Math.min(a, x)), maxi = e.reduce((a, x) => Math.max(a, x));
  const haut = Math.max(maxi, mini + 40), mg = (haut - mini) * .1, bas = mini - mg, X = d => g + d / c.at(-1) * (L - g - 6), Y = a => 4 + (haut + mg - a) / (haut - mini + 2 * mg) * (H - b - 4);
  const pasDe = (v, n) => { const k = 10 ** Math.floor(Math.log10(v / n)); return [1, 2, 5, 10].map(x => x * k).find(x => v / x <= n); };
  const NS = 'http://www.w3.org/2000/svg', s = document.createElementNS(NS, 'svg');
  const el = (n, a, tx) => { const x = document.createElementNS(NS, n); for (const k in a) x.setAttribute(k, a[k]); if (tx) x.textContent = tx; s.append(x); return x; };
  s.setAttribute('viewBox', `0 0 ${L} ${H}`); s.setAttribute('role', 'img'); s.setAttribute('aria-label', `Profil d'altitude, de ${Math.round(mini)} à ${Math.round(maxi)} mètres`);
  const pa = pasDe(haut - bas, 4), pk = pasDe(c.at(-1) / 1000, 4);
  for (let a = Math.ceil(bas / pa) * pa; a <= haut + mg; a += pa) { el('path', { d: `M${g} ${Y(a)}H${L - 6}`, class: 'grille' }); el('text', { x: g - 5, y: Y(a) + 3.5, 'text-anchor': 'end' }, `${Math.round(a)} m`); }
  for (let k = 0; k <= c.at(-1) / 1000 + 1e-9; k += pk) { const x = X(k * 1000); el('text', { x: Math.min(x, L - 16), y: H - 5, 'text-anchor': k ? 'middle' : 'start' }, `${k.toLocaleString('fr-FR', { maximumFractionDigits: 2 })} km`); }
  const pas = Math.max(1, Math.floor(p.length / 300)), l = [];
  for (let i = 0; i < p.length; i += pas) l.push(i);
  if (l.at(-1) !== p.length - 1) l.push(p.length - 1);
  const ligne = l.map(i => `${X(c[i]).toFixed(1)} ${Y(e[i]).toFixed(1)}`).join('L');
  el('path', { d: `M${X(0)} ${Y(bas)}L${ligne}L${X(c.at(-1))} ${Y(bas)}z`, class: 'aire' });
  const pe = reglages.pentes ? pentes() : null;
  if (!pe) el('path', { d: `M${ligne}`, class: 'trait' });
  else for (let k = 1; k < l.length; k++) { const [i, j] = [l[k - 1], l[k]]; el('path', { d: `M${X(c[i]).toFixed(1)} ${Y(e[i]).toFixed(1)}L${X(c[j]).toFixed(1)} ${Y(e[j]).toFixed(1)}`, class: 'trait', style: `stroke:${COULEURS_PENTES[classePente(pe[(i + j) >> 1])]}` }); }
  const regle = el('path', { class: 'regle' }), rond = el('circle', { r: 4.5, class: 'point', visibility: 'hidden' }), repos = `Altitude de ${Math.round(mini)} à ${Math.round(maxi)} m`, legende = h('small.nombre', {}, repos);
  s.onpointermove = ev => {
    const r = s.getBoundingClientRect(), d = Math.max(0, ((ev.clientX - r.left) / r.width * L - g) / (L - g - 6)) * c.at(-1);
    let i = c.findIndex(x => x >= d);
    if (i < 0) i = c.length - 1;
    regle.setAttribute('d', `M${X(c[i])} 4V${H - b}`); rond.setAttribute('cx', X(c[i])); rond.setAttribute('cy', Y(e[i])); rond.setAttribute('visibility', 'visible');
    legende.textContent = `À ${kmT(c[i])} : ${Math.round(e[i])} m d'altitude`;
    Carte.survoler(p[i]);
  };
  s.onpointerleave = () => { regle.removeAttribute('d'); rond.setAttribute('visibility', 'hidden'); legende.textContent = repos; Carte.survoler(null); };
  return [s, legende];
}

function actionTrace() {
  const f = m.phase, l = [];
  if (f.n === 'transfert') return [avance(f.t, f.d ?? 'Ne débranche pas le câble', f.p)];
  if (t.envoye) l.push(note('ok', 'vert', "Tracé envoyé", "Débranche l'appareil : il le range dans ses parcours."));
  else if (etatMontre()?.marque === 'polar') l.push(h('p.aide', {}, 'Pour une Polar, exporte en GPX puis importe le fichier sur le site Polar Flow.'));
  else if (occupe()) l.push(h('p.aide', {}, "Une carte est en cours. L'envoi sera possible ensuite."));
  l.push(bouton(`Envoyer ${nomme(1)}`, 'bas', pretT() && peutEnvoyerTrace() && !t.envoye, envoyerT));
  return l;
}

// MARK: Parcours de l'appareil

async function lireTraces() {
  if (etatMontre()?.marque !== 'garmin' || lectureTraces || ['envoi', 'transfert'].includes(m.phase.n)) return;
  lectureTraces = true;
  if (surMontre.n !== 'prete') surMontre = { n: 'lecture', p: 0 };
  afficherGestion();
  try { surMontre = { n: 'prete', l: await invoke('traces') }; } catch (e) { surMontre = { n: 'souci', t: e?.message ?? String(e) }; }
  lectureTraces = false;
  afficherGestion();
}
const selectionTraces = () => surMontre.n === 'prete' ? surMontre.l.filter(x => x.supprimable && choixTraces.has(x.id)) : [];

function corpsTraces() {
  const s = surMontre;
  if (s.n === 'lecture') return h('div.vide', {}, h('div.jauge', { style: 'width:220px' }, h('i', { style: `width:${s.p * 100}%` })), `Lecture des tracés ${nomme(2)}`);
  if (s.n === 'souci') return h('div.vide', {}, icone('alerte'), h('b', {}, 'Tracés illisibles'), s.t, h('button.bouton', { onclick: () => { surMontre = { n: 'lecture', p: 0 }; lireTraces(); } }, 'Réessayer'));
  if (!s.l.length) return h('div.vide', {}, icone('trace'), h('b', {}, 'Aucun tracé'), "Dessine un tracé dans l'onglet Tracé, ou ajoute un fichier GPX ou FIT.");
  const groupe = (n, l) => l.length > 0 && [h('h4', {}, n), l.map(ficheTrace)];
  return [groupe('En attente, rangés quand tu débrancheras', s.l.filter(x => x.enAttente)), groupe(`Parcours ${nomme(2)}`, s.l.filter(x => !x.enAttente))];
}
function ficheTrace(x) {
  const choisi = choixTraces.has(x.id), oc = occupe();
  const basculer = () => { if (occupe() || !x.supprimable) return; choixTraces.delete(x.id) || choixTraces.add(x.id); afficherGestion(); document.querySelector(`[data-t="${CSS.escape(x.id)}"]`)?.focus(); };
  const boite = h('input', { type: 'checkbox', 'data-t': x.id, 'aria-label': `Sélectionner ${x.nom}`, disabled: oc || !x.supprimable, onclick: e => e.stopPropagation(), onchange: basculer });
  boite.checked = choisi;
  const garder = genre => invoke('sauvegarder_trace', { id: x.id, genre }).catch(erreur);
  return h('div.fiche' + (choisi ? '.choisi' : ''), { onclick: basculer }, boite,
    h('div', {}, h('b', {}, x.nom), h('small.nombre', {}, x.lisible ? kmT(x.distance) + (x.montee != null ? `  ·  ${Math.round(x.montee)} m de montée` : '') : `Lecture impossible  ·  ${x.fichier}`)),
    x.lisible && h('button.bouton.mini', { title: 'Voir ou modifier ce tracé sur la carte', disabled: oc || !!t.calcul, onclick: async e => {
      e.stopPropagation();
      const r = await invoke('ouvrir_trace', { id: x.id }).catch(erreur);
      if (r) { $('#gestion').close(); changerOnglet('trace', false); ouvrirTrace({ ...r, nom: x.nom }); }
    } }, 'Ouvrir'),
    x.supprimable && h('button', { title: 'Enregistrer une copie sur le PC', 'aria-label': `Enregistrer ${x.nom} sur le PC`, 'aria-haspopup': 'menu', disabled: oc, onclick: e => {
      e.stopPropagation();
      menuSous(e.currentTarget, [...(x.lisible ? [['En GPX, pour une autre application…', () => garder('gpx')]] : []), ['En FIT, le format Garmin…', () => garder('fit')]]);
    } }, icone('bas')));
}
async function ajouterTraces() {
  const chemins = await invoke('choisir_traces').catch(erreur);
  if (chemins?.length) echange({ n: 'transfert', t: chemins.length > 1 ? `Envoi de ${chemins.length} tracés` : `Envoi de ${chemins[0].split(/[\\/]/).pop()}` }, 'ajouter_traces', { chemins, activite: t.activite });
}
async function supprimerTraces() {
  const s = selectionTraces(), un = s.length === 1;
  if (!s.length || occupe()) return;
  const r = await demander(un ? `Supprimer « ${s[0].nom} » ${nomme(2)} ?` : `Supprimer ${s.length} tracés ${nomme(2)} ?`,
    (un ? '' : s.map(x => x.nom).join(', ') + '. ') + "Cette suppression est définitive : enregistre d'abord une copie sur le PC si tu veux garder le tracé. S'il est aussi dans Garmin Connect, il peut revenir à la prochaine synchronisation.",
    [{ t: 'Annuler' }, { t: un ? 'Supprimer le tracé' : `Supprimer les ${s.length} tracés`, genre: 'danger' }]);
  if (r !== 1) return;
  choixTraces.clear();
  echange({ n: 'transfert', t: un ? `Suppression de « ${s[0].nom} »` : `Suppression de ${s.length} tracés` }, 'supprimer_traces', { ids: s.map(x => x.id) });
}

// MARK: Démarrage

function demarrerTrace(e) {
  if (e && Array.isArray(e.etapes) && Array.isArray(e.troncons) && e.troncons.length === Math.max(0, e.etapes.length - 1) && e.troncons.every(x => x?.length > 1)) { t.etat = e; assembler(); }
  $('#activite').append(...Object.entries(ACTIVITES).map(([k, v]) => h('button', { 'data-v': k }, v[0])));
  $('#activite').onclick = x => { if (x.target.dataset.v) { t.activite = x.target.dataset.v; t.envoye = false; afficherTrace(); } };
  $('#suivre').onclick = x => { if (x.target.dataset.v) { t.suivre = x.target.dataset.v === 'chemins'; afficherTrace(); } };
  $('#nom-trace').oninput = x => { t.etat = { ...t.etat, nom: x.target.value }; t.envoye = false; garderT(); afficherAction(); };
  const gestes = { annuler: annulerT, retablir: retablirT, effacer: () => { t.remarque = null; changerT({ nom: 'Mon tracé', etapes: [], troncons: [] }); }, boucler: () => ajouterEtape(t.etat.etapes[0], t.points), retour: allerRetour, inverser, importer: importerT };
  for (const k in gestes) $(`#t-${k}`).onclick = gestes[k];
  $('#t-enregistrer').onclick = enregistrerT; $('#t-ouvrir').onclick = ouvrirMesTraces;
  $('#t-proposer').onclick = () => proposerBoucle(boucleAffichee() !== null);
  $('#longueur').onchange = x => { const v = Math.round(+x.target.value); if (v >= 2) { reglages.longueurs[t.activite] = Math.min(ACTIVITES[t.activite][4], v); garderReglages(); } afficherTrace(); };
  $('#pentes').onchange = x => { reglages.pentes = x.target.checked; garderReglages(); bilanDessine = null; afficherTrace(); };
  $('#legende-pentes').replaceChildren(...['< 5 %', '5-10', '10-15', '15-20', '> 20 %'].map((n, k) => h('span', {}, h('i', { style: `background:${COULEURS_PENTES[k]}` }), n)));
  $('#t-exporter').onclick = x => menuSous(x.currentTarget, [['GPX, pour les autres applications…', () => exporterT('gpx')], ['FIT, pour Garmin…', () => exporterT('fit')]]);
  Carte.surTrace({ ajouter: ajouterEtape, deplacer: deplacerEtape, menu: (i, x, y) => menu(x, y, [['Supprimer ce point', () => supprimerEtape(i)]]) });
  listen('lecture', ({ payload: p }) => { if (surMontre.n === 'lecture') { surMontre.p = p; afficherGestion(); } });
  afficherTrace();
}
