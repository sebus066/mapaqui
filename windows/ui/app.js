// Écrans de Mapaqui pour Windows. Même déroulement que `Modele.swift`.
'use strict';
const { invoke } = window.__TAURI__.core, { listen } = window.__TAURI__.event;
const $ = s => document.querySelector(s);

/** h('div.classe', { attributs, onclick }, enfants…) ; le texte est toujours échappé. */
function h(t, a, ...e) {
  const [n, ...cl] = t.split('.'), x = document.createElement(n);
  if (cl.length) x.className = cl.join(' ');
  for (const k in a) {
    if (k.startsWith('on')) x[k] = a[k];
    else if (a[k] === true) x.setAttribute(k, '');
    else if (a[k] !== false && a[k] != null) x.setAttribute(k, a[k]);
  }
  x.append(...e.flat(3).filter(y => y != null && y !== false));
  return x;
}
function icone(n, cl = '') {
  const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg'), u = document.createElementNS('http://www.w3.org/2000/svg', 'use');
  s.setAttribute('class', ('i ' + cl).trim()); s.setAttribute('aria-hidden', 'true'); u.setAttribute('href', '#i-' + n); s.append(u);
  return s;
}
const taille = o => {
  const u = ['octets', 'ko', 'Mo', 'Go', 'To'];
  let i = 0;
  while (o >= 999.5 && i < 4) { o /= 1000; i++; }
  return o.toLocaleString('fr-FR', { maximumFractionDigits: i > 2 ? 2 : i > 1 ? 1 : 0 }) + ' ' + u[i];
};
const km = d => d.toLocaleString('fr-FR', { minimumFractionDigits: 1, maximumFractionDigits: 1 });
const presser = (boite, v) => boite.querySelectorAll('button').forEach(b => b.setAttribute('aria-pressed', b.dataset.v === String(v)));

// MARK: État

const m = {
  nom: 'Fenouillèdes', zone: { ouest: 2.440, sud: 42.765, est: 2.565, nord: 42.855 }, theme: null, options: null, fond: 'osm', balises: null, onglet: 'carte', ongletGestion: 'cartes', etendue: 'zone', idRegion: 'france',
  region: null, etatRegion: null, pretes: [], phase: { n: 'reglage' }, liaison: { n: 'recherche' }, restant: null, choix: new Set(), ouverts: new Set(['Chemins et itinéraires']), fiches: {},
};
let infos, parId, avantVaste = null, chrono = null;

const NOMS = { montre: ['la montre', 'à la montre', 'de la montre'], edge: ["l'Edge", "à l'Edge", "de l'Edge"], gps: ['le GPS', 'au GPS', 'du GPS'] };
const etatMontre = () => m.liaison.n === 'presente' ? m.liaison.e : null;
const nomme = i => NOMS[etatMontre()?.genre ?? 'montre'][i];
const occupe = () => ['creation', 'envoi', 'transfert'].includes(m.phase.n);
const enRegion = () => m.etendue === 'region';
const largeurKm = z => (z.est - z.ouest) * 111.32 * Math.cos((z.nord + z.sud) / 2 * Math.PI / 180), hauteurKm = z => (z.nord - z.sud) * 110.57;
const surface = z => largeurKm(z) * hauteurKm(z);
const tropGrande = () => !enRegion() && surface(m.zone) > infos.surfaceMax;
const peutCreer = () => !occupe() && !tropGrande() && m.nom.trim() !== '' && !(enRegion() && m.etatRegion?.tropGrande);
const carteFaite = () => ['prete', 'envoyee', 'envoi'].includes(m.phase.n) ? m.phase.c : null;
const dejaPresente = () => { const c = carteFaite(); return !!c && !!etatMontre()?.cartes.some(x => x.fichier.toLowerCase() === c.nomMontre.toLowerCase()); };
const peutEnvoyer = () => m.phase.n === 'prete' && etatMontre()?.marque === 'garmin';
const situation = r => parId[r.parent]?.nom ?? r.continent ?? '';

function invalider() { if (!occupe()) m.phase = { n: 'reglage' }; }
function changer(f) { f(); invalider(); toutAfficher(); }
function garderOptions() {
  const o = { ...m.options };
  if (avantVaste !== null) o.equidistance = avantVaste; // réglage provisoire d'un grand pays
  invoke('garder_options', { options: o });
}
function options(f) { changer(() => f(m.options)); garderOptions(); }

let demandeRegion = 0;
async function changerEtendue() {
  invalider();
  const n = ++demandeRegion;
  m.etatRegion = null;
  m.region = null;
  toutAfficher();
  if (enRegion()) {
    m.nom = parId[m.idRegion].nom;
    const r = await invoke('region', { id: m.idRegion });
    if (n !== demandeRegion) return;
    m.region = r;
  }
  // 20 m par défaut pour un grand pays (taille du fichier) ; on rend ensuite le réglage d'avant.
  if (m.region?.vaste) { if (avantVaste === null) { avantVaste = m.options.equidistance; m.options.equidistance = Math.max(20, avantVaste); } }
  else if (avantVaste !== null) { m.options.equidistance = avantVaste; avantVaste = null; }
  if (m.onglet === 'carte') Carte.montrer(m.region?.emprise ?? m.zone);
  toutAfficher();
  if (enRegion()) actualiserRegion();
}
async function actualiserRegion() {
  if (!enRegion()) return;
  const id = m.idRegion;
  invoke('regions_pretes').then(p => m.pretes = p);
  const e = await invoke('etat_region', { id }).catch(() => null);
  if (enRegion() && m.idRegion === id) { m.etatRegion = e; toutAfficher(); }
}
async function rafraichirDonnees() {
  if (!enRegion() || occupe()) return;
  m.etatRegion = null; invalider(); toutAfficher();
  await invoke('oublier_region', { id: m.idRegion }).catch(erreur);
  actualiserRegion();
}

