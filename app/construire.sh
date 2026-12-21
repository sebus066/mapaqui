#!/bin/zsh
# Construit « Mapaqui.app » dans app/dist, avec tout ce qu'il faut à l'intérieur.
set -e
cd "${0:A:h}"
swift build -c release 2>&1 | { grep -vE '^\[|built for newer' || true }
# TOPO_ESSAI=1 : construit une copie séparée, sans remplacer l'application en service.
N="Mapaqui"; I="fr.local.mapaqui"
[[ -n "$TOPO_ESSAI" ]] && N="Mapaqui Essai" I="fr.local.mapaqui.essai"
A="dist/$N.app/Contents"
rm -rf "dist/$N.app"; mkdir -p $A/MacOS $A/Resources
cp .build/release/Mapaqui .build/release/montre-mtp $A/MacOS/
strip -S -x $A/MacOS/* # sans les chemins de la machine qui compile
cp -R Ressources/ $A/Resources/
cp LICENCES.txt $A/Resources/
cp Donnees/regions.json $A/Resources/
if [[ ! -f .build/icone.icns || icone.png -nt .build/icone.icns ]]; then
  rm -rf .build/icone.iconset; mkdir -p .build/icone.iconset
  for t in 16 32 128 256 512; do
    sips -z $t $t icone.png --out .build/icone.iconset/icon_${t}x$t.png >/dev/null
    sips -z $((t*2)) $((t*2)) icone.png --out .build/icone.iconset/icon_${t}x$t@2x.png >/dev/null
  done
  iconutil -c icns -o .build/icone.icns .build/icone.iconset
fi
cp .build/icone.icns $A/Resources/icone.icns
cat > $A/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$I</string>
<key>CFBundleName</key><string>$N</string>
<key>CFBundleExecutable</key><string>Mapaqui</string>
<key>CFBundleIconFile</key><string>icone</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.5.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleDevelopmentRegion</key><string>fr</string>
<key>CFBundleLocalizations</key><array><string>fr</string></array>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSHumanReadableCopyright</key><string>Données © les contributeurs d'OpenStreetMap (ODbL). Relief : Terrain Tiles. Fabrication : mkgmap (GPL).</string>
</dict></plist>
P
codesign --force --deep -s - "dist/$N.app" 2>&1 | grep -v replacing || true
du -sh "dist/$N.app"
