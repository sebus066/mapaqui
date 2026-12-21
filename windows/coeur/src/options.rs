use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;

macro_rules! elements {
    ($($v:ident $id:literal $g:ident $t:literal;)*) => {
        /// Tout ce que l'on peut afficher ou masquer sur la carte.
        #[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
        pub enum Element { $(#[serde(rename = $id)] $v),* }
        impl Element {
            pub const TOUS: &'static [Element] = &[$(Element::$v),*];
            pub fn id(self) -> &'static str { match self { $(Element::$v => $id),* } }
            pub fn titre(self) -> &'static str { match self { $(Element::$v => $t),* } }
            pub fn groupe(self) -> Groupe { match self { $(Element::$v => Groupe::$g),* } }
            pub fn depuis(id: &str) -> Option<Element> { Self::TOUS.iter().copied().find(|e| e.id() == id) }
        }
    };
}
elements! {
    Sentiers "sentiers" Chemins "Sentiers";
    Balises "balises" Chemins "Randonnées balisées (GR, PR…)";
    Cyclables "cyclables" Chemins "Pistes cyclables";
    Veloroutes "veloroutes" Chemins "Itinéraires vélo balisés";
    NomsRues "nomsRues" Chemins "Noms des rues et chemins";
    Nature "nature" Paysage "Forêts, prairies et cultures";
    Ruisseaux "ruisseaux" Paysage "Petits cours d'eau";
    Batiments "batiments" Paysage "Bâtiments";
    Sommets "sommets" Reperes "Sommets et cols";
    Eau "eau" Reperes "Eau potable et sources";
    Abris "abris" Reperes "Refuges et abris";
    Aires "aires" Reperes "Campings et pique-nique";
    Parkings "parkings" Reperes "Parkings";
    Toilettes "toilettes" Reperes "Toilettes";
    Vues "vues" Remarquables "Points de vue";
    Patrimoine "patrimoine" Remarquables "Châteaux, forts et ruines";
    Grottes "grottes" Remarquables "Grottes et gouffres";
    Cascades "cascades" Remarquables "Cascades et sources chaudes";
    Rochers "rochers" Remarquables "Rochers et arches";
    Arbres "arbres" Remarquables "Arbres remarquables";
    Megalithes "megalithes" Remarquables "Mégalithes et sites anciens";
    Chapelles "chapelles" Remarquables "Chapelles et églises";
    Croix "croix" Remarquables "Croix et calvaires";
    Monuments "monuments" Remarquables "Monuments et mémoriaux";
    Moulins "moulins" Remarquables "Moulins, phares, tours et mines";
    Curiosites "curiosites" Remarquables "Musées et curiosités";
    Trains "trains" Infra "Voies ferrées, gares, arrêts de bus";
    Electricite "electricite" Infra "Lignes électriques";
    Clotures "clotures" Infra "Murs, haies et clôtures";
    Limites "limites" Infra "Limites administratives";
    Alimentation "alimentation" Services "Alimentation";
    Restaurants "restaurants" Services "Restaurants et cafés";
    Hebergements "hebergements" Services "Hôtels et gîtes";
    Sante "sante" Services "Pharmacies";
    Velo "velo" Services "Magasins de vélos";
    Carburant "carburant" Services "Stations-service";
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Groupe { Chemins, Paysage, Reperes, Remarquables, Infra, Services }
impl Groupe {
    pub const TOUS: [Groupe; 6] = [Groupe::Chemins, Groupe::Paysage, Groupe::Reperes, Groupe::Remarquables, Groupe::Infra, Groupe::Services];
    pub fn titre(self) -> &'static str {
        match self {
            Groupe::Chemins => "Chemins et itinéraires", Groupe::Paysage => "Paysage", Groupe::Reperes => "Repères utiles", Groupe::Remarquables => "Points remarquables",
            Groupe::Infra => "Lignes et limites", Groupe::Services => "Commerces et services",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Options { pub courbes: bool, pub equidistance: i64, pub affiches: BTreeSet<Element> }
impl Default for Options {
    fn default() -> Self { Options { courbes: true, equidistance: 10, affiches: Options::randonnee() } }
}
impl Options {
    pub fn a(&self, e: Element) -> bool { self.affiches.contains(&e) }
    pub fn essentiel() -> BTreeSet<Element> { use Element::*; [Sentiers, Cyclables, Nature, Sommets, Eau].into() }
    pub fn randonnee() -> BTreeSet<Element> {
        use Element::*;
        let sans = [Veloroutes, Limites, Alimentation, Restaurants, Hebergements, Sante, Velo, Carburant];
        Element::TOUS.iter().copied().filter(|e| !sans.contains(e)).collect()
    }
    pub fn cyclisme() -> BTreeSet<Element> {
        use Element::*;
        [Sentiers, Cyclables, Veloroutes, NomsRues, Nature, Batiments, Sommets, Eau, Aires, Toilettes, Trains, Alimentation, Restaurants, Velo].into()
    }
    /// Des choix enregistrés avant l'arrivée des points remarquables : on les coche si les châteaux l'étaient déjà.
    pub fn completer(&mut self) {
        if self.a(Element::Patrimoine) { self.affiches.extend(Element::TOUS.iter().filter(|e| e.groupe() == Groupe::Remarquables && **e != Element::Vues)) }
    }
    pub fn tout() -> BTreeSet<Element> { Element::TOUS.iter().copied().collect() }
}
#[cfg(test)]
#[test]
fn trente_six() { assert_eq!(Element::TOUS.len(), 36); assert_eq!(Options::randonnee().len(), 28); }