/** Estimation à partir de la vitesse constatée depuis le début de l'étape. */
function estimer(cle, p) {
  const t = Date.now() / 1000;
  if (chrono?.cle !== cle) { chrono = { cle, debut: t, p0: p }; m.restant = null; return; }
  const e = t - chrono.debut;
  if (p - chrono.p0 <= .004 || e <= 6) return;
  const n = Math.ceil(e * (1 - p) / (p - chrono.p0) / 60);
  m.restant = n < 2 ? 'Encore une minute environ' : n < 90 ? `Encore ${n} minutes environ` : `Encore ${Math.floor(n / 60)} h ${Math.floor(n % 60 / 10) * 10} environ`;
}

// MARK: Création et envoi

const ETAPES = ['donnees', 'decoupe', 'relief', 'fabrication'];
const etapes = () => enRegion() ? ETAPES : ETAPES.filter(e => e !== 'decoupe');

async function creer() {
  if (!peutCreer()) return;
  chrono = null; m.restant = null;
  m.phase = { n: 'creation', etape: 'donnees', titre: 'Téléchargement de la carte', p: 0 };
  toutAfficher();
  try {
    const c = await invoke('creer', { demande: { nom: m.nom.trim(), zone: m.zone, region: enRegion() ? m.idRegion : null, theme: m.theme.id, options: m.options } });
    m.phase = { n: 'prete', c };
    m.fiches = await invoke('fiches').catch(() => m.fiches);
  } catch (e) { m.phase = e?.annule ? { n: 'reglage' } : { n: 'erreur', t: e?.message ?? String(e) }; }
  toutAfficher();
  actualiserRegion();
}
listen('avancement', ({ payload: v }) => {
  const f = m.phase;
  if (f.n === 'creation' && v.etape) {
    const i = ETAPES.indexOf(v.etape), j = ETAPES.indexOf(f.etape);
    if (i > j || (i === j && v.p > f.p)) { Object.assign(f, { etape: v.etape, titre: v.titre, p: v.p }); estimer(v.etape, v.p); }
  } else if ((f.n === 'envoi' || f.n === 'transfert') && !v.etape) { f.p = v.p; estimer(f.n, v.p); }
  else return;
  if (m.onglet === 'carte' || f.n === 'transfert') afficherAction();
  pied();
});

/** Un échange avec l'appareil à la fois ; on revient ensuite à l'état précédent, ou à `apres`. */
async function echange(phase, commande, args, apres) {
  if (occupe()) return false;
  const avant = m.phase;
  let ok = true;
  m.phase = { ...phase, p: 0 }; chrono = null; m.restant = null;
  toutAfficher();
  try { await invoke(commande, args); } catch (e) { ok = false; if (!e?.annule) erreur(e); }
  m.phase = ok && apres ? apres : avant;
  toutAfficher();
  await actualiserMontre();
  if ($('#gestion').open) lireTraces();
  return ok;
}
function envoyer() { if (peutEnvoyer()) { const c = m.phase.c; echange({ n: 'envoi', c }, 'envoyer', {}, { n: 'envoyee', c }); } }
async function ajouter(polar) {
  const f = await invoke('choisir_carte', { polar }).catch(erreur);
  if (f) echange({ n: 'transfert', t: `Envoi de ${f.nom}` }, 'ajouter', { chemin: f.chemin, polar });
}
async function sauvegarder(c) {
  const vers = await invoke('choisir_copie', { carte: c }).catch(erreur);
  if (vers) echange({ n: 'transfert', t: `Copie de « ${c.titre} » sur le PC` }, 'sauvegarder', { carte: c, vers });
}

// MARK: Appareil

let lecture = false, minuterie;
async function actualiserMontre() {
  clearTimeout(minuterie);
  if (!lecture && !['envoi', 'transfert'].includes(m.phase.n)) {
    lecture = true;
    let l;
    try { const e = await invoke('appareil'); l = e ? { n: 'presente', e } : { n: 'absente' }; } catch (e) { l = { n: 'souci', t: e?.message ?? String(e) }; }
    lecture = false;
    if (JSON.stringify(l) !== JSON.stringify(m.liaison)) { m.liaison = l; if (!l.e) { surMontre = { n: 'lecture', p: 0 }; choixTraces.clear(); } toutAfficher(); }
    if (l.e && $('#gestion').open && surMontre.n === 'lecture') lireTraces();
  }
  clearTimeout(minuterie);
  // Une fois l'appareil trouvé, on le laisse tranquille plus longtemps.
  minuterie = setTimeout(actualiserMontre, m.liaison.n === 'presente' ? 30000 : 6000);
}

// MARK: Boîtes

