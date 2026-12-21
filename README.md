<p align="center"><img src="app/banniere.png" alt="Mapaqui. La carte d'ici, à ton poignet. Cartes topo du monde entier pour montres Garmin et GPS vélo."></p>

<p align="center">
<a href="https://github.com/sebus066/mapaqui/releases/latest"><strong>Télécharger</strong></a> &nbsp;·&nbsp;
<a href="notice/Mapaqui-notice.pdf"><strong>Notice en PDF</strong></a> &nbsp;·&nbsp;
<a href="#appareils"><strong>Appareils</strong></a>
</p>

# Mapaqui

*Mapa* + *aquí* : « la carte d'ici », en catalan.

Application pour Mac et Windows qui crée des cartes topographiques OpenStreetMap, les copie par USB sur une montre ou un GPS Garmin, et gère les cartes et les tracés déjà présents sur l'appareil.

Deux étendues, partout dans le monde : une zone libre (jusqu'à 600 km²), ou un pays ou une région à choisir parmi 547. Les données d'un pays sont téléchargées chez Geofabrik au moment où on le demande, puis gardées sur l'ordinateur. Un téléchargement interrompu reprend là où il s'est arrêté.

Dans les pays qui n'utilisent pas l'alphabet latin, les noms sont affichés en français, sinon en anglais.

Le contenu de la carte se choisit case par case : 36 éléments (sentiers, randonnées et itinéraires vélo balisés, eau, refuges, commerces… et 12 sortes de points remarquables : grottes, cascades, mégalithes, chapelles, points de vue…), plus les courbes de niveau. Quatre sélections toutes faites : Essentiel, Rando, Vélo, Tout. Les choix sont gardés d'une ouverture à l'autre.

## Tracés

Mapaqui crée aussi des tracés : on clique sur la carte, et l'application suit les chemins d'OpenStreetMap, à pied, en vélo de route (goudron et pistes cyclables) ou en VTT (pistes et sentiers d'abord). Elle affiche la distance, le dénivelé, une durée estimée à ton rythme et le profil, avec les pentes en couleur si tu veux. On peut boucler, revenir par le même chemin ou inverser le sens. Elle importe des fichiers GPX et FIT, exporte dans les deux formats, et dépose le parcours FIT sur l'appareil Garmin.

**Boucle automatique** : pose le départ, choisis une longueur, et Mapaqui propose une boucle sur les chemins. « Une autre » en essaie une dans une autre direction. **Mes tracés** les range sur l'ordinateur, avec leur distance, leur montée et leur date.

La fenêtre « Gérer » liste aussi les tracés de l'appareil : les ouvrir, en garder une copie, les supprimer ou en ajouter.

![Une boucle de 10 km proposée automatiquement, avec les pentes en couleur, version Windows](notice/images/boucle.png)

| Les fonds de carte | Les tracés de l'appareil |
| --- | --- |
| ![Menu des fonds : OSM, Topo, Vélo, IGN, Satellite, et itinéraires balisés](notice/images/fonds.png) | ![Liste des tracés, à ouvrir, copier ou supprimer](notice/images/gerer-traces.png) |

Les fonds servent à l'écran, ils ne changent pas la carte envoyée. Le Mac a en plus le Plan d'Apple.

## Cartes

![Une zone libre autour de Saint-Paul-de-Fenouillet](notice/images/zone.png)

| Un pays entier ou une région | Les cartes de l'appareil |
| --- | --- |
| ![La France entière sélectionnée](notice/images/pays.png) | ![Liste des cartes, avec leur date et le bouton Refaire](notice/images/gerer.png) |

Les cartes faites avec Mapaqui gardent leur date et leurs réglages. Après six mois, la date passe en orange : « Refaire » recrée la carte avec les données du jour, puis la remplace sur l'appareil.

*Captures de la version Windows, avec un appareil simulé, sauf la liste des tracés, prise sur Mac.*

## Installer

### Sur Mac

1. Télécharge le fichier `.dmg` depuis la page [Releases](https://github.com/sebus066/mapaqui/releases/latest). Il faut un Mac avec une puce Apple et macOS 26.
2. Glisse Mapaqui dans le dossier Applications et ouvre-le.
3. L'app n'est pas vérifiée par Apple, donc macOS la bloque la première fois. Va dans Réglages Système, Confidentialité et sécurité, puis « Ouvrir quand même ».

### Sur Windows

1. Télécharge le fichier `.exe` depuis la page [Releases](https://github.com/sebus066/mapaqui/releases/latest). Il faut Windows 10 ou 11 en 64 bits.
2. Ouvre-le. L'app n'est pas signée, donc Windows affiche « Windows a protégé votre ordinateur ». Clique sur « Informations complémentaires », puis « Exécuter quand même ».

La version Windows fait la même chose que la version Mac. Elle a été essayée sur des machines Windows de GitHub avec des appareils simulés. Elle n'a encore jamais été essayée sur un vrai PC, ni avec une vraie montre ou un vrai GPS. Le détail est dans [windows/README.md](windows/README.md).

La suite est expliquée pas à pas, pour Mac et Windows, dans la [notice](notice/Mapaqui-notice.pdf).

### Mises à jour

À partir de la version 0.5.0, Mapaqui cherche une nouvelle version à chaque ouverture et demande avant de l'installer. On peut aussi chercher soi-même : dans le menu Mapaqui sur Mac, en bas du panneau sur Windows. Pour une version plus ancienne, il faut installer la nouvelle à la main une fois.

L'application interroge seulement la page des versions de ce projet sur GitHub. Le fichier téléchargé est comparé à l'empreinte publiée par GitHub avant de remplacer quoi que ce soit.

## Appareils

Ce tableau décrit la version Mac. Avec la version Windows, aucun vrai appareil n'a été essayé.

| Appareil | Ce que fait l'application | Vérification |
| --- | --- | --- |
| Garmin Forerunner 965 | Crée, envoie, sauvegarde et supprime des cartes ; envoie, liste et supprime des tracés | Sur une vraie montre : lecture, envoi et suppression des tracés vérifiés ; envoi et suppression des cartes pas encore |
| Autres montres Garmin avec cartes, Edge, GPSMAP, eTrex… reliés en MTP | Pareil | Pas essayé |
| Edge et GPS Garmin montés comme une clé USB | Pareil | Essayé sur de faux appareils seulement |
| Garmin sans cartes | Signale que le modèle ne semble pas les afficher | Pas essayé |
| Polar Vantage V3, Vantage M3, Grit X2, Grit X2 Pro | Envoie une carte officielle téléchargée depuis Polar Flow | Pas essayé |

Les fonds livrés par Garmin sont protégés : l'application refuse de les copier ou de les supprimer.

Les cartes créées ici sont au format Garmin. Le format des cartes Polar n'est pas documenté : l'application ne sait pas en fabriquer.

## Construire

Pour Windows, voir [windows/README.md](windows/README.md). Pour Mac :

Il faut un Mac Apple Silicon, macOS 26 ou plus récent, les outils de développement Apple et Homebrew.

```bash
brew install openjdk libmtp libusb
./app/preparer.sh
./app/construire.sh
```

L'application se trouve ensuite dans `app/dist/Mapaqui.app`. Elle est autonome : Java, mkgmap et la liaison USB sont inclus.

## Organisation

- `app/Sources/TopoCore` : téléchargement, relief, thèmes, fabrication, tracés (GPX, FIT, calcul du chemin), dialogue avec la montre.
- `app/Sources/Mapaqui` : interface SwiftUI.
- `app/Sources/montre-mtp` : programme USB séparé (libmtp). N'écrase jamais un fichier et refuse de toucher aux fonds Garmin.
- `windows` : version Windows (Rust et Tauri), avec son propre [README](windows/README.md).
- `notice` : notice d'utilisation, produite par `notice/construire.sh`.
- `app/logo.swift` : dessine l'icône, le logo et la bannière à partir du relief réel du Canigó.
- `app/paquet.sh` : fabrique le `.dmg` à distribuer. Les mises à jour cherchent dans la dernière version publiée un fichier finissant par `-Mac.dmg` ou `-setup.exe`.
- `app/Donnees` : catalogue mondial et contours simplifiés (Geofabrik), produit par `app/catalogue.swift`.
- `app/Sources/topo-cli` : fabrication en ligne de commande, pour les essais. `TOPO_GARDER=1` conserve les fichiers intermédiaires.
- `TOPO_ESSAI=1 ./app/construire.sh` construit une copie séparée ; `TOPO_VOLUMES=<dossier>` y remplace `/Volumes` par une fausse montre.

Limites : 600 km² par zone libre (API OpenStreetMap), 4 Go par carte, pas de courbes sous le niveau de la mer, macOS 26 ou plus récent sur Mac Apple Silicon, ou Windows 10 ou 11 en 64 bits.

Sources : OpenStreetMap (ODbL), OpenTopoMap (CC-BY-SA), CyclOSM, IGN, Waymarked Trails (CC-BY-SA), Geofabrik, Terrain Tiles (altitudes), mkgmap et splitter (GPL), libmtp (LGPL).
