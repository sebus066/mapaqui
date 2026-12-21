#!/bin/zsh
# Produit Mapaqui-notice.pdf à partir de notice.html (Google Chrome nécessaire).
cd "${0:A:h}"; p=$(mktemp -d)
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --disable-gpu --user-data-dir=$p --no-pdf-header-footer --print-to-pdf="$PWD/Mapaqui-notice.pdf" "file://$PWD/notice.html" 2>/dev/null &
c=$!; for i in {1..40}; do sleep 0.5; kill -0 $c 2>/dev/null || break; done; kill $c 2>/dev/null; sleep 1; rm -rf $p; ls -l Mapaqui-notice.pdf
