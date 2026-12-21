# Fabrique un faux Edge. <dossier> : où l'installer ; -Disque : le monte comme un vrai lecteur Windows (administrateur).
param([Parameter(Mandatory)][string]$Dossier, [switch]$Disque)
$ErrorActionPreference = 'Stop'
if ($Disque) {
    $vhd = "$Dossier.vhd"
    "create vdisk file=`"$vhd`" maximum=600 type=expandable", "select vdisk file=`"$vhd`"", 'attach vdisk', 'create partition primary', 'format fs=fat32 quick label=GARMIN', 'assign letter=V' |
        Set-Content -Encoding ascii "$env:TEMP\disque.txt"
    diskpart /s "$env:TEMP\disque.txt" | Out-Host
    if ($LASTEXITCODE) { throw 'diskpart' }
    $Dossier = 'V:'
}
New-Item -ItemType Directory -Force "$Dossier\Garmin\Courses", "$Dossier\Garmin\NewFiles" | Out-Null
'<Device><Model><Description>Edge 1040</Description></Model></Device>' | Set-Content -Encoding ascii "$Dossier\Garmin\GarminDevice.xml"
foreach ($f in 'gmapbmap.img', 'D1234567A.img', 'MapEssai.img') { [IO.File]::WriteAllBytes("$Dossier\Garmin\$f", [byte[]]::new(3000)) }
