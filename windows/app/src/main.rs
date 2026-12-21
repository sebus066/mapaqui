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
use topo_coeur::{appareil::*, bibliotheque::{Bibliotheque, FicheCarte, TraceGardee}, chemins::{self, Chemins}, fabrique, fit, grande::*, maj::{self, MiseAJour}, options::*, outils, theme::THEMES, trace::*, zone::Zone, CarteFaite, Souci, Suivi};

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
    chemins: Chemins,
    /// Arrêt du calcul de tracé en cours ; chaque calcul a le sien.
    calcul: Mutex<Arc<AtomicBool>>,
    /// Parcours de l'appareil, tels que montrés à l'utilisateur. La page ne connaît que leur identifiant.
    traces: Mutex<Vec<TraceMontre>>,
    maj: Mutex<Option<MiseAJour>>,
}
type Etat_<'a> = State<'a, Arc<App>>;
type Rep<T> = Result<T, Value>;

/// La page distingue une annulation d'une erreur.
fn dire(e: Souci) -> Value { match e { Souci::Annule => json!({ "annule": true }), Souci::Message(m) => json!({ "message": m }) } }

impl App {
    fn region(&self, id: &str) -> Rep<&Region> { self.regions.iter().find(|r| r.id == id).ok_or_else(|| json!({ "message": "Région inconnue." })) }
    fn trace(&self, id: &str) -> Rep<TraceMontre> { self.traces.lock().unwrap().iter().find(|t| t.id() == id).cloned().ok_or_else(|| dire(texte("change"))) }
    fn nouveau_calcul(&self) -> Arc<AtomicBool> { let n = Arc::new(AtomicBool::new(false)); *self.calcul.lock().unwrap() = n.clone(); n }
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
    let mut gardees = std::fs::read(a.travail.join("options.json")).ok().and_then(|d| serde_json::from_slice::<Options>(&d).ok()).unwrap_or_default();
    let vu = a.travail.join("points-remarquables");
    if !vu.exists() {
        gardees.completer();
        if let Ok(d) = serde_json::to_vec(&gardees) { let _ = std::fs::write(a.travail.join("options.json"), d); }
        let _ = std::fs::write(vu, "");
    }
    json!({
        "regions": regions, "themes": THEMES, "options": gardees, "surfaceMax": Zone::SURFACE_MAX, "version": env!("CARGO_PKG_VERSION"), "trace": std::fs::read(a.travail.join("trace.json")).ok().and_then(|d| serde_json::from_slice::<Value>(&d).ok()),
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
        FicheCarte::new(nom, demande.region.is_none().then_some(demande.zone), demande.region.clone(), &demande.theme, &demande.options).garder(&c.nom_montre, &a.travail);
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
    echange(app, a.inner().clone(), move |a, av| {
        // Même nom : la nouvelle version remplace l'ancienne.
        if let Some(x) = a.appareils.etat()?.and_then(|e| e.cartes.into_iter().find(|x| x.fichier == c.nom_montre)) { a.appareils.supprimer(&x)? }
        a.appareils.envoyer(&c, &a.annule, av)
    }).await
}

/// Réglages des cartes créées ici, par nom de fichier sur l'appareil.
#[tauri::command]
fn fiches(a: Etat_) -> std::collections::BTreeMap<String, FicheCarte> { FicheCarte::lire(&a.travail) }

/// La page a déjà demandé confirmation ; le moteur refuse les fonds Garmin quoi qu'il arrive.
#[tauri::command]
async fn supprimer(app: AppHandle, a: Etat_<'_>, cartes: Vec<Carte>) -> Rep<()> {
    echange(app, a.inner().clone(), move |a, av| {
        for (i, c) in cartes.iter().enumerate() { a.appareils.supprimer(c)?; av((i + 1) as f64 / cartes.len() as f64) }
        Ok(())
    }).await
}

/// Choix d'un fichier par la fenêtre de Windows ; `None` si l'utilisateur renonce.
async fn choisir(app: &AppHandle, titre: &str, filtre: Option<(&str, &[&str])>, enregistrer: Option<&str>) -> Option<PathBuf> {
    let mut d = app.dialog().file().set_title(titre);
    if let Some(w) = app.get_webview_window("main") { d = d.set_parent(&w) }
    if let Ok(t) = app.path().download_dir() { d = d.set_directory(t) }
    if let Some((n, e)) = filtre { d = d.add_filter(n, e) }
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
    Ok(choisir(&app, &format!("Où enregistrer la copie de « {} » ?", carte.titre()), Some(("Carte Garmin", &["img"])), Some(&carte.fichier)).await)
}
#[tauri::command]
async fn sauvegarder(app: AppHandle, a: Etat_<'_>, carte: Carte, vers: PathBuf) -> Rep<()> {
    echange(app, a.inner().clone(), move |a, av| a.appareils.recuperer(&carte, &vers, &a.annule, av)).await
}

#[tauri::command]
async fn choisir_carte(app: AppHandle, polar: bool) -> Rep<Option<Fichier>> {
    let f = if polar { choisir(&app, "Choisis la carte téléchargée depuis Polar Flow", None, None).await } else { choisir(&app, "Choisis une carte Garmin (.img)", Some(("Carte Garmin", &["img"])), None).await };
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

// Tracés

/// Le tracé en cours, retrouvé au prochain lancement.
#[tauri::command]
fn garder_trace(a: Etat_, etat: Value) { if let Ok(d) = serde_json::to_vec(&etat) { topo_coeur::relief::ecrire_entier(&a.travail.join("trace.json"), &d) } }

#[derive(Deserialize)]
struct Troncon { a: Point, b: Point, activite: Activite, suivre: bool, #[serde(default)] eviter: Vec<Point>,
    /// Le premier point du tracé peut glisser jusqu'au chemin ; les suivants restent où ils sont.
    libre: bool }

/// Relie deux étapes, et donne l'altitude du terrain le long du tronçon.
#[tauri::command]
async fn troncon(a: Etat_<'_>, demande: Troncon) -> Rep<Value> {
    let a = a.inner().clone();
    ailleurs(move || {
        let (d, stop) = (demande, a.nouveau_calcul());
        let (mut p, mut remarque) = (vec![d.a, d.b], None);
        if d.suivre {
            match a.chemins.relier(d.a, d.b, d.activite, &d.eviter, &stop).map_err(dire)? {
                Some(r) => { p = r; if !d.libre && d.a.distance(&p[0]) > 1.0 { p.insert(0, d.a) } }
                None => remarque = Some(if d.activite == Activite::Route { "Aucune route goudronnée ne relie ces deux points : ligne droite à la place." } else { "Aucun chemin ne relie ces deux points : ligne droite à la place." }),
            }
        }
        p = chemins::affiner(&p);
        match chemins::altitudes(&p, Some(&a.travail.join("altitudes")), &stop) {
            Ok(q) => p = q,
            Err(Souci::Annule) => return Err(dire(Souci::Annule)),
            Err(_) => remarque = Some("Le relief ne répond pas : pas d'altitude sur ce tronçon."),
        }
        Ok(json!({ "points": p, "remarque": remarque }))
    }).await
}
#[derive(Deserialize)]
struct DemandeBoucle { depart: Point, km: f64, cap: f64, activite: Activite }

/// Boucle de la longueur voulue depuis le départ, avec l'altitude du terrain.
#[tauri::command]
async fn boucle(a: Etat_<'_>, demande: DemandeBoucle) -> Rep<Value> {
    let a = a.inner().clone();
    ailleurs(move || {
        let (d, stop) = (demande, a.nouveau_calcul());
        let km = d.km.clamp(2.0, d.activite.boucle().1);
        let Some((etapes, troncons)) = a.chemins.boucle(d.depart, km * 1000.0, d.cap, d.activite, &stop).map_err(dire)? else { return Ok(json!({ "etapes": null })) };
        let mut remarque = None;
        let mut t = Vec::new();
        for x in troncons {
            let p = chemins::affiner(&x);
            t.push(match chemins::altitudes(&p, Some(&a.travail.join("altitudes")), &stop) {
                Ok(q) => q,
                Err(Souci::Annule) => return Err(dire(Souci::Annule)),
                Err(_) => { remarque = Some("Le relief ne répond pas : pas d'altitude sur ce tracé."); p }
            });
        }
        Ok(json!({ "etapes": etapes, "troncons": t, "remarque": remarque }))
    }).await
}

// Mes tracés, rangés sur le PC

#[tauri::command]
fn mes_traces(a: Etat_) -> Vec<TraceGardee> { Bibliotheque::dans(&a.travail).liste() }
#[tauri::command]
fn garder_gardee(a: Etat_, trace: TraceGardee) -> Rep<TraceGardee> { let t = trace.completer(); Bibliotheque::dans(&a.travail).garder(&t).map_err(dire)?; Ok(t) }
#[tauri::command]
fn oublier_gardee(a: Etat_, id: String) -> Rep<()> { Bibliotheque::dans(&a.travail).oublier(&id).map_err(dire) }

#[tauri::command]
fn arreter_trace(a: Etat_) { a.calcul.lock().unwrap().store(true, Ordering::SeqCst) }

#[tauri::command]
async fn altitudes(a: Etat_<'_>, points: Vec<Point>) -> Rep<Vec<Point>> {
    let a = a.inner().clone();
    ailleurs(move || { let stop = a.nouveau_calcul(); chemins::altitudes(&points, Some(&a.travail.join("altitudes")), &stop).map_err(dire) }).await
}

#[tauri::command]
async fn importer_trace(app: AppHandle) -> Rep<Option<Value>> {
    let Some(f) = choisir(&app, "Choisis un tracé GPX ou FIT", Some(("Tracé", &["gpx", "fit"])), None).await else { return Ok(None) };
    ailleurs(move || { let (t, autres) = Trace::lire(&f).map_err(dire)?; Ok(Some(json!({ "nom": t.nom, "points": t.points, "autres": autres }))) }).await
}

/// Demande où enregistrer, puis écrit. `genre` : « gpx » ou « fit ».
async fn enregistrer(app: &AppHandle, nom: &str, genre: &str, contenu: Vec<u8>) -> Rep<()> {
    let filtre: (&str, &[&str]) = if genre == "gpx" { ("Tracé GPX", &["gpx"]) } else { ("Parcours Garmin FIT", &["fit"]) };
    let Some(f) = choisir(app, &format!("Où enregistrer « {nom} » ?"), Some(filtre), Some(&format!("{}.{}", fabrique::nom_fichier(nom), filtre.1[0]))).await else { return Ok(()) };
    std::fs::write(f, contenu).map_err(|e| json!({ "message": format!("Le fichier n'a pas pu être enregistré : {e}") }))
}
#[tauri::command]
async fn exporter_trace(app: AppHandle, trace: Trace, activite: Activite, allure: Option<Allure>, genre: String) -> Rep<()> {
    let d = if genre == "gpx" { trace.gpx() } else { fit::ecrire(&trace, activite, allure.unwrap_or(activite.allure())) };
    enregistrer(&app, &trace.nom, &genre, d).await
}
#[tauri::command]
async fn envoyer_trace(app: AppHandle, a: Etat_<'_>, trace: Trace, activite: Activite, allure: Option<Allure>) -> Rep<()> {
    echange(app, a.inner().clone(), move |a, av| a.appareils.envoyer_trace(&fit::ecrire(&trace, activite, allure.unwrap_or(activite.allure())), &format!("{}.fit", fabrique::nom_fichier(&trace.nom)), &a.annule, av)).await
}

/// Relit les parcours de l'appareil. L'avancement part sous le nom « lecture ».
#[tauri::command]
async fn traces(app: AppHandle, a: Etat_<'_>) -> Rep<Vec<TraceMontre>> {
    let a = a.inner().clone();
    ailleurs(move || {
        let l = a.appareils.traces(&|p| { let _ = app.emit("lecture", p); }).map_err(dire)?;
        *a.traces.lock().unwrap() = l.clone();
        Ok(l)
    }).await
}
#[tauri::command]
fn ouvrir_trace(a: Etat_, id: &str) -> Rep<Trace> { a.trace(id)?.trace.ok_or_else(|| json!({ "message": "Ce tracé est illisible." })) }
#[tauri::command]
async fn sauvegarder_trace(app: AppHandle, a: Etat_<'_>, id: String, genre: String) -> Rep<()> {
    let t = a.trace(&id)?;
    let nom = t.nom().to_string();
    let d = if genre == "gpx" { t.trace.map(|t| t.gpx()) } else { t.contenu }.ok_or_else(|| json!({ "message": "Ce tracé est illisible." }))?;
    enregistrer(&app, &nom, &genre, d).await
}
/// La page a déjà demandé confirmation ; le moteur vérifie que le contenu n'a pas changé.
#[tauri::command]
async fn supprimer_traces(app: AppHandle, a: Etat_<'_>, ids: Vec<String>) -> Rep<()> {
    let l = ids.iter().map(|i| a.trace(i)).collect::<Rep<Vec<_>>>()?;
    echange(app, a.inner().clone(), move |a, av| {
        for (i, t) in l.iter().enumerate() { a.appareils.supprimer_trace(t)?; av((i + 1) as f64 / l.len() as f64) }
        Ok(())
    }).await
}
#[tauri::command]
async fn choisir_traces(app: AppHandle) -> Vec<PathBuf> {
    if let Some(v) = std::env::var_os("TOPO_FICHIER") { return vec![v.into()] }
    let mut d = app.dialog().file().set_title("Choisis un ou plusieurs tracés GPX ou FIT").add_filter("Tracé", &["gpx", "fit"]);
    if let Some(w) = app.get_webview_window("main") { d = d.set_parent(&w) }
    if let Ok(t) = app.path().download_dir() { d = d.set_directory(t) }
    tauri::async_runtime::spawn_blocking(move || d.blocking_pick_files()).await.ok().flatten().into_iter().flatten().filter_map(|f| f.into_path().ok()).collect()
}
#[tauri::command]
async fn ajouter_traces(app: AppHandle, a: Etat_<'_>, chemins: Vec<PathBuf>, activite: Activite) -> Rep<()> {
    echange(app, a.inner().clone(), move |a, av| {
        for (i, f) in chemins.iter().enumerate() {
            let (nom, d) = Trace::pour_appareil(f, activite, &a.annule)?;
            a.appareils.envoyer_trace(&d, &format!("{}.fit", fabrique::nom_fichier(&nom)), &a.annule, &|p| av((i as f64 + p) / chemins.len() as f64))?;
        }
        Ok(())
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
    let u = match site { "polar" => "https://flow.polar.com/maps", "osm" => "https://www.openstreetmap.org/copyright", "versions" => "https://github.com/sebus066/mapaqui/releases/latest", "eox" => "https://s2maps.eu", "topo" => "https://opentopomap.org/about", "velo" => "https://www.cyclosm.org",
        "ign" => "https://geoservices.ign.fr", "balises" => "https://waymarkedtrails.org", _ => return };
    let _ = app.opener().open_url(u, None::<&str>);
}

// Mise à jour

#[tauri::command]
async fn chercher_maj(a: Etat_<'_>) -> Rep<Option<MiseAJour>> {
    let a = a.inner().clone();
    ailleurs(move || { let n = maj::chercher(env!("CARGO_PKG_VERSION")).map_err(dire)?; *a.maj.lock().unwrap() = n.clone(); Ok(n) }).await
}
/// Télécharge et contrôle la version trouvée, lance son installateur, puis quitte. L'installateur rouvre l'application.
#[tauri::command]
async fn installer_maj(app: AppHandle, a: Etat_<'_>) -> Rep<()> {
    let a = a.inner().clone();
    ailleurs(move || {
        let _t = Travail::new(&a)?;
        let n = a.maj.lock().unwrap().clone().ok_or_else(|| json!({ "message": "Aucune mise à jour à installer." }))?;
        let av = limiter(&app);
        let f = n.telecharger(&a.travail.join("maj"), &a.annule, &|p| av(json!({ "p": p }), p)).map_err(dire)?;
        maj::installer(&f).map_err(dire)?;
        app.exit(0);
        Ok(())
    }).await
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
            let chemins = Chemins::avec_cache(&travail);
            app.manage(Arc::new(App {
                regions: Region::toutes(&ressources), ressources: sans_prefixe(ressources), travail,
                appareils: Appareils::new(env("TOPO_VOLUMES"), if env("TOPO_VOLUMES").is_some() { Box::new(|| Ok(None)) } else { mtp_du_systeme() }),
                annule: AtomicBool::new(false), occupe: AtomicBool::new(false), carte: Mutex::new(None), chemins, calcul: Default::default(), traces: Default::default(), maj: Default::default(),
            }));
            Ok(())
        })
        .on_window_event(|w, e| if let tauri::WindowEvent::CloseRequested { api, .. } = e {
            if w.state::<Arc<App>>().occupe.load(Ordering::SeqCst) { api.prevent_close(); let _ = w.emit("fermeture", ()); }
        })
        .invoke_handler(tauri::generate_handler![demarrer, garder_options, region, regions_pretes, etat_region, oublier_region, creer, annuler, appareil, envoyer, supprimer,
            choisir_copie, sauvegarder, choisir_carte, ajouter, chercher, montrer_fichier, ouvrir_site, quitter,
            garder_trace, troncon, arreter_trace, altitudes, importer_trace, exporter_trace, envoyer_trace, traces, ouvrir_trace, sauvegarder_trace, supprimer_traces, choisir_traces, ajouter_traces, chercher_maj, installer_maj,
            fiches, boucle, mes_traces, garder_gardee, oublier_gardee])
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
    let _ = std::fs::remove_dir_all(travail.join("maj")); // installateur de la mise à jour précédente
    // Images de fond et altitudes plus revues depuis trois mois.
    for e in ["fond", "altitudes", "chemins-1"].iter().flat_map(|d| std::fs::read_dir(travail.join(d)).into_iter().flatten().flatten()) {
        if e.metadata().and_then(|m| m.modified()).ok().and_then(|m| m.elapsed().ok()).is_some_and(|a| a.as_secs() > 90 * 86400) { let _ = std::fs::remove_file(e.path()); }
    }
}
