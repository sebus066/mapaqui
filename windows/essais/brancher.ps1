# Branche la fausse montre (fausse_montre.py) sur cette machine. Pose un pilote USB/IP : à réserver à une machine d'essai jetable.
param([string]$Journal = "$env:TEMP\montre.txt")
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
$usbip = "$env:ProgramFiles\USBip\usbip.exe"
if (-not (Test-Path $usbip)) {
    $f = "$env:TEMP\usbip.exe"
    Invoke-WebRequest -UseBasicParsing 'https://github.com/vadimgrn/usbip-win2/releases/download/v.0.9.8.1/USBip-0.9.8.1-x64.exe' -OutFile $f
    if ((Get-FileHash $f -Algorithm SHA256).Hash -ne '38cad6d4432b52d5bb9409d9ad03b72fdffc4ada4cd3a48fbeca1a2752a8518a') { throw 'Somme de contrôle incorrecte : USBip' }
    $p = Start-Process $f '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$env:TEMP\usbip-pose.txt" -PassThru
    if (-not $p.WaitForExit(240000)) { Get-Content "$env:TEMP\usbip-pose.txt" -Tail 40; throw "L'installation d'USBip ne finit pas" }
    "USBip installé, code $($p.ExitCode)"
}
Start-Process python "`"$PSScriptRoot\fausse_montre.py`" `"$Journal`"" -WindowStyle Hidden
Start-Sleep 3
& $usbip attach -r 127.0.0.1 -b 1-1
if ($LASTEXITCODE) { Get-Content $Journal; throw 'branchement refusé' }
foreach ($i in 1..60) {
    Start-Sleep 2
    $d = Get-PnpDevice -PresentOnly | Where-Object InstanceId -match 'VID_091E'
    if ($d.Status -contains 'OK' -and $d.Class -contains 'WPD') { break }
}
$d | Format-List FriendlyName, Class, Status, Problem, InstanceId, Service
Get-Content $Journal -Tail 30
if ($d.Class -notcontains 'WPD' -or $d.Status -notcontains 'OK') { throw "Windows n'a pas donné son pilote MTP à la fausse montre" }