/** Boîte de question. Rend l'indice du bouton choisi ; Échap vaut le premier. */
let suite = Promise.resolve();
function demander(titre, texte, boutons) {
  return suite = suite.then(() => new Promise(fini => {
    const d = $('#question');
    d.querySelector('h3').textContent = titre;
    d.querySelector('p').textContent = texte;
    d.querySelector('.boutons').replaceChildren(...boutons.map((b, i) => h('button.bouton' + (b.genre ? '.' + b.genre : ''), { onclick: () => { d.close(); fini(i); } }, b.t)));
    d.onclose = () => { if (!d.open) fini(0); }; // Échap ; ignore la fermeture tardive de la question d'avant
    d.showModal();
    d.querySelector('.boutons button').focus(); // le choix sans risque est présélectionné
  }));
}

/** À l'ouverture, un échec reste silencieux : on peut très bien travailler sans réseau. */
async function chercherMaj(demandee) {
  let n;
  try { n = await invoke('chercher_maj'); } catch (e) { return demandee && erreur(e); }
  if (!n) return demandee && demander('Mapaqui est à jour', `Tu as la dernière version, la ${infos.version}.`, [{ t: 'OK' }]);
  const r = await demander(`Mapaqui ${n.version} est disponible`, `Tu as la version ${infos.version}. Le téléchargement fait ${taille(n.octets)}, puis Mapaqui se rouvre. Tes cartes et tes réglages sont gardés.`,
    [{ t: 'Plus tard' }, { t: 'Voir les nouveautés' }, { t: 'Mettre à jour', genre: 'principal' }]);
  if (r === 1) { invoke('ouvrir_site', { site: 'versions' }); return chercherMaj(demandee); }
  if (r !== 2) return;
  if (occupe()) return demander('Un travail est en cours', "Attends la fin de la carte ou de l'envoi, puis relance la mise à jour.", [{ t: 'OK' }]);
  await echange({ n: 'transfert', t: `Téléchargement de Mapaqui ${n.version}`, d: 'Mapaqui se rouvrira toute seule', maj: true }, 'installer_maj', {});
}
function erreur(e) { demander('Un problème est survenu', e?.message ?? String(e), [{ t: 'OK' }]); }

// MARK: Affichage

let themeDessine = '';
function toutAfficher() {
  const oc = occupe(), r = enRegion(), dessin = m.onglet === 'trace';
  presser($('#onglet'), m.onglet);
  $('#reglages').hidden = dessin; $('#tracage').hidden = !dessin;
  $('#bouton-fond span').textContent = `Fond : ${Carte.FONDS[m.fond].nom}`;
  $('#panneau').classList.toggle('occupe', oc);
  $('#reglages').inert = oc;
  presser($('#etendue'), m.etendue); presser($('#equidistance'), m.options.equidistance);
  $('#bouton-region').hidden = !r;
  if (r) { $('#bouton-region b').textContent = parId[m.idRegion].nom; $('#bouton-region small').textContent = situation(parId[m.idRegion]); }
  $('#info-etendue').replaceChildren(...infoEtendue());
  if ($('#nom').value !== m.nom) $('#nom').value = m.nom;

  const cle = JSON.stringify([m.theme.id, m.options]);
  if (cle !== themeDessine) {
    themeDessine = cle;
    dessinerPaysage($('#montre canvas'), m.theme, m.options);
    document.querySelectorAll('#themes button').forEach((b, i) => dessinerPaysage(b.firstChild, infos.themes[i], m.options));
    presser($('#themes'), m.theme.id);
    $('#resume').textContent = m.theme.resume;
    $('#courbes').checked = m.options.courbes; $('#equidistance').hidden = !m.options.courbes;
    const egal = l => l.length === m.options.affiches.length && l.every(e => m.options.affiches.includes(e));
    presser($('#modeles'), infos.modeles.find(x => egal(x[1]))?.[0]);
    $('#note-routage').hidden = ['sentiers', 'cyclables'].every(e => m.options.affiches.includes(e));
    afficherGroupes();
  }

  Carte.regler({ zone: dessin ? null : m.zone, contours: r ? m.region?.contours ?? [] : null, actif: !oc, alerte: tropGrande() });
  $('#cadre-ici').hidden = r || dessin; $('#cadre-ici').disabled = oc; $('#recherche input').disabled = oc && !dessin;
  const et = $('#etiquette'), trop = tropGrande();
  et.hidden = dessin;
  et.classList.toggle('trop', trop);
  et.textContent = r ? parId[m.idRegion].nom : trop ? `Zone trop grande : ${Math.floor(surface(m.zone)).toLocaleString('fr-FR')} km², ${infos.surfaceMax} km² au maximum` : `${km(largeurKm(m.zone))} × ${km(hauteurKm(m.zone))} km  ·  ${Math.floor(surface(m.zone))} km²`;
  afficherAppareil(); afficherAction(); afficherGestion();
}

