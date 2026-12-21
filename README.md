# Topo Montre

Application Mac qui crée des cartes topographiques OpenStreetMap et les copie par USB sur une montre Garmin.

Trois étendues : une zone libre (jusqu'à 600 km²), une des 22 anciennes régions, ou la France entière. Les régions et la France sont téléchargées chez Geofabrik puis gardées sur le Mac. Le téléchargement de la France dépasse 5 Go et reprend là où il s'est arrêté.

## Montres

| Appareil | Ce que fait l'application | Vérification |
| --- | --- | --- |
| Garmin Forerunner 965 | Crée et envoie la carte | Détection vérifiée sur une vraie montre, envoi pas encore |
| Autres Garmin avec cartes, reliées en MTP | Crée et envoie la carte | Pas essayé |
| Garmin montées comme une clé USB | Crée et envoie la carte | Essayé sur un faux appareil seulement |
| Garmin sans cartes | Signale que le modèle ne semble pas les afficher | Pas essayé |
| Polar Vantage V3, Vantage M3, Grit X2, Grit X2 Pro | Envoie une carte officielle téléchargée depuis Polar Flow | Pas essayé |

Les cartes créées ici sont au format Garmin. Le format des cartes Polar n'est pas documenté : l'application ne sait pas en fabriquer.

## Construire

Il faut un Mac Apple Silicon, macOS 26 ou plus récent, les outils de développement Apple et Homebrew.

```bash
brew install openjdk libmtp libusb
./app/preparer.sh
./app/construire.sh
```

L'application se trouve ensuite dans `app/dist/Topo Montre.app`. Elle est autonome : Java, mkgmap et la liaison USB sont inclus.

## Organisation

- `app/Sources/TopoCore` : téléchargement, relief, thèmes, fabrication, dialogue avec la montre.
- `app/Sources/TopoMontre` : interface SwiftUI.
- `app/Sources/montre-mtp` : programme USB séparé (libmtp). N'écrase jamais un fichier et ne supprime que les `TM_*.img`.
- `app/Donnees` : régions et contours simplifiés (Geofabrik).
- `app/Sources/topo-cli` : fabrication en ligne de commande, pour les essais. `TOPO_GARDER=1` conserve les fichiers intermédiaires.

Limites : 600 km² par zone libre (API OpenStreetMap), 4 Go par carte, macOS 26 ou plus récent, Mac Apple Silicon.

Sources : OpenStreetMap (ODbL), Geofabrik, Terrain Tiles (altitudes), mkgmap et splitter (GPL), libmtp (LGPL).
