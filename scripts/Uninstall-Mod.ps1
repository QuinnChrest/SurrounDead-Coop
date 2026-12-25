# Removes only the files Install-Mod.ps1 added to the modding copy.
param([string]$GameDir = 'C:\Modding\SurrounDead\game')
$ErrorActionPreference = 'Stop'
$GameDir = (Resolve-Path -LiteralPath $GameDir).Path
if ($GameDir -match '\\steamapps\\') { throw 'Refusing to touch the Steam folder.' }
if (Get-Process -Name 'SurrounDead*' -ErrorAction SilentlyContinue) { throw 'Close SurrounDead first.' }
$win64 = Join-Path $GameDir 'SurrounDead\Binaries\Win64'
foreach ($n in 'dwmapi.dll', 'ue4ss', 'steam_appid.txt') {
    if (Test-Path "$win64\$n") { Remove-Item -LiteralPath "$win64\$n" -Recurse -Force; "Removed $n" }
}