function infoEtendue() {
  if (!enRegion()) return ['Déplace et redimensionne le cadre sur la carte.'];
  const e = m.etatRegion;
  if (!e) return ['Vérification des données…'];
  if (e.pretes) return [
    h('span', {}, `Données du ${new Date((e.date ?? 0) * 1000).toLocaleDateString('fr-FR', { day: 'numeric', month: 'long' })} déjà sur ce PC.`),
    h('button.lien', { title: 'Efface ces données pour retélécharger la version du jour', onclick: rafraichirDonnees }, 'Actualiser')];
  if (e.tropGrande) return [h('span.rouge', {}, 'Trop grand pour tenir sur un appareil Garmin. Choisis une de ses régions.')];
  if (e.octetsATelecharger > 0) return [h('span', {}, `${taille(e.octetsATelecharger)} à télécharger, plus le relief.` + (e.octetsATelecharger > 1.5e9 ? ' Compte plusieurs heures la première fois ; tu peux continuer à utiliser le PC.' : ''))];
  return e.octetsSource > 0 ? ['Téléchargement déjà fait.'] : ['Taille inconnue : le serveur ne répond pas.'];
}

function afficherGroupes() {
  const actif = document.activeElement?.dataset?.e;
  $('#groupes').replaceChildren(...infos.groupes.map(g => {
    const n = g.elements.filter(e => m.options.affiches.includes(e.id)).length, ouvert = m.ouverts.has(g.titre);
    return h('div.groupe', {},
      h('button', { 'aria-expanded': String(ouvert), 'data-e': g.titre, onclick: () => { m.ouverts.delete(g.titre) || m.ouverts.add(g.titre); afficherGroupes(); } }, icone('chevron', 'chevron'), h('span', {}, g.titre), h('span.nombre', {}, `${n} sur ${g.elements.length}`)),
      ouvert && h('div', {}, g.elements.map(e => {
        const c = h('input', { type: 'checkbox', 'data-e': e.id, onchange: () => options(o => o.affiches = c.checked ? [...o.affiches, e.id] : o.affiches.filter(x => x !== e.id)) });
        c.checked = m.options.affiches.includes(e.id);
        return h('label', {}, c, e.titre);
      })));
  }));
  if (actif) document.querySelector(`[data-e="${CSS.escape(actif)}"]`)?.focus();
}

function afficherAppareil() {
  const l = m.liaison, e = l.e;
  const [i, cl, t, d] = {
    recherche: ['cable', 'gris', "Recherche d'un appareil…", 'Un instant'],
    absente: ['cable', 'gris', 'Aucun appareil branché', 'Branche ta montre ou ton GPS vélo en USB'],
    souci: ['alerte', 'orange', 'Appareil indisponible', l.t],
    presente: e && [e.genre, 'vert', e.modele, e.afficheDesCartes ? `En USB, ${taille(e.libre)} libres` : "Aucun fond Garmin trouvé : ce modèle n'affiche peut-être pas les cartes"],
  }[l.n];
  $('#appareil').replaceChildren(icone(i, cl), h('div', {}, h('b', {}, t), h('small', {}, d)),
    ...(e ? [h('button.bouton.mini', { id: 'gerer', title: `Voir, sauvegarder et supprimer les cartes et les tracés ${nomme(2)}`, onclick: ouvrirGestion }, 'Gérer')] : []));
}

const bouton = (t, i, actif, f) => h('button.bouton.principal', { disabled: !actif, onclick: f }, icone(i), t);
const note = (i, cl, t, d) => h('div.note', {}, icone(i, cl), h('div', {}, h('b', {}, t), d && h('p', {}, d)));
const avance = (t, d, p) => h('div.avance', {}, h('div.haut', {}, h('b', {}, t), h('span.nombre.gris', {}, `${Math.floor(p * 100)} %`)),
  h('div.jauge', { role: 'progressbar', 'aria-valuenow': Math.floor(p * 100), 'aria-label': t }, h('i', { style: `width:${p * 100}%` })), h('small', {}, d));
const encore = () => m.restant ? `  ·  ${m.restant}` : '';
const annulerTravail = () => h('button.bouton', { onclick: e => { e.target.disabled = true; invoke('annuler'); } }, 'Annuler');

