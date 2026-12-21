#!/bin/zsh
# Rassemble les outils tiers dans app/Ressources (à lancer une fois avant construire.sh).
# Nécessite Homebrew avec : openjdk, libmtp, libusb.
set -e
cd "${0:A:h}"
T=../outils; mkdir -p $T Ressources

recuperer() { # nom version somme
    local z=$T/$1-$2.zip
    [[ -f $z ]] || curl -fL --progress-bar -o $z "https://www.mkgmap.org.uk/download/$1-$2.zip"
    echo "$3  $z" | shasum -a 256 -c - >/dev/null || { echo "Somme de contrôle incorrecte : $z"; exit 1 }
    rm -rf $T/$1 Ressources/$1; mkdir -p $T/$1 Ressources/$1
    unzip -q $z -d $T/$1
    cp $T/$1/$1-$2/$1.jar Ressources/$1/
    cp -R $T/$1/$1-$2/lib Ressources/$1/
    cp $T/$1/$1-$2/LICEN[CS]E*(N) Ressources/$1/ 2>/dev/null || true
}
recuperer mkgmap r4924 b2170799b61a95d4fc258e8e4fb4e21396809e0390789178f94c77109f8e0d84
recuperer splitter r654 87b0ca0e827bef556341f66ec8dd7f48eea2a479d1ff3659caa5d6f0e9a9b68c
rm -rf Ressources/style; cp -R $T/mkgmap/mkgmap-r4924/examples/styles/default Ressources/style

if [[ ! -x Ressources/java/bin/java ]]; then
    "$(brew --prefix openjdk)/bin/jlink" --add-modules java.base,java.desktop,java.logging,java.management,java.xml \
        --strip-debug --no-header-files --no-man-pages --compress zip-6 --output Ressources/java
fi
echo "Ressources prêtes."
