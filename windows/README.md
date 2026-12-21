# Mapaqui pour Windows

La version Windows de Mapaqui. Elle crée des cartes topographiques OpenStreetMap avec relief, les copie en USB sur une montre ou un GPS Garmin, et gère les cartes déjà présentes sur l'appareil. Elle propose les mêmes styles, les mêmes 26 éléments à cocher et les mêmes 547 pays et régions que la version Mac.

> **Pas encore essayée sur un vrai PC, ni avec une vraie montre ou un vrai GPS.** Tous les essais ont été faits sur des machines Windows de GitHub, avec des appareils simulés. Voir [Ce qui est vérifié](#ce-qui-est-vérifié).

## Installer

1. Télécharge l'installateur `Mapaqui_0.2.0_x64-setup.exe` : onglet Actions du dépôt, dernière fabrication réussie de la branche `windows`, « Mapaqui-installateur ». Il faut être connecté à GitHub.
2. Ouvre-le. L'application n'est pas signée : Windows affiche « Windows a protégé votre ordinateur ». Clique sur « Informations complémentaires », puis « Exécuter quand même ».
3. L'installation se fait pour ton compte seulement, sans mot de passe administrateur.

Il faut Windows 10 ou 11 en 64 bits. Java et mkgmap sont inclus. Si le composant WebView2 de Microsoft manque, l'installateur le télécharge.

Les données et les cartes sont dans `%LOCALAPPDATA%\Mapaqui Cartes`. Elles restent après une désinstallation : supprime ce dossier pour récupérer la place.

## Protections

- Une carte déjà présente sur l'appareil n'est jamais écrasée.
- Les fonds Garmin d'origine (`gmap*.img`, `D1234567A.img`…) ne sont ni copiés, ni remplacés, ni supprimés.
- Chaque suppression est confirmée, et le fichier est contrôlé une dernière fois (nom et taille) juste avant.
- Un envoi annulé ou interrompu ne laisse pas de carte incomplète quand l'appareil répond encore. Si le câble est arraché, l'appareil peut garder un morceau de fichier : supprime-le avec « Gérer ».

## Ce qui est vérifié

| Vérifié | Comment |
| --- | --- |
| Même carte que sur Mac | Andorre et Chypre, faites par ce moteur sur un Mac à partir des mêmes données : même taille, relief identique. Les écarts restants existent aussi entre deux fabrications de l'app Mac. Andorre se crée aussi sous Windows, mais ce fichier-là n'a pas été comparé |
| Styles et choix d'éléments | 340 fichiers identiques à ceux du Mac |
| Interface | Dans un navigateur, avec un faux moteur |
| Appareil monté comme une clé USB | Protections, envoi, copie et suppression sur un faux Edge (un dossier) ; détection sur un disque virtuel Windows |

| Pas vérifié | |
| --- | --- |
| **Liaison MTP, celle des montres** | **Ne marche pas encore.** Windows reconnaît la fausse montre USB, mais Mapaqui répond « L'appareil est branché mais ne répond pas ». Cause à trouver, dans `coeur/src/wpd.rs` ou dans la fausse montre |
| L'application installée sous Windows | Essai automatique écrit, résultat pas encore relevé |
| Un vrai PC sous Windows 10 ou 11 | Aucun essai |
| Une vraie montre Garmin, un vrai Edge ou GPS | Aucun essai. La vitesse, la place et les réactions d'un vrai appareil peuvent différer |
| L'affichage sur l'appareil d'une carte faite sous Windows | Aucun essai |
| Polar | Aucun essai, même simulé sous Windows |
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

L'installateur est dans `target\release\bundle\nsis`. GitHub fait la même chose à chaque envoi sur la branche `windows` : voir `.github/workflows/windows.yml`.

## Organisation

- `coeur` : le moteur en Rust (téléchargement, relief, styles, fabrication, dialogue avec l'appareil) et `topo-cli`, son outil d'essai.
- `coeur/src/appareil.rs` : toutes les protections. `coeur/src/wpd.rs` : la liaison MTP, par l'API Windows Portable Devices.
- `app` : la fenêtre (Tauri). `ui` : l'interface en HTML, sans autre dépendance que Leaflet.
- `essais/comparer.py` : compare deux cartes, leur relief et leurs styles.
- `essais/fausse_montre.py` et `brancher.ps1` : une fausse montre USB, à réserver à une machine jetable car elle pose un pilote.
- `essais/interface.mjs` et `faux-edge.ps1` : pilotent l'application installée avec un faux Edge.

Le catalogue des pays est repris de `app/Donnees/regions.json`. Les styles et le relief suivent le code Mac : un changement dans `Theme.swift`, `Options.swift` ou `Relief.swift` est à reporter dans `coeur/src`.

Sources et licences : voir [LICENCES.txt](LICENCES.txt). Le fond de carte vient d'OpenStreetMap et d'EOX (satellite), la recherche de lieux de Photon : le texte cherché et la zone affichée leur sont envoyés.