function afficherAction() {
  if (m.onglet === 'trace') { $('#action').dataset.n = 'trace'; return $('#action').replaceChildren(...actionTrace()); }
  const f = m.phase, e = etatMontre(), l = [];
  if (e?.marque === 'polar' && !occupe()) l.push(h('p.aide', {}, "Les Polar n'acceptent que les cartes de Polar Flow. Télécharge-la sur leur site, puis envoie-la d'ici."),
    h('div.cote', {}, h('button.bouton', { onclick: () => invoke('ouvrir_site', { site: 'polar' }) }, 'Ouvrir Polar Flow'), h('button.bouton', { onclick: () => ajouter(true) }, 'Envoyer un fichier…')));
  if (f.n === 'reglage') l.push(bouton('Créer la carte', 'carte', peutCreer(), creer));
  if (f.n === 'creation') {
    // Mise à jour sur place : le bouton « Annuler » garde son état.
    const a = avance(f.titre, `Étape ${etapes().indexOf(f.etape) + 1} sur ${etapes().length}${encore()}`, f.p), ici = $('#action');
    if (ici.dataset.n === 'creation') { ici.firstChild.replaceWith(a); return; }
    l.push(a, annulerTravail());
  }
  if (f.n === 'transfert') l.push(avance(f.t, m.restant ?? f.d ?? 'Ne débranche pas le câble', f.p));
  if (f.n === 'envoi') l.push(avance(`Envoi ${nomme(1)}`, 'Ne débranche pas le câble' + encore(), f.p));
  if (f.n === 'prete') l.push(note('ok', 'vert', `Carte prête, ${taille(f.c.octets)}`, dejaPresente()
      ? `Une carte du même nom est déjà sur ${nomme(0)} : la nouvelle la remplacera.`
      : !e ? "Branche ta montre ou ton GPS vélo pour l'envoyer." : e.marque === 'polar' ? 'Cette carte est au format Garmin, une Polar ne peut pas la lire.' : null),
    bouton(dejaPresente() ? `Remplacer sur ${nomme(0)}` : `Envoyer ${nomme(1)}`, 'bas', peutEnvoyer(), envoyer),
    h('button.lien', { onclick: () => invoke('montrer_fichier') }, "Afficher le fichier dans l'Explorateur"));
  if (f.n === 'envoyee') {
    const autre = e?.cartes.find(c => !c.deGarmin && c.fichier !== f.c.nomMontre);
    l.push(note('ok', 'vert', `Carte copiée sur ${nomme(0)}`, "Débranche l'appareil, puis active la carte dans ses réglages de carte." + (autre ? ` Désactive ${autre.titre} au même endroit si elle la recouvre.` : '')),
      bouton('Créer une autre carte', 'plus', true, () => changer(() => {})));
  }
  if (f.n === 'erreur') l.push(note('alerte', 'orange', "La carte n'a pas été créée", f.t), bouton('Réessayer', 'encore', peutCreer(), creer));
  $('#action').dataset.n = f.n;
  $('#action').replaceChildren(...l);
}

// MARK: Cartes de l'appareil

function ouvrirGestion() { m.choix.clear(); choixTraces.clear(); m.ongletGestion = m.onglet === 'trace' ? 'traces' : 'cartes'; $('#gestion').showModal(); afficherGestion(); lireTraces(); }
const surTraces = () => m.ongletGestion === 'traces' && etatMontre()?.marque === 'garmin';
function choisirOngletGestion(v) { m.ongletGestion = v; afficherGestion(); document.querySelector(`#onglet-gestion [data-v=${v}]`)?.focus(); }
const selection = () => etatMontre()?.cartes.filter(c => c.modifiable && m.choix.has(c.fichier)) ?? [];

function afficherGestion() {
  const d = $('#gestion');
  if (!d.open) return;
  const e = etatMontre(), haut = d.querySelector('.corps')?.scrollTop ?? 0;
  if (!e) return d.replaceChildren(h('div.vide', {}, icone('cable'), h('b', {}, 'Aucun appareil branché'), 'Branche ta montre ou ton GPS vélo avec son câble USB pour gérer ses cartes et ses tracés.'), h('footer', {}));
  const garmin = e.marque === 'garmin', total = Math.max(1, e.capacite), cartes = e.cartes.reduce((s, c) => s + c.octets, 0), autre = Math.max(0, total - e.libre - cartes);
  const tri = l => l.sort((a, b) => b.octets - a.octets);
  const ajoutees = tri(e.cartes.filter(c => !garmin || c.modifiable)), fonds = tri(e.cartes.filter(c => garmin && !c.modifiable));
  const part = o => `width:${Math.min(100, o / total * 100)}%`;
  d.replaceChildren(
    h('header', {}, h('div', {}, h('h3', {}, e.modele), h('span.gris', {}, `${taille(e.libre)} libres sur ${taille(e.capacite)}`)),
      h('div.place', { role: 'img', 'aria-label': `Cartes : ${taille(cartes)}. Autres données : ${taille(autre)}.` }, h('i', { style: part(cartes) }), h('i', { style: part(autre) })),
      h('div.legende', {}, h('span', {}, h('i', { style: 'background:var(--accent)' }), `Cartes ${taille(cartes)}`), h('span', {}, h('i', { style: 'background:var(--second)' }), `Autres données ${taille(autre)}`)),
      garmin && h('div.segments', { id: 'onglet-gestion', role: 'group', 'aria-label': 'Afficher' }, [['cartes', 'Cartes'], ['traces', 'Tracés']].map(([v, n]) => h('button', { 'data-v': v, 'aria-pressed': String((v === 'traces') === surTraces()), onclick: () => choisirOngletGestion(v) }, n)))),
    surTraces() ? h('div.corps', {}, corpsTraces()) : h('div.corps', {}, h('h4', {}, garmin ? 'Cartes ajoutées' : 'Fichiers de la montre'), ajoutees.length ? ajoutees.map(c => fiche(c, garmin)) : h('p.gris', {}, 'Aucune carte ajoutée sur cet appareil.'),
      fonds.length > 0 && [h('h4', {}, "Fonds Garmin d'origine, protégés"), fonds.map(c => fiche(c, garmin))]),
    h('footer', {}));
  d.querySelector('.corps').scrollTop = haut;
  pied();
}

