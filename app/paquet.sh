#!/bin/zsh
# Fabrique dist/Mapaqui-<version>-Mac.dmg avec l'application, le raccourci Applications et la notice.
set -e
cd "${0:A:h}"; ./construire.sh
V=$(plutil -extract CFBundleShortVersionString raw dist/Mapaqui.app/Contents/Info.plist)
D=$(mktemp -d); cp -R dist/Mapaqui.app $D/; ln -s /Applications $D/Applications; cp ../notice/Mapaqui-notice.pdf "$D/Notice.pdf"
rm -f dist/Mapaqui-$V-Mac.dmg
hdiutil create -quiet -volname Mapaqui -srcfolder $D -fs HFS+ -format UDZO dist/Mapaqui-$V-Mac.dmg
rm -rf $D; ls -l dist/Mapaqui-$V-Mac.dmg; shasum -a 256 dist/Mapaqui-$V-Mac.dmg
