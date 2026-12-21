#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]
//! Fenêtre de Mapaqui pour Windows : relie la page (`ui/`) au moteur (`coeur/`).
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use tauri::{AppHandle, Emitter, Manager, State};
use tauri_plugin_dialog::DialogExt;
use tauri_plugin_opener::OpenerExt;
use topo_coeur::{appareil::*, fabrique, grande::*, options::*, outils, theme::THEMES, zone::Zone, CarteFaite, Souci, Suivi};

mod tuiles;

struct App {
    ressources: PathBuf,
    travail: PathBuf,
    regions: Vec<Region>,
    appareils: Appareils,
    annule: AtomicBool,
    /// Création, envoi ou suppression en cours : une seule à la fois.
    occupe: AtomicBool,
    carte: Mutex<Option<CarteFaite>>,
}
type Etat_<'a> = State<'a, Arc<App>>;
type Rep<T> = Result<T, Value>;

/// La page distingue une annulation d'une erreur.
fn dire(e: Souci) -> Value { match e { Souci::Annule => json!({ "annule": true }), Souci::Message(m) => json!({ "message": m }) } }

impl App {
    fn region(&self, id: &str) -> Rep<&Region> { self.regions.iter().find(|r| r.id == id).ok_or_else(|| json!({ "message": "Région inconnue." })) }
    fn grande(&self) -> GrandeCarte<'_> { GrandeCarte { ressources: &self.ressources, travail: &self.travail } }
}

/// Réserve l'application pour un travail long, et empêche le PC de s'endormir.
struct Travail(Arc<App>, #[allow(dead_code)] outils::Eveil);
impl Travail {
    fn new(a: &Arc<App>) -> Rep<Travail> {
        if a.occupe.swap(true, Ordering::SeqCst) { return Err(json!({ "message": "Un travail est déjà en cours." })) }
        a.annule.store(false, Ordering::SeqCst);
        Ok(Travail(a.clone(), outils::Eveil::new()))
    }
}
impl Drop for Travail { fn drop(&mut self) { self.0.occupe.store(false, Ordering::SeqCst) } }

/// Exécute hors du fil de l'interface.
async fn ailleurs<T: Send + 'static>(f: impl FnOnce() -> Rep<T> + Send + 'static) -> Rep<T> {
    tauri::async_runtime::spawn_blocking(f).await.unwrap_or_else(|_| Err(json!({ "message": "Une erreur inattendue est survenue. Réessaie." })))
}

#[tauri::command]
fn demarrer(a: Etat_) -> Value {
    let regions: Vec<_> = a.regions.iter().map(|r| json!({ "id": r.id, "nom": r.nom, "parent": r.parent, "continent": r.continent })).collect();
    let elements = |l: std::collections::BTreeSet<Element>| l.into_iter().map(|e| e.id()).collect::<Vec<_>>();
    let gardees = std::fs::read(a.travail.join("options.json")).ok().and_then(|d| serde_json::from_slice::<Options>(&d).ok()).unwrap_or_default();
    json!({
        "regions": regions, "themes": THEMES, "options": gardees, "surfaceMax": Zone::SURFACE_MAX,
        "groupes": Groupe::TOUS.map(|g| json!({ "titre": g.titre(), "elements": Element::TOUS.iter().filter(|e| e.groupe() == g).map(|e| json!({ "id": e.id(), "titre": e.titre() })).collect::<Vec<_>>() })),
        "modeles": [["Essentiel", elements(Options::essentiel())], ["Rando", elements(Options::randonnee())], ["Vélo", elements(Options::cyclisme())], ["Tout", elements(Options::tout())]],
    })
}

#[tauri::command]
fn garder_options(a: Etat_, options: Options) { if let Ok(d) = serde_json::to_vec(&options) { let _ = std::fs::write(a.travail.join("options.json"), d); } }

#[tauri::command]
fn region(a: Etat_, id: String) -> Rep<Value> {
    let r = a.region(&id)?;
    Ok(json!({ "id": r.id, "contours": r.contours, "emprise": r.emprise(), "vaste": r.vaste() }))
}

