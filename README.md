# Topo Montre

Application Mac qui crée des cartes topographiques OpenStreetMap et les copie par USB sur une Garmin Forerunner 965.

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
- `app/Sources/topo-cli` : fabrication en ligne de commande, pour les essais. `TOPO_GARDER=1` conserve les fichiers intermédiaires.

Limites : 600 km² par carte (API OpenStreetMap), macOS 26 ou plus récent, Mac Apple Silicon.

Sources : OpenStreetMap (ODbL), Terrain Tiles (altitudes), mkgmap (GPL), libmtp (LGPL).