function fiche(c, garmin) {
  const libre = c.modifiable && garmin, choisi = m.choix.has(c.fichier);
  const basculer = () => { if (occupe()) return; m.choix.delete(c.fichier) || m.choix.add(c.fichier); afficherGestion(); document.querySelector(`[data-c="${CSS.escape(c.fichier)}"]`)?.focus(); };
  const boite = libre && h('input', { type: 'checkbox', 'data-c': c.fichier, 'aria-label': `Sélectionner ${c.titre}`, disabled: occupe(), onclick: x => x.stopPropagation(), onchange: basculer });
  if (boite) boite.checked = choisi;
  const f = libre ? m.fiches[c.fichier] : null, jour = s => new Date(s * 1000).toLocaleDateString('fr-FR', { day: 'numeric', month: 'long', year: 'numeric' });
  return h('div.fiche' + (choisi ? '.choisi' : ''), { onclick: libre ? basculer : null }, boite || icone(garmin ? 'cadenas' : 'carte'),
    h('div', {}, h('b', {}, c.titre), f?.ancienne ? h('small.orange', {}, `Données du ${jour(f.date)} : plus de six mois`) : h('small', {}, f ? `Créée avec Mapaqui le ${jour(f.date)}` : c.creeeIci ? 'Créée avec Mapaqui' : c.fichier)),
    f && h('button.bouton.mini.refaire' + (f.ancienne ? '.principal' : ''), { title: "Refaire cette carte avec les mêmes réglages et les données du jour, puis la remplacer sur l'appareil", disabled: occupe(), onclick: x => { x.stopPropagation(); refaire(f); } }, icone('encore'), 'Refaire'),
    h('span.nombre.gris', {}, taille(c.octets)),
    libre && h('button', { title: 'Enregistrer une copie sur le PC', 'aria-label': `Enregistrer ${c.titre} sur le PC`, disabled: occupe(), onclick: x => { x.stopPropagation(); sauvegarder(c); } }, icone('bas')));
}

/** Reprend les réglages d'une carte déjà faite et la refait avec les données du jour. */
async function refaire(f) {
  if (occupe()) return;
  if (f.region && !parId[f.region]) return erreur({ message: "Cette région n'existe plus dans Mapaqui." });
  $('#gestion').close();
  changerOnglet('carte');
  if (f.region) { m.etendue = 'region'; m.idRegion = f.region; await changerEtendue(); await invoke('oublier_region', { id: f.region }).catch(() => {}); }
  else { m.etendue = 'zone'; m.zone = f.zone; await changerEtendue(); }
  m.nom = f.nom; $('#nom').value = f.nom;
  m.theme = infos.themes.find(x => x.id === f.theme) ?? m.theme;
  m.options = { ...f.options };
  invalider(); toutAfficher();
  creer();
}

function pied() {
  const p = $('#gestion footer');
  if (!p) return;
  if (m.phase.n === 'transfert') return p.replaceChildren(avance(m.phase.t, 'Ne débranche pas le câble' + encore(), m.phase.p));
  if (surTraces()) {
    const n = selectionTraces().length;
    return p.replaceChildren(h('div.rang', {},
      h('button.bouton', { id: 'ajouter-traces', disabled: !peutEnvoyerTrace(), title: 'Envoyer un tracé GPX ou FIT déjà présent sur le PC', onclick: ajouterTraces }, 'Ajouter un fichier…'), h('span'),
      h('button.bouton', { onclick: () => $('#gestion').close() }, 'Fermer'),
      h('button.bouton.danger', { id: 'supprimer', disabled: !n || occupe(), onclick: supprimerTraces }, n > 1 ? `Supprimer (${n})` : 'Supprimer')));
  }
  const s = selection();
  p.replaceChildren(h('div.rang', {},
    etatMontre()?.marque === 'garmin' && h('button.bouton', { disabled: occupe(), title: 'Envoyer une carte .img déjà présente sur le PC', onclick: () => ajouter(false) }, 'Ajouter un fichier…'), h('span'),
    h('button.bouton', { onclick: () => $('#gestion').close() }, 'Fermer'),
    h('button.bouton.danger', { id: 'supprimer', disabled: !s.length || occupe(), onclick: supprimer }, s.length ? `Supprimer, libère ${taille(s.reduce((t, c) => t + c.octets, 0))}` : 'Supprimer')));
}

async function supprimer() {
  const s = selection(), un = s.length === 1;
  if (!s.length || occupe()) return;
  const texte = (un ? '' : s.map(c => c.titre).join(', ') + '. ') + 'Cette suppression est définitive. ' + (s.some(c => !c.creeeIci)
    ? "Mapaqui ne peut pas recréer les cartes venues d'ailleurs : enregistre-les d'abord sur le PC si tu veux les garder." : 'Tu pourras recréer ces cartes avec Mapaqui.');
  const r = await demander(un ? `Supprimer « ${s[0].titre} » ${nomme(2)} ?` : `Supprimer ${s.length} cartes ${nomme(2)} ?`, texte, [{ t: 'Annuler' }, { t: un ? 'Supprimer la carte' : `Supprimer les ${s.length} cartes`, genre: 'danger' }]);
  if (r !== 1) return;
  m.choix.clear();
  echange({ n: 'transfert', t: un ? `Suppression de « ${s[0].titre} »` : `Suppression de ${s.length} cartes` }, 'supprimer', { cartes: s.map(c => ({ fichier: c.fichier, octets: c.octets })) });
}

// MARK: Pays et régions

