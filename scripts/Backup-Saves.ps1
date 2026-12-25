# Copies the whole SurrounDead "Saved" folder to a new dated folder and verifies every file.
param([string]$BackupRoot = 'C:\Modding\SurrounDead\save-backups')
$ErrorActionPreference = 'Stop'
if (Get-Process -Name 'SurrounDead*' -ErrorAction SilentlyContinue) { throw 'Close SurrounDead first.' }
$src = Join-Path $env:LOCALAPPDATA 'SurrounDead\Saved'
if (-not (Test-Path "$src\SaveGames")) { throw "No saves found at $src" }
$dst = Join-Path $BackupRoot (Get-Date -Format 'yyyy-MM-dd_HHmmss')
if (Test-Path $dst) { throw "$dst already exists" }
New-Item -ItemType Directory -Force $dst | Out-Null
Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force
$files = Get-ChildItem -LiteralPath $src -Recurse -File -Force
foreach ($f in $files) {
    $copy = "$dst\Saved" + $f.FullName.Substring($src.Length)
    if ((Get-FileHash -LiteralPath $f.FullName).Hash -ne (Get-FileHash -LiteralPath $copy).Hash) { throw "Backup mismatch: $copy" }
}
"Backed up and verified $($files.Count) files to $dst"
