<p align="center"><img src="app/icone.png" width="200" alt="Logo de Mapaqui : une montre avec une carte aux courbes dorées et un repère rouge"></p>

<h1 align="center">Mapaqui</h1>

<p align="center"><strong>« La carte d'ici », en catalan.</strong><br>
Des cartes du monde entier pour ta montre Garmin et ton GPS vélo.</p>

Application Mac qui crée des cartes topographiques OpenStreetMap, les copie par USB sur une montre ou un GPS Garmin, et gère les cartes déjà présentes sur l'appareil.

Deux étendues, partout dans le monde : une zone libre (jusqu'à 600 km²), ou un pays ou une région à choisir parmi 547. Les données d'un pays sont téléchargées chez Geofabrik au moment où on le demande, puis gardées sur le Mac. Un téléchargement interrompu reprend là où il s'est arrêté.

Dans les pays qui n'utilisent pas l'alphabet latin, les noms sont affichés en français, sinon en anglais.

Le contenu de la carte se choisit case par case : 26 éléments (sentiers, randonnées et itinéraires vélo balisés, noms des rues, bâtiments, eau, refuges, commerces…), plus les courbes de niveau. Quatre sélections toutes faites : Essentiel, Rando, Vélo, Tout. Les choix sont gardés d'une ouverture à l'autre.

## Appareils

| Appareil | Ce que fait l'application | Vérification |
| --- | --- | --- |
| Garmin Forerunner 965 | Crée, envoie, sauvegarde et supprime des cartes | Lecture vérifiée sur une vraie montre ; envoi, sauvegarde et suppression pas encore |
| Autres montres Garmin avec cartes, Edge, GPSMAP, eTrex… reliés en MTP | Pareil | Pas essayé |
| Edge et GPS Garmin montés comme une clé USB | Pareil | Essayé sur de faux appareils seulement |
| Garmin sans cartes | Signale que le modèle ne semble pas les afficher | Pas essayé |
| Polar Vantage V3, Vantage M3, Grit X2, Grit X2 Pro | Envoie une carte officielle téléchargée depuis Polar Flow | Pas essayé |

Les fonds livrés par Garmin sont protégés : l'application refuse de les copier ou de les supprimer.

Les cartes créées ici sont au format Garmin. Le format des cartes Polar n'est pas documenté : l'application ne sait pas en fabriquer.

## Construire

Il faut un Mac Apple Silicon, macOS 26 ou plus récent, les outils de développement Apple et Homebrew.

```bash
brew install openjdk libmtp libusb
./app/preparer.sh
./app/construire.sh
```

L'application se trouve ensuite dans `app/dist/Mapaqui.app`. Elle est autonome : Java, mkgmap et la liaison USB sont inclus.

## Organisation

- `app/Sources/TopoCore` : téléchargement, relief, thèmes, fabrication, dialogue avec la montre.
- `app/Sources/Mapaqui` : interface SwiftUI.
- `app/Sources/montre-mtp` : programme USB séparé (libmtp). N'écrase jamais un fichier et refuse de toucher aux fonds Garmin.
- `app/Donnees` : catalogue mondial et contours simplifiés (Geofabrik), produit par `app/catalogue.swift`.
- `app/Sources/topo-cli` : fabrication en ligne de commande, pour les essais. `TOPO_GARDER=1` conserve les fichiers intermédiaires.
- `TOPO_ESSAI=1 ./app/construire.sh` construit une copie séparée ; `TOPO_VOLUMES=<dossier>` y remplace `/Volumes` par une fausse montre.

Limites : 600 km² par zone libre (API OpenStreetMap), 4 Go par carte, pas de courbes sous le niveau de la mer, macOS 26 ou plus récent, Mac Apple Silicon.

Sources : OpenStreetMap (ODbL), Geofabrik, Terrain Tiles (altitudes), mkgmap et splitter (GPL), libmtp (LGPL).