const CONTINENTS = ['Europe', 'Afrique', 'Amérique du Nord', 'Amérique centrale', 'Amérique du Sud', 'Asie', 'Océanie', 'Antarctique'];
const plat = s => s.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replaceAll('-', ' ');
const deplies = new Set();
function trouves(q) {
  q = plat(q.trim());
  const rang = r => plat(r.nom).startsWith(q) ? 0 : 1; // un nom qui commence par la recherche passe devant
  return infos.regions.filter(r => plat(r.nom).includes(q) || plat(r.id).includes(q)).sort((a, b) => rang(a) - rang(b) || a.nom.length - b.nom.length);
}
function choisirRegion(r) { m.idRegion = r.id; $('#regions').close(); changerEtendue(); }
function afficherRegions() {
  const q = $('#regions input').value, boite = $('#regions .liste'), l = [];
  const ligne = (r, n, ou, enfants) => h('div.r' + (r.id === m.idRegion ? '.choisi' : ''), {},
    h('button', { onclick: () => choisirRegion(r), style: `padding-left:${8 + n * 18}px` }, h('span', {}, r.nom, ou && h('small', {}, situation(r))), r.id === m.idRegion && icone('coche')),
    enfants && h('button', { 'aria-label': deplies.has(r.id) ? `Replier ${r.nom}` : `Voir les régions : ${r.nom}`, onclick: () => { deplies.delete(r.id) || deplies.add(r.id); const y = boite.scrollTop; afficherRegions(); boite.scrollTop = y; } }, icone('chevron', 'chevron' + (deplies.has(r.id) ? ' ouvert' : ''))));
  if (q.trim()) {
    l.push(...trouves(q).map(r => ligne(r, 0, true)));
    if (!l.length) l.push(h('p.aide.centre', { style: 'padding:30px' }, 'Aucun résultat'));
  } else {
    const enfants = Object.groupBy(infos.regions, r => r.parent ?? '/' + (r.continent ?? ''));
    const arbre = (x, n) => (x ?? []).flatMap(r => [ligne(r, n, false, !!enfants[r.id]), ...(deplies.has(r.id) ? arbre(enfants[r.id], n + 1) : [])]);
    if (m.pretes.length) l.push(h('h4', {}, 'Déjà sur ce PC'), ...m.pretes.map(id => ligne(parId[id], 0, true)));
    for (const c of CONTINENTS) if (enfants['/' + c]) l.push(h('h4', {}, c), ...arbre(enfants['/' + c], 0));
  }
  boite.replaceChildren(...l);
}

// MARK: Lieux

let attente, demande = 0;
function chercher() {
  const i = $('#recherche input'), q = i.value.trim();
  i.nextElementSibling.hidden = !i.value;
  clearTimeout(attente);
  const n = ++demande;
  if (q.length < 2) return $('#resultats').replaceChildren();
  attente = setTimeout(async () => {
    const l = await invoke('chercher', { texte: q }).catch(() => null);
    if (n !== demande) return;
    $('#resultats').replaceChildren(...(l?.length ? l.map(r => h('button', { onclick: () => choisirLieu(r) }, h('b', {}, r.nom), h('small', {}, r.detail))) : [h('p.aide', {}, l ? 'Aucun résultat' : 'La recherche ne répond pas.')]));
  }, 350);
}
function choisirLieu(r) {
  const dLat = 5 / 110.57, dLon = 5 / (111.32 * Math.cos(r.lat * Math.PI / 180));
  $('#recherche input').value = ''; chercher();
  if (m.onglet === 'trace') { const d = 2 / 111; return Carte.montrer({ ouest: r.lon - d, est: r.lon + d, sud: r.lat - d, nord: r.lat + d }); } // on déplace la vue, sans toucher à la carte en préparation
  m.zone = { ouest: r.lon - dLon, sud: r.lat - dLat, est: r.lon + dLon, nord: r.lat + dLat };
  m.etendue = 'zone'; m.nom = r.nom;
  changerEtendue();
}

// MARK: Onglets et fond de carte

/** Les sentiers se voient mieux sur le fond topo : on l'affiche en ouvrant les tracés. */
function changerOnglet(v, cadrer = true) {
  if (v === m.onglet) return;
  m.onglet = v;
  const topo = v === 'trace';
  if (m.fond === (topo ? 'osm' : 'topo')) changerFond(topo ? 'topo' : 'osm');
  if (topo) afficherTrace(); else Carte.tracer(null);
  toutAfficher();
  const z = topo ? empriseT() : m.region?.emprise ?? m.zone;
  if (cadrer && z) Carte.montrer(z);
}
function changerFond(v) { m.fond = v; Carte.fond(v); $('#bouton-fond span').textContent = `Fond : ${Carte.FONDS[v].nom}`; afficherChoixFond(); }
function changerBalises(v) { m.balises = v; Carte.balises(v); afficherChoixFond(); }
function afficherChoixFond() {
  const ligne = (n, actif, cle, f) => h('button', { role: 'radio', 'aria-checked': String(actif), 'data-v': cle, onclick: f }, icone('coche'), n);
  $('#choix-fond').replaceChildren(
    h('h4', { id: 'titre-fond' }, 'Fond de carte'), h('div', { role: 'radiogroup', 'aria-labelledby': 'titre-fond' }, Object.entries(Carte.FONDS).map(([k, x]) => ligne(x.detail, k === m.fond, k, () => changerFond(k)))),
    h('h4', { id: 'titre-balises' }, 'Itinéraires balisés par-dessus'), h('div', { role: 'radiogroup', 'aria-labelledby': 'titre-balises' }, ligne('Aucun', !m.balises, 'aucun', () => changerBalises(null)), Object.entries(Carte.BALISES).map(([k, n]) => ligne(n, k === m.balises, k, () => changerBalises(k)))));
}
function ouvrirFond(o) { $('#choix-fond').hidden = !o; $('#bouton-fond').setAttribute('aria-expanded', String(o)); }

