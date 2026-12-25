# Installs UE4SS and our settings into the modding COPY of the game. Never the Steam folder.
param([string]$GameDir = 'C:\Modding\SurrounDead\game')
$ErrorActionPreference = 'Stop'
$GameDir = (Resolve-Path -LiteralPath $GameDir).Path
if ($GameDir -match '\\steamapps\\') { throw 'Refusing to install into the Steam folder.' }
$win64 = Join-Path $GameDir 'SurrounDead\Binaries\Win64'
if (-not (Test-Path "$win64\SurrounDead-Win64-Shipping.exe")) { throw "Game not found in $GameDir" }
if (Get-Process -Name 'SurrounDead*' -ErrorAction SilentlyContinue) { throw 'Close SurrounDead first.' }
if (-not (Get-ChildItem 'C:\Modding\SurrounDead\save-backups' -Directory -ErrorAction SilentlyContinue)) { throw 'Run Backup-Saves.ps1 first.' }
& "$PSScriptRoot\Stage-Files.ps1" -Win64 $win64 -Console 1
"Installed into $win64"
