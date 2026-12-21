//! Mise à jour depuis les versions publiées sur GitHub. Mêmes contrôles que `MiseAJour.swift`.
use crate::{outils, Res, Souci};
use sha2::{Digest, Sha256};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};

const SOURCE: &str = "https://api.github.com/repos/sebus066/mapaqui/releases/latest";

#[derive(Debug, Clone, PartialEq, serde::Serialize)]
pub struct MiseAJour {
    pub version: String,
    pub octets: u64,
    #[serde(skip)]
    adresse: String,
    #[serde(skip)]
    empreinte: String,
}

/// `None` si `actuelle` est déjà la dernière version pour Windows. TOPO_MAJ : autre adresse, pour les essais.
pub fn chercher(actuelle: &str) -> Res<Option<MiseAJour>> {
    let u = std::env::var("TOPO_MAJ").unwrap_or(SOURCE.into());
    let r = outils::web().get(&u).set("Accept", "application/vnd.github+json").timeout(std::time::Duration::from_secs(20)).call().map_err(souci)?;
    lire(&r.into_string()?, actuelle)
}

fn souci(e: ureq::Error) -> Souci {
    match e {
        ureq::Error::Status(c, _) => Souci::new(format!("GitHub ne répond pas comme prévu (code {c}). Réessaie plus tard.")),
        _ => Souci::new("GitHub ne répond pas. Vérifie la connexion internet, puis réessaie."),
    }
}

fn lire(d: &str, actuelle: &str) -> Res<Option<MiseAJour>> {
    #[derive(serde::Deserialize)]
    struct Fichier { name: String, size: u64, digest: Option<String>, browser_download_url: String }
    #[derive(serde::Deserialize)]
    struct Publication { tag_name: String, assets: Vec<Fichier> }
    let p: Publication = serde_json::from_str(d).map_err(|_| Souci::new("La réponse de GitHub est illisible. Réessaie plus tard."))?;
    let version = p.tag_name.strip_prefix('v').unwrap_or(&p.tag_name).to_string();
    if !plus_recente(&version, actuelle) { return Ok(None) }
    Ok(p.assets.into_iter().find(|f| f.name.ends_with("-setup.exe")).and_then(|f| {
        // Sans empreinte, rien à contrôler : on ne propose pas.
        let empreinte = f.digest?.strip_prefix("sha256:")?.to_lowercase();
        Some(MiseAJour { version, octets: f.size, adresse: f.browser_download_url, empreinte })
    }))
}

/// 0.10.0 est plus récente que 0.9.1.
fn plus_recente(a: &str, b: &str) -> bool {
    let n = |s: &str| s.split('.').map(|x| x.parse::<u32>().ok()).collect::<Option<Vec<_>>>();
    let (Some(mut x), Some(mut y)) = (n(a), n(b)) else { return false };
    let l = x.len().max(y.len());
    x.resize(l, 0);
    y.resize(l, 0);
    x > y
}

impl MiseAJour {
    /// Télécharge l'installateur dans `dossier` et contrôle son empreinte.
    pub fn telecharger(&self, dossier: &Path, annule: &AtomicBool, av: &dyn Fn(f64)) -> Res<PathBuf> {
        std::fs::create_dir_all(dossier)?;
        let f = dossier.join(format!("Mapaqui-{}-setup.exe", self.version));
        let r = self.recevoir(&f, annule, av);
        if r.is_err() { let _ = std::fs::remove_file(&f); }
        r.map(|_| f)
    }