// MARK: Démarrage

async function demarrer() {
  infos = await invoke('demarrer');
  parId = Object.fromEntries(infos.regions.map(r => [r.id, r]));
  invoke('fiches').then(f => { m.fiches = f; afficherGestion(); }).catch(() => {});
  m.options = infos.options; m.theme = infos.themes[0];
  $('#themes').append(...infos.themes.map(t => h('button', { 'data-v': t.id, 'aria-label': `Style ${t.nom}`, onclick: () => changer(() => m.theme = t) }, h('canvas', { width: 144, height: 100 }), t.nom)));
  $('#modeles').append(...infos.modeles.map(([n, l]) => h('button', { 'data-v': n, onclick: () => options(o => o.affiches = [...l]) }, n)));
  const segments = (s, f) => $(s).onclick = e => { const v = e.target.dataset.v; if (v) f(v); };
  segments('#etendue', v => { if (v !== m.etendue) { m.etendue = v; changerEtendue(); } });
  segments('#equidistance', v => { options(o => o.equidistance = Number(v)); });
  segments('#onglet', changerOnglet);
  $('#bouton-fond').onclick = () => ouvrirFond($('#choix-fond').hidden);
  document.addEventListener('click', e => { if (!e.target.closest?.('#fond') && e.target.isConnected) ouvrirFond(false); });
  $('#fond').onkeydown = e => { if (e.key === 'Escape') { ouvrirFond(false); $('#bouton-fond').focus(); } };
  $('#courbes').onchange = e => options(o => o.courbes = e.target.checked);
  $('#nom').oninput = e => changer(() => m.nom = e.target.value);
  $('#cadre-ici').onclick = () => changer(() => {
    const v = Carte.visible(), l = (v.est - v.ouest) / 4, t = (v.nord - v.sud) / 4;
    m.zone = { ouest: v.ouest + l, est: v.est - l, sud: v.sud + t, nord: v.nord - t };
  });
  const rech = $('#recherche input');
  rech.oninput = chercher;
  rech.onkeydown = e => { if (e.key === 'Enter') $('#resultats button')?.click(); if (e.key === 'Escape') { rech.value = ''; chercher(); } };
  rech.nextElementSibling.onclick = () => { rech.value = ''; chercher(); rech.focus(); };
  $('#bouton-region').onclick = () => { $('#regions input').value = ''; afficherRegions(); $('#regions').showModal(); $('#regions .choisi')?.scrollIntoView({ block: 'center' }); };
  $('#regions input').oninput = afficherRegions;
  // Sans preventDefault, Entrée agirait aussi sur le bouton qui reprend la main, et rouvrirait la liste.
  $('#regions input').onkeydown = e => { if (e.key === 'Enter') { e.preventDefault(); $('#regions .r button')?.click(); } };
  $('#regions').onclick = e => { if (e.target === $('#regions')) $('#regions').close(); };
  document.addEventListener('click', e => { const s = e.target.closest?.('[data-site]'); if (s) { e.preventDefault(); invoke('ouvrir_site', { site: s.dataset.site }); } });
  document.addEventListener('contextmenu', e => { if (e.target.tagName !== 'INPUT') e.preventDefault(); });
  addEventListener('keydown', e => {
    if (!e.ctrlKey || document.querySelector('dialog[open]')) return;
    const dessin = m.onglet === 'trace', k = e.key.toLowerCase();
    if (k === 'n' && !dessin) { e.preventDefault(); creer(); }
    if (k === 'e') { e.preventDefault(); dessin ? envoyerT() : envoyer(); }
    if (dessin && e.target.tagName !== 'INPUT' && (k === 'z' || k === 'y')) { e.preventDefault(); k === 'y' || e.shiftKey ? retablirT() : annulerT(); }
  });
  listen('fermeture', async () => {
    if (m.phase.maj) return invoke('quitter'); // rien n'est installé tant que le téléchargement n'est pas fini
    const appareil = m.phase.n !== 'creation';
    const r = await demander('Fermer Mapaqui ?', appareil ? "Un échange avec l'appareil est en cours. Attends la fin avant de fermer : une copie interrompue laisserait une carte incomplète." : 'La création en cours sera arrêtée. Ce qui est déjà téléchargé est gardé.', [{ t: 'Continuer le travail' }, { t: 'Fermer quand même', genre: 'danger' }]);
    if (r === 1) invoke('quitter');
  });
  Carte.ouvrir(m.zone, z => changer(() => m.zone = z));
  changerFond('osm');
  demarrerTrace(infos.trace);
  toutAfficher();
  actualiserMontre();
  $('#version').textContent = `Version ${infos.version}`;
  $('#maj').onclick = () => chercherMaj(true);
  chercherMaj(false);
}
demarrer();
