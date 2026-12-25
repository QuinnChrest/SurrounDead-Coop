# Puts UE4SS, our settings and our mod into a Win64 folder. Used by Install-Mod.ps1 and Build-Package.ps1.
param(
    [Parameter(Mandatory)][string]$Win64,
    [int]$Console = 0,
    [string]$Ue4ssZip = 'C:\Modding\SurrounDead\downloads\UE4SS_v4.0.0\UE4SS_v4.0.0.zip'
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$expected = '251ad0d1381a241750e036f5918cbf2b5d7ec58ebc608cb2dd09d459d0c81e45'
if ((Get-FileHash -LiteralPath $Ue4ssZip -Algorithm SHA256).Hash -ne $expected) { throw 'UE4SS zip checksum mismatch.' }
Expand-Archive -LiteralPath $Ue4ssZip -DestinationPath $Win64 -Force

$ini = "$Win64\ue4ss\UE4SS-settings.ini"
$text = Get-Content -LiteralPath $ini -Raw
foreach ($s in @(@('MajorVersion', '5'), @('MinorVersion', '6'), @('ConsoleEnabled', "$Console"))) {
    $rx = '(?m)^' + $s[0] + ' =[^\r\n]*'
    if ([regex]::Matches($text, $rx).Count -ne 1) { throw "Setting $($s[0]) not found exactly once." }
    $text = [regex]::Replace($text, $rx, "$($s[0]) = $($s[1])")
}
Set-Content -LiteralPath $ini -Value $text -NoNewline
Copy-Item "$repo\ue4ss-config\mods.txt" "$Win64\ue4ss\Mods\mods.txt" -Force
Copy-Item "$repo\ue4ss-config\UE4SS_Signatures" "$Win64\ue4ss" -Recurse -Force
# Replace our own mod folder so no stale files are left behind.
$modDst = "$Win64\ue4ss\Mods\SDCoop"
if (Test-Path $modDst) { Remove-Item -LiteralPath $modDst -Recurse -Force }
Copy-Item "$repo\mods\SDCoop" $modDst -Recurse
Set-Content -LiteralPath "$Win64\steam_appid.txt" -Value '1645820' -NoNewline -Encoding ascii
