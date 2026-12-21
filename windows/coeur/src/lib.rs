//! Moteur de Mapaqui pour Windows : téléchargement, relief, style, fabrication, dialogue avec l'appareil.
//! Même déroulement et mêmes réglages que `app/Sources/TopoCore` (version Mac).
pub mod appareil;
pub mod bibliotheque;
pub mod chemins;
pub mod fabrique;
pub mod fit;
pub mod grande;
pub mod maj;
pub mod options;
pub mod osm;
pub mod outils;
pub mod pbf;
pub mod relief;
pub mod theme;
pub mod trace;
#[cfg(windows)]
pub mod wpd;
pub mod zone;

use std::sync::atomic::{AtomicBool, Ordering};

/// Message destiné à l'utilisateur, ou arrêt qu'il a demandé.
#[derive(Debug, Clone, PartialEq)]
pub enum Souci {
    Message(String),
    Annule,
}
pub type Res<T> = Result<T, Souci>;

impl Souci {
    pub fn new(m: impl Into<String>) -> Self { Souci::Message(m.into()) }
}
impl std::fmt::Display for Souci {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        match self { Souci::Message(m) => f.write_str(m), Souci::Annule => f.write_str("Annulé") }
    }
}
impl From<std::io::Error> for Souci {
    fn from(e: std::io::Error) -> Self { Souci::new(format!("Lecture ou écriture impossible sur le PC : {e}")) }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, serde::Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Etape { Donnees, Decoupe, Relief, Fabrication }
impl Etape {
    pub fn titre(self) -> &'static str {
        match self {
            Etape::Donnees => "Téléchargement de la carte",
            Etape::Decoupe => "Découpage en morceaux",
            Etape::Relief => "Calcul du relief",
            Etape::Fabrication => "Fabrication de la carte",
        }
    }
}

/// Avancement publié, et arrêt demandé.
pub struct Suivi<'a> {
    pub annule: &'a AtomicBool,
    pub av: &'a (dyn Fn(Etape, f64) + Sync),
}
impl Suivi<'_> {
    pub fn verifier(&self) -> Res<()> { if self.annule.load(Ordering::Relaxed) { Err(Souci::Annule) } else { Ok(()) } }
    pub fn dire(&self, e: Etape, p: f64) { (self.av)(e, p.clamp(0.0, 1.0)) }
}

#[derive(Debug, Clone, PartialEq, serde::Serialize)]
pub struct CarteFaite {
    pub fichier: std::path::PathBuf,
    pub nom: String,
    #[serde(rename = "nomMontre")]
    pub nom_montre: String,
    pub octets: u64,
}
