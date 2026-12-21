//! Images du fond de carte, demandées par l'application (et non par la page) et gardées un mois sur le PC.
use std::io::Read;
use std::path::PathBuf;
use std::sync::{mpsc, Mutex, OnceLock};
use std::time::Duration;
use tauri::http::Response;

type Tache = Box<dyn FnOnce() + Send>;

/// `/osm/z/x/y`, et ainsi de suite : cartes libres et sans clé, chargées au fil de ce qui est affiché.
fn adresse(chemin: &str) -> Option<(String, String)> {
    let p: Vec<&str> = chemin.trim_matches('/').split('/').collect();
    let [fond, z, x, y] = p[..] else { return None };
    let (z, x, y): (u32, u32, u32) = (z.parse().ok()?, x.parse().ok()?, y.parse().ok()?);
    if z > 19 || x >> z != 0 || y >> z != 0 { return None }
    let u = match fond {
        "osm" => format!("https://tile.openstreetmap.org/{z}/{x}/{y}.png"),
        "topo" => format!("https://tile.opentopomap.org/{z}/{x}/{y}.png"),
        "velo" => format!("https://a.tile-cyclosm.openstreetmap.fr/cyclosm/{z}/{x}/{y}.png"),
        "ign" => format!("https://data.geopf.fr/wmts?SERVICE=WMTS&REQUEST=GetTile&VERSION=1.0.0&LAYER=GEOGRAPHICALGRIDSYSTEMS.PLANIGNV2&STYLE=normal&FORMAT=image/png&TILEMATRIXSET=PM&TILEMATRIX={z}&TILEROW={y}&TILECOL={x}"),
        "hiking" | "cycling" | "mtb" => format!("https://tile.waymarkedtrails.org/{fond}/{z}/{x}/{y}.png"),
        "satellite" => format!("https://tiles.maps.eox.at/wmts/1.0.0/s2cloudless_3857/default/GoogleMapsCompatible/{z}/{y}/{x}.jpg"),
        _ => return None,
    };
    Some((u, format!("{fond}-{z}-{x}-{y}")))
}

pub fn servir(cache: PathBuf, chemin: String, rep: impl FnOnce(Response<Vec<u8>>) + Send + 'static) {
    // Quatre demandes à la fois : raisonnable pour des serveurs offerts à tous.
    static FILE: OnceLock<Mutex<mpsc::Sender<Tache>>> = OnceLock::new();
    let file = FILE.get_or_init(|| {
        let (tx, rx) = mpsc::channel::<Tache>();
        let rx = std::sync::Arc::new(Mutex::new(rx));
        for _ in 0..4 {
            let rx = rx.clone();
            std::thread::spawn(move || loop { let t = rx.lock().unwrap().recv(); match t { Ok(t) => t(), Err(_) => break } });
        }
        Mutex::new(tx)
    });
    let _ = file.lock().unwrap().send(Box::new(move || {
        let d = adresse(&chemin).and_then(|(u, n)| lire(&cache, &u, &n));
        let r = Response::builder().header("Access-Control-Allow-Origin", "*");
        rep(match d {
            Some(d) => r.header("Content-Type", if d.starts_with(b"\x89PNG") { "image/png" } else { "image/jpeg" }).header("Cache-Control", "max-age=86400").body(d),
            None => r.status(404).body(Vec::new()),
        }.unwrap())
    }));
}

fn lire(cache: &std::path::Path, url: &str, nom: &str) -> Option<Vec<u8>> {
    let f = cache.join(nom);
    let age = std::fs::metadata(&f).and_then(|m| m.modified()).ok().and_then(|m| m.elapsed().ok());
    if age.is_some_and(|a| a < Duration::from_secs(30 * 86400)) { if let Ok(d) = std::fs::read(&f) { return Some(d) } }
    let mut d = Vec::new();
    let lu = topo_coeur::outils::web().get(url).timeout(Duration::from_secs(20)).call().ok().is_some_and(|r| r.into_reader().take(4 << 20).read_to_end(&mut d).is_ok());
    if !lu || !(d.starts_with(b"\x89PNG") || d.starts_with(b"\xff\xd8")) { return std::fs::read(&f).ok() } // hors connexion : l'ancienne image vaut mieux que rien
    let _ = std::fs::create_dir_all(cache);
    let _ = std::fs::write(&f, &d);
    Some(d)
}
