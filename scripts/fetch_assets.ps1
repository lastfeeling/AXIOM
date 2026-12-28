param(
  [string]$SingBoxVersion = "1.14.6",
  [string]$LibboxAarUrl = ""
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$ToolsDir = Join-Path $RepoRoot "tools\sing-box"
$RulesetDir = Join-Path $RepoRoot "assets\rulesets"
$AndroidLibsDir = Join-Path $RepoRoot "android\app\libs"
$ManifestPath = Join-Path $PSScriptRoot "rulesets_manifest.txt"

New-Item -ItemType Directory -Force -Path $ToolsDir, $RulesetDir, $AndroidLibsDir | Out-Null

$proxyReg = Get-ItemProperty "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -ErrorAction SilentlyContinue
$proxyArgs = @()
if ($proxyReg -and $proxyReg.ProxyEnable -eq 1 -and $proxyReg.ProxyServer) {
  $ps = $proxyReg.ProxyServer
  if ($ps -notmatch "^https?://") { $ps = "http://$ps" }
  $proxyArgs = @("-x", $ps)
  Write-Output "Using system proxy: $ps"
}

function Download-File([string]$Url, [string]$Dest) {
  Write-Output "Downloading $Url -> $Dest"
  & curl.exe -fL --retry 6 --retry-delay 2 --retry-all-errors --connect-timeout 15 @proxyArgs -o $Dest $Url
  if ($LASTEXITCODE -ne 0) {
    throw "Download failed: $Url"
  }
}

Write-Output "=== 1. Checking sing-box v$SingBoxVersion (Windows amd64) ==="
$winExe = Join-Path $ToolsDir "sing-box.exe"
if (-not (Test-Path $winExe)) {
  $zipName = "sing-box-$SingBoxVersion-windows-amd64.zip"
  $zipUrl = "https://github.com/SagerNet/sing-box/releases/download/v$SingBoxVersion/$zipName"
  $tmpZip = Join-Path $ToolsDir $zipName
  Download-File $zipUrl $tmpZip
  $tmpExtract = Join-Path $ToolsDir "_extract"
  if (Test-Path $tmpExtract) { Remove-Item -Recurse -Force $tmpExtract }
  Expand-Archive -Path $tmpZip -DestinationPath $tmpExtract -Force
  $foundExe = Get-ChildItem -Path $tmpExtract -Recurse -Filter "sing-box.exe" | Select-Object -First 1
  if (-not $foundExe) { throw "sing-box.exe not found in archive" }
  Move-Item -Force $foundExe.FullName $winExe
  Remove-Item -Recurse -Force $tmpExtract, $tmpZip
}
& $winExe version

Write-Output "=== 2. Fetching comprehensive MetaCubeX/meta-rules-dat (sing) binary .srs rule-sets ==="
$base = "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo"
$entries = Get-Content $ManifestPath | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith("#") }
Write-Output "Manifest entries: $($entries.Count)"

$downloaded = 0
$cached = 0
foreach ($entry in $entries) {
  $parts = $entry -split '/', 2
  $geoType = $parts[0]
  $name = $parts[1]
  $fileName = "$geoType-$name.srs"
  $url = "$base/$geoType/$name.srs"
  $dest = Join-Path $RulesetDir $fileName
  if (-not (Test-Path $dest) -or (Get-Item $dest).Length -lt 32) {
    Download-File $url $dest
    $downloaded++
  } else {
    $cached++
  }
}
Write-Output "Rulesets ready: $downloaded downloaded, $cached cached ($($entries.Count) total)"

Write-Output "=== 3. Checking Android libbox.aar ==="
$aarPath = Join-Path $AndroidLibsDir "libbox.aar"
if ($LibboxAarUrl -ne "") {
  Download-File $LibboxAarUrl $aarPath
} elseif (Test-Path $aarPath) {
  Write-Output "Found android/app/libs/libbox.aar ($([math]::Round((Get-Item $aarPath).Length/1MB, 2)) MB)"
} else {
  Write-Output "NOTE: android/app/libs/libbox.aar missing. Build via .github/workflows/build-libbox.yml."
}
Write-Output "=== Asset fetch complete ==="
