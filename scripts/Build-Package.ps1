# Builds the drag-and-drop zip for other players, to attach to a GitHub release. It holds only our files and UE4SS, never game files.
param(
    [Parameter(Mandatory)][string]$Version,
    [string]$OutDir = (Join-Path ([IO.Path]::GetTempPath()) 'SDCoop-package'),
    [string]$Ue4ssZip = 'C:\Modding\SurrounDead\downloads\UE4SS_v4.0.0\UE4SS_v4.0.0.zip'
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$stage = Join-Path $OutDir 'stage'
if (Test-Path $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
$win64 = Join-Path $stage 'SurrounDead\Binaries\Win64'
New-Item -ItemType Directory -Force $win64 | Out-Null
& "$PSScriptRoot\Stage-Files.ps1" -Win64 $win64 -Console 0 -Ue4ssZip $Ue4ssZip
Copy-Item "$repo\package\*" $stage
if (-not (Test-Path "$win64\ue4ss\LICENSE")) { throw 'The UE4SS licence is missing.' }
$zip = Join-Path $OutDir "SDCoop-$Version.zip"
Compress-Archive -Path "$stage\*" -DestinationPath $zip -Force
Remove-Item -LiteralPath $stage -Recurse -Force
"Built $zip"