    fn recevoir(&self, f: &Path, annule: &AtomicBool, av: &dyn Fn(f64)) -> Res<()> {
        let mut flux = outils::web().get(&self.adresse).call().map_err(souci)?.into_reader().take(self.octets + 1);
        let (mut s, mut h, mut tampon, mut lus) = (std::fs::File::create(f)?, Sha256::new(), vec![0; 1 << 16], 0u64);
        loop {
            if annule.load(Ordering::Relaxed) { return Err(Souci::Annule) }
            let n = flux.read(&mut tampon).map_err(|_| Souci::new("Le téléchargement s'est interrompu. Rien n'a été changé : réessaie."))?;
            if n == 0 { break }
            s.write_all(&tampon[..n])?;
            h.update(&tampon[..n]);
            lus += n as u64;
            av(lus as f64 / self.octets.max(1) as f64);
        }
        s.sync_all()?;
        let e: String = h.finalize().iter().map(|o| format!("{o:02x}")).collect();
        if lus != self.octets || e != self.empreinte { return Err(Souci::new("Le fichier téléchargé est abîmé. Rien n'a été changé : réessaie.")) }
        Ok(())
    }
}

/// Lance l'installateur, qui remplace l'application puis la rouvre. L'appelant quitte aussitôt.
#[cfg(windows)]
pub fn installer(f: &Path) -> Res<()> {
    outils::liberer_les_enfants(); // sinon Windows arrêterait l'installateur avec l'application
    std::process::Command::new(f).args(["/P", "/R"]).spawn().map(|_| ()).map_err(|e| Souci::new(format!("La mise à jour ne s'ouvre pas : {e}")))
}
#[cfg(not(windows))]
pub fn installer(_: &Path) -> Res<()> { Err(Souci::new("Cette mise à jour s'installe seulement sous Windows.")) }

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn versions() {
        for (a, b, v) in [("0.5.0", "0.4.1", true), ("0.10.0", "0.9.1", true), ("0.5.0", "0.5.0", false), ("0.4.9", "0.5.0", false), ("1.0", "1.0.0", false), ("0.6-b", "0.5.0", false)] { assert_eq!(plus_recente(a, b), v, "{a} {b}"); }
    }

    #[test]
    fn publication() {
        let j = |e: &str| format!(r#"{{"tag_name":"v0.6.0","assets":[{{"name":"Mapaqui-0.6.0-Mac.dmg","size":1,"digest":"sha256:aa","browser_download_url":"m"}}{e}]}}"#);
        assert_eq!(lire(&j(""), "0.5.0").unwrap(), None); // publiée pour Mac seulement
        let w = |d: &str| j(&format!(r#",{{"name":"Mapaqui-0.6.0-Windows-x64-setup.exe","size":5,"digest":{d},"browser_download_url":"w"}}"#));
        assert_eq!(lire(&w("null"), "0.5.0").unwrap(), None);
        let m = lire(&w("\"sha256:AB\""), "0.5.0").unwrap().unwrap();
        assert_eq!((m.version.as_str(), m.octets, m.adresse.as_str(), m.empreinte.as_str()), ("0.6.0", 5, "w", "ab"));
        assert_eq!(lire(&w("\"sha256:AB\""), "0.6.0").unwrap(), None);
        assert!(lire("<html>", "0.5.0").is_err());
    }

    #[test]
    fn telechargement() {
        let s = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let adresse = format!("http://{}/x", s.local_addr().unwrap());
        std::thread::spawn(move || for c in s.incoming().take(3) {
            let mut c = c.unwrap();
            let _ = c.read(&mut [0; 2048]);
            let _ = c.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 5\r\nConnection: close\r\n\r\nsalut");
        });
        let d = std::env::temp_dir().join(format!("mapaqui-maj-{}", std::process::id()));
        let bon: String = Sha256::digest(b"salut").iter().map(|o| format!("{o:02x}")).collect();
        let m = |e: &str| MiseAJour { version: "9.9.9".into(), octets: 5, adresse: adresse.clone(), empreinte: e.into() };
        let f = m(&bon).telecharger(&d, &AtomicBool::new(false), &|_| {}).unwrap();
        assert_eq!(std::fs::read(&f).unwrap(), b"salut");
        assert!(m("00").telecharger(&d, &AtomicBool::new(false), &|_| {}).is_err());
        assert!(!f.exists(), "un fichier abîmé ne doit pas rester");
        assert_eq!(m(&bon).telecharger(&d, &AtomicBool::new(true), &|_| {}), Err(Souci::Annule));
        std::fs::remove_dir_all(d).unwrap();
    }
}
