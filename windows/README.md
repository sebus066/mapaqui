# Mapaqui pour Windows

La version Windows de Mapaqui. Elle crée des cartes topographiques OpenStreetMap avec relief, les copie en USB sur une montre ou un GPS Garmin, et gère les cartes déjà présentes sur l'appareil. Elle dessine aussi des tracés à pied, en vélo de route ou en VTT, les importe, les exporte et gère ceux de l'appareil. Elle propose les mêmes styles, les mêmes 36 éléments à cocher et les mêmes 547 pays et régions que la version Mac. Seul le fond Plan d'Apple n'existe pas sous Windows.

> **Pas encore essayée sur un vrai PC, ni avec une vraie montre ou un vrai GPS.** Tous les essais ont été faits sur des machines Windows de GitHub, avec des appareils simulés. Voir [Ce qui est vérifié](#ce-qui-est-vérifié).

## Installer

1. Télécharge le fichier `Mapaqui-…-Windows-x64-setup.exe` de la [dernière version](https://github.com/sebus066/mapaqui/releases/latest).
2. Ouvre-le. L'application n'est pas signée : Windows affiche « Windows a protégé votre ordinateur ». Clique sur « Informations complémentaires », puis « Exécuter quand même ».
3. L'installation se fait pour ton compte seulement, sans mot de passe administrateur.

Il faut Windows 10 ou 11 en 64 bits. Java et mkgmap sont inclus. Si le composant WebView2 de Microsoft manque, l'installateur le télécharge.

Les données et les cartes sont dans `%LOCALAPPDATA%\Mapaqui Cartes`. Elles restent après une désinstallation : supprime ce dossier pour récupérer la place.

## Mises à jour

À l'ouverture, l'application cherche une version plus récente sur GitHub et demande avant de l'installer. Elle contrôle l'empreinte du fichier, lance l'installateur, se ferme puis se rouvre. Le bouton « Rechercher les mises à jour » est en bas du panneau.

## Protections

- Une carte déjà présente sur l'appareil n'est jamais écrasée.
- Les fonds Garmin d'origine (`gmap*.img`, `D1234567A.img`…) ne sont ni copiés, ni remplacés, ni supprimés.
- Chaque suppression est confirmée, et le fichier est contrôlé une dernière fois juste avant : nom et taille pour une carte, contenu entier pour un tracé.
- Un envoi annulé ou interrompu ne laisse pas de carte incomplète quand l'appareil répond encore. Si le câble est arraché, l'appareil peut garder un morceau de fichier : supprime-le avec « Gérer ».

## Ce qui est vérifié

| Vérifié | Comment |
| --- | --- |
| Même carte que sur Mac | Andorre faite sous Windows et sur Mac à partir des mêmes données : même taille, relief identique. Pareil pour Chypre, avec ce moteur sur Mac. Les petits écarts restants existent aussi entre deux fabrications de l'app Mac |
| Styles et choix d'éléments | 340 fichiers identiques à ceux du Mac |
| Tracés et fonds de carte | Fenêtre ouverte sur Mac avec un faux Edge : dessin, modification, export, import, envoi, liste, suppression, tous les fonds. Le même départ et la même arrivée, à pied, donnent le même tracé que l'app Mac. Sous Windows : un tracé en ligne droite dessiné, envoyé au faux Edge, retrouvé puis supprimé. Le calcul d'un chemin, l'import et l'export n'y ont pas été essayés |
| Boucle, rythme, pentes, Mes tracés, Refaire | Boucle automatique calculée par ce moteur : même résultat que l'app Mac au même départ (9,95 km pour 10 demandés). Fenêtre ouverte avec un faux moteur : boucle proposée puis une autre, rythme changé, pentes en couleur, tracé rangé, rouvert, supprimé, cartes datées. Sous Windows : rythme, pentes et Mes tracés sur un tracé en ligne droite, puis une carte refaite et remplacée sur le faux Edge |
| Application installée | Installée, ouverte, pilotée automatiquement puis désinstallée sur Windows Server : création, annulation, envoi, copie, suppression, choix d'un pays, recherche |
| Mise à jour | L'application installée trouve une fausse version plus récente, la télécharge, se fait remplacer et se rouvre |
| Appareil monté comme une clé USB | Faux Edge sur un disque virtuel |
| Liaison MTP, celle des montres | Fausse Forerunner 965 en USB, avec le vrai pilote de Windows : envoi, copie, suppression, arrêt en plein envoi, fonds Garmin refusés. Essai fait avec l'outil en ligne de commande, qui partage son code avec l'application |

| Pas vérifié | |
| --- | --- |
| Un vrai PC sous Windows 10 ou 11 | Aucun essai |
| Une vraie montre Garmin, un vrai Edge ou GPS | Aucun essai. La vitesse, la place et les réactions d'un vrai appareil peuvent différer |
| L'affichage sur l'appareil d'une carte faite sous Windows | Aucun essai |
| Polar | Aucun essai avec Windows |
| Un très grand pays, comme la France entière | Pas essayé avec ce moteur |
| Les fenêtres « Ouvrir » et « Enregistrer » de Windows | Remplacées par un fichier fixe pendant les essais |

Pour un premier essai avec un vrai appareil : commence par le brancher et regarder si « Gérer » affiche bien ses cartes. Lire ne modifie rien.

## Construire

Sur un PC avec Rust, Node.js et les outils C++ de Visual Studio :

```powershell
cd windows
.\preparer.ps1
npx @tauri-apps/cli@2 build
```

L'installateur est dans `target\release\bundle\nsis`. GitHub fait la même chose à chaque changement de ce dossier : voir `.github/workflows/windows.yml`.

## Organisation

- `coeur` : le moteur en Rust (téléchargement, relief, styles, fabrication, dialogue avec l'appareil) et `topo-cli`, son outil d'essai.
- `coeur/src/appareil.rs` : toutes les protections. `coeur/src/wpd.rs` : la liaison MTP, par l'API Windows Portable Devices.
- `app` : la fenêtre (Tauri). `ui` : l'interface en HTML, sans autre dépendance que Leaflet.
- `coeur/src/chemins.rs`, `trace.rs` et `fit.rs` : les itinéraires, les tracés et le format des parcours Garmin. `ui/trace.js` : leur écran.
- `essais/comparer.py` : compare deux cartes, leur relief et leurs styles.
- `essais/fausse_montre.py` et `brancher.ps1` : une fausse montre USB, à réserver à une machine jetable car elle pose un pilote.
- `essais/maj.mjs` : fait une vraie mise à jour de l'application installée, vers une fausse version 9.9.9.
- `essais/interface.mjs` et `faux-edge.ps1` : pilotent l'application installée avec un faux Edge.

Le catalogue des pays est repris de `app/Donnees/regions.json`. Les styles et le relief suivent le code Mac : un changement dans `Theme.swift`, `Options.swift`, `Relief.swift`, `Chemins.swift`, `Trace.swift` ou `FIT.swift` est à reporter dans `coeur/src`.

Sources et licences : voir [LICENCES.txt](LICENCES.txt). Les fonds viennent d'OpenStreetMap, OpenTopoMap, CyclOSM, de l'IGN et d'EOX (satellite), les itinéraires balisés de Waymarked Trails, les chemins des tracés d'Overpass et la recherche de lieux de Photon : le texte cherché et la zone affichée leur sont envoyés.
