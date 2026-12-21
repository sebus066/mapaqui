# Rassemble mkgmap, splitter et Java dans windows\ressources (à lancer une fois avant la construction).
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
Set-Location $PSScriptRoot
New-Item -ItemType Directory -Force outils, ressources | Out-Null

function Telecharger($url, $fichier, $somme) {
    if (-not (Test-Path $fichier)) { Invoke-WebRequest -UseBasicParsing $url -OutFile $fichier }
    if ((Get-FileHash $fichier -Algorithm SHA256).Hash -ne $somme) { Remove-Item $fichier; throw "Somme de contrôle incorrecte : $fichier" }
}
function Recuperer($nom, $version, $somme) {
    $z = "outils\$nom-$version.zip"
    Telecharger "https://www.mkgmap.org.uk/download/$nom-$version.zip" $z $somme
    Remove-Item -Recurse -Force "outils\$nom", "ressources\$nom" -ErrorAction Ignore
    Expand-Archive $z "outils\$nom"
    $d = "outils\$nom\$nom-$version"
    New-Item -ItemType Directory "ressources\$nom" | Out-Null
    Copy-Item "$d\$nom.jar" "ressources\$nom\"
    Copy-Item -Recurse "$d\lib" "ressources\$nom\"
    Get-ChildItem $d -File | Where-Object Name -match '^LICEN[CS]E' | Copy-Item -Destination "ressources\$nom\"
}
Recuperer mkgmap r4924 b2170799b61a95d4fc258e8e4fb4e21396809e0390789178f94c77109f8e0d84
Recuperer splitter r654 87b0ca0e827bef556341f66ec8dd7f48eea2a479d1ff3659caa5d6f0e9a9b68c
Remove-Item -Recurse -Force ressources\style -ErrorAction Ignore
Copy-Item -Recurse outils\mkgmap\mkgmap-r4924\examples\styles\default ressources\style
Copy-Item ..\app\Donnees\regions.json, LICENCES.txt ressources\

# Java réduit au nécessaire, à partir d'OpenJDK 25 (Eclipse Temurin).
if (-not (Test-Path ressources\java\bin\java.exe)) {
    $p = (Invoke-RestMethod 'https://api.adoptium.net/v3/assets/latest/25/hotspot?os=windows&architecture=x64&image_type=jdk')[0].binary.package
    Telecharger $p.link "outils\$($p.name)" $p.checksum
    Remove-Item -Recurse -Force outils\jdk, ressources\java -ErrorAction Ignore
    Expand-Archive "outils\$($p.name)" outils\jdk
    $jlink = (Get-ChildItem outils\jdk\*\bin\jlink.exe)[0].FullName
    & $jlink --add-modules 'java.base,java.desktop,java.logging,java.management,java.xml' --strip-debug --no-header-files --no-man-pages --compress zip-6 --output ressources\java
    if ($LASTEXITCODE) { throw 'jlink a échoué' }
}
'Ressources prêtes.'