#[tauri::command]
async fn regions_pretes(a: Etat_<'_>) -> Rep<Vec<String>> { let a = a.inner().clone(); ailleurs(move || Ok(a.grande().pretes(&a.regions))).await }

#[tauri::command]
async fn etat_region(a: Etat_<'_>, id: String) -> Rep<EtatRegion> { let a = a.inner().clone(); ailleurs(move || Ok(a.grande().etat(a.region(&id)?))).await }

#[tauri::command]
async fn oublier_region(a: Etat_<'_>, id: String) -> Rep<()> {
    let a = a.inner().clone();
    ailleurs(move || { let _t = Travail::new(&a)?; a.grande().oublier(a.region(&id)?); Ok(()) }).await
}

#[derive(Deserialize)]
struct Demande { nom: String, zone: Zone, region: Option<String>, theme: String, options: Options }

#[tauri::command]
async fn creer(app: AppHandle, a: Etat_<'_>, demande: Demande) -> Rep<CarteFaite> {
    let a = a.inner().clone();
    ailleurs(move || {
        let _t = Travail::new(&a)?;
        let theme = THEMES.iter().find(|t| t.id == demande.theme).ok_or_else(|| json!({ "message": "Style inconnu." }))?;
        let av = limiter(&app);
        let av = |e: topo_coeur::Etape, p: f64| av(json!({ "etape": e, "titre": e.titre(), "p": p }), p);
        let s = Suivi { annule: &a.annule, av: &av };
        let nom = demande.nom.trim();
        let c = match &demande.region {
            Some(id) => a.grande().creer(nom, a.region(id)?, theme, &demande.options, &s),
            None => fabrique::creer(&a.ressources, &a.travail, nom, &demande.zone, theme, &demande.options, &s),
        }.map_err(dire)?;
        *a.carte.lock().unwrap() = Some(c.clone());
        Ok(c)
    }).await
}

/// Publie l'avancement sans noyer la page : dix messages par seconde au plus.
fn limiter(app: &AppHandle) -> impl Fn(Value, f64) + Sync + '_ {
    let dernier = Mutex::new(None::<std::time::Instant>);
    move |v, p| {
        let mut d = dernier.lock().unwrap();
        if p > 0.0 && p < 1.0 && d.is_some_and(|d| d.elapsed().as_millis() < 100) { return }
        *d = Some(std::time::Instant::now());
        let _ = app.emit("avancement", v);
    }
}

#[tauri::command]
fn annuler(a: Etat_) { a.annule.store(true, Ordering::SeqCst) }

#[tauri::command]
async fn appareil(a: Etat_<'_>) -> Rep<Option<Etat>> {
    let a = a.inner().clone();
    ailleurs(move || a.appareils.etat().map_err(dire)).await
}

/// Échange avec l'appareil, hors du fil de l'interface, en publiant l'avancement.
async fn echange(app: AppHandle, a: Arc<App>, f: impl FnOnce(&App, Av) -> topo_coeur::Res<()> + Send + 'static) -> Rep<()> {
    ailleurs(move || {
        let _t = Travail::new(&a)?;
        let av = limiter(&app);
        f(&a, &|p| av(json!({ "p": p }), p)).map_err(dire)
    }).await
}

#[tauri::command]
async fn envoyer(app: AppHandle, a: Etat_<'_>) -> Rep<()> {
    let c = a.carte.lock().unwrap().clone().ok_or_else(|| json!({ "message": "Aucune carte à envoyer." }))?;
    echange(app, a.inner().clone(), move |a, av| a.appareils.envoyer(&c, &a.annule, av)).await
}

/// La page a déjà demandé confirmation ; le moteur refuse les fonds Garmin quoi qu'il arrive.
#[tauri::command]
async fn supprimer(app: AppHandle, a: Etat_<'_>, cartes: Vec<Carte>) -> Rep<()> {
    echange(app, a.inner().clone(), move |a, av| {
        for (i, c) in cartes.iter().enumerate() { a.appareils.supprimer(c)?; av((i + 1) as f64 / cartes.len() as f64) }
        Ok(())
    }).await
}

/// Choix d'un fichier par la fenêtre de Windows ; `None` si l'utilisateur renonce.
async fn choisir(app: &AppHandle, titre: &str, filtre: Option<(&str, &str)>, enregistrer: Option<&str>) -> Option<PathBuf> {
    let mut d = app.dialog().file().set_title(titre);
    if let Some(w) = app.get_webview_window("main") { d = d.set_parent(&w) }
    if let Ok(t) = app.path().download_dir() { d = d.set_directory(t) }
    if let Some((n, e)) = filtre { d = d.add_filter(n, &[e]) }
    // Prévu pour les essais automatiques : pas de fenêtre à cliquer.
    if let Some(v) = std::env::var_os("TOPO_FICHIER") { return Some(v.into()) }
    if let Some(n) = enregistrer { d = d.set_file_name(n) }
    let e = enregistrer.is_some();
    tauri::async_runtime::spawn_blocking(move || if e { d.blocking_save_file() } else { d.blocking_pick_file() }).await.ok()??.into_path().ok()
}

/// Demande où enregistrer. Le même nom est proposé ; Windows demande lui-même avant de remplacer un fichier du PC.
#[tauri::command]
async fn choisir_copie(app: AppHandle, carte: Carte) -> Rep<Option<PathBuf>> {
    if !modifiable(&carte.fichier) { return Err(dire(texte("nom"))) }
    Ok(choisir(&app, &format!("Où enregistrer la copie de « {} » ?", carte.titre()), Some(("Carte Garmin", "img")), Some(&carte.fichier)).await)
}
#[tauri::command]
async fn sauvegarder(app: AppHandle, a: Etat_<'_>, carte: Carte, vers: PathBuf) -> Rep<()> {
    echange(app, a.inner().clone(), move |a, av| a.appareils.recuperer(&carte, &vers, &a.annule, av)).await
}

#[tauri::command]
async fn choisir_carte(app: AppHandle, polar: bool) -> Rep<Option<Fichier>> {
    let f = if polar { choisir(&app, "Choisis la carte téléchargée depuis Polar Flow", None, None).await } else { choisir(&app, "Choisis une carte Garmin (.img)", Some(("Carte Garmin", "img")), None).await };
    let Some(f) = f else { return Ok(None) };
    let nom = f.file_name().unwrap_or_default().to_string_lossy().into_owned();
    if !polar && !est_une_carte(&f) { return Err(json!({ "message": format!("« {nom} » n'est pas une carte Garmin utilisable.") })) }
    Ok(Some(Fichier { chemin: f, nom }))
}
#[derive(Serialize)]
struct Fichier { chemin: PathBuf, nom: String }

#[tauri::command]
async fn ajouter(app: AppHandle, a: Etat_<'_>, chemin: PathBuf, polar: bool) -> Rep<()> {
    echange(app, a.inner().clone(), move |a, av| {
        if polar { return a.appareils.envoyer_polar(&chemin, &a.annule, av) }
        if !est_une_carte(&chemin) { return Err(texte("nom")) }
        let nom = chemin.file_name().unwrap_or_default().to_string_lossy().into_owned();
        a.appareils.envoyer(&CarteFaite { octets: outils::taille(&chemin), nom: nom.clone(), nom_montre: nom, fichier: chemin }, &a.annule, av)
    }).await
}

#[tauri::command]
async fn chercher(texte: String) -> Rep<Vec<Value>> {
    ailleurs(move || {
        // Photon (OpenStreetMap) : communes, lieux-dits, sommets, cols, refuges.
        let mut q = outils::web().get("https://photon.komoot.io/api/").timeout(std::time::Duration::from_secs(10)).query("q", &texte).query("limit", "6").query("lang", "fr");
        for t in ["place", "natural:peak", "natural:saddle", "natural:volcano", "natural:water", "tourism:alpine_hut", "historic:castle", "leisure:nature_reserve"] { q = q.query("osm_tag", t) }
        let v: Value = q.call().ok().and_then(|r| r.into_string().ok()).and_then(|t| serde_json::from_str(&t).ok()).ok_or_else(|| json!({ "message": "La recherche ne répond pas." }))?;
        Ok(v["features"].as_array().into_iter().flatten().filter_map(|f| {
            let (p, c) = (&f["properties"], f["geometry"]["coordinates"].as_array()?);
            let nom = p["name"].as_str()?;
            let mut ou: Vec<&str> = ["city", "county", "state", "country"].iter().filter_map(|k| p[*k].as_str()).filter(|x| *x != nom).collect();
            ou.dedup();
            Some(json!({ "nom": nom, "detail": ou.join(", "), "lon": c.first()?.as_f64()?, "lat": c.get(1)?.as_f64()? }))
        }).collect())
    }).await
}

#[tauri::command]
fn montrer_fichier(app: AppHandle, a: Etat_) { if let Some(c) = a.carte.lock().unwrap().as_ref() { let _ = app.opener().reveal_item_in_dir(&c.fichier); } }

/// Seulement ces adresses : la page ne peut pas en ouvrir d'autres.
#[tauri::command]
fn ouvrir_site(app: AppHandle, site: &str) {
    let u = match site { "polar" => "https://flow.polar.com/maps", "osm" => "https://www.openstreetmap.org/copyright", "eox" => "https://s2maps.eu", _ => return };
    let _ = app.opener().open_url(u, None::<&str>);
}

#[tauri::command]
fn quitter(app: AppHandle, a: Etat_) { a.annule.store(true, Ordering::SeqCst); app.exit(0) }

fn main() {
    outils::lier_les_enfants();
    let mut contexte = tauri::generate_context!();
    // Essais automatiques seulement : ouvre un port local pour piloter la fenêtre.
    if let Some(port) = std::env::var("TOPO_PORT").ok().and_then(|p| p.parse::<u16>().ok()) {
        contexte.config_mut().app.windows[0].additional_browser_args = Some(format!("--disable-features=msWebOOUI,msPdfOOUI,msSmartScreenProtection --remote-debugging-port={port}"));
    }
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _, _| if let Some(w) = app.get_webview_window("main") { let _ = w.unminimize(); let _ = w.set_focus(); }))
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_opener::init())
        .register_asynchronous_uri_scheme_protocol("tuile", |ctx, q, rep| {
            let cache = ctx.app_handle().state::<Arc<App>>().travail.join("fond");
            let chemin = q.uri().path().to_string();
            tuiles::servir(cache, chemin, move |r| rep.respond(r));
        })
        .setup(|app| {
            // TOPO_RESSOURCES, TOPO_DONNEES, TOPO_VOLUMES : pour les essais, sans toucher aux vraies données ni à un vrai appareil.
            let env = |n: &str| std::env::var_os(n).map(PathBuf::from);
            let ressources = env("TOPO_RESSOURCES").unwrap_or(app.path().resource_dir()?.join("ressources"));
            let travail = env("TOPO_DONNEES").unwrap_or(app.path().local_data_dir()?.join(if cfg!(windows) { "Mapaqui Cartes" } else { "Mapaqui Essai Windows" }));
            std::fs::create_dir_all(&travail)?;
            nettoyer(&travail);
            app.manage(Arc::new(App {
                regions: Region::toutes(&ressources), ressources: sans_prefixe(ressources), travail,
                appareils: Appareils::new(env("TOPO_VOLUMES"), if env("TOPO_VOLUMES").is_some() { Box::new(|| Ok(None)) } else { mtp_du_systeme() }),
                annule: AtomicBool::new(false), occupe: AtomicBool::new(false), carte: Mutex::new(None),
            }));
            Ok(())
        })
        .on_window_event(|w, e| if let tauri::WindowEvent::CloseRequested { api, .. } = e {
            if w.state::<Arc<App>>().occupe.load(Ordering::SeqCst) { api.prevent_close(); let _ = w.emit("fermeture", ()); }
        })
        .invoke_handler(tauri::generate_handler![demarrer, garder_options, region, regions_pretes, etat_region, oublier_region, creer, annuler, appareil, envoyer, supprimer,
            choisir_copie, sauvegarder, choisir_carte, ajouter, chercher, montrer_fichier, ouvrir_site, quitter])
        .run(contexte)
        .expect("la fenêtre n'a pas pu s'ouvrir");
}

/// Java ne comprend pas les chemins « \\?\C:\… » que Windows fournit parfois.
fn sans_prefixe(p: PathBuf) -> PathBuf { p.to_str().and_then(|s| s.strip_prefix(r"\\?\")).filter(|s| !s.starts_with("UNC")).map(PathBuf::from).unwrap_or(p) }

/// Restes d'une fabrication interrompue par un arrêt brutal. L'application est seule à tourner : rien n'est en cours.
fn nettoyer(travail: &Path) {
    for e in std::fs::read_dir(travail).into_iter().flatten().flatten() {
        if e.file_name().to_string_lossy().starts_with("atelier-") { let _ = std::fs::remove_dir_all(e.path()); }
    }
}
