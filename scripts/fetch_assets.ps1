param(
  [string]$SingBoxVersion = "1.14.6",
  [string]$LibboxAarUrl = ""
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$ToolsDir = Join-Path $RepoRoot "tools\sing-box"
$RulesetDir = Join-Path $RepoRoot "assets\rulesets"
$AndroidLibsDir = Join-Path $RepoRoot "android\app\libs"

New-Item -ItemType Directory -Force -Path $ToolsDir, $RulesetDir, $AndroidLibsDir | Out-Null

# Detect Windows system proxy for curl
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
  & curl.exe -fL --retry 3 @proxyArgs -o $Dest $Url
  if ($LASTEXITCODE -ne 0) {
    throw "Download failed: $Url"
  }
}

Write-Output "=== 1. Fetching sing-box v$SingBoxVersion (Windows amd64 for desktop & config validation) ==="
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

Write-Output "=== 2. Fetching official SagerNet binary .srs rule-sets ==="
$rulesets = @{
  "geosite-cn.srs"               = "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs"
  "geosite-geolocation-!cn.srs"  = "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-geolocation-!cn.srs"
  "geosite-category-ads-all.srs" = "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ads-all.srs"
  "geoip-cn.srs"                 = "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs"
}
foreach ($kv in $rulesets.GetEnumerator()) {
  $dest = Join-Path $RulesetDir $kv.Key
  if (-not (Test-Path $dest) -or (Get-Item $dest).Length -lt 100) {
    Download-File $kv.Value $dest
  } else {
    Write-Output "Cached ruleset: $($kv.Key)"
  }
}

Write-Output "=== 3. Checking Android libbox.aar ==="
$aarPath = Join-Path $AndroidLibsDir "libbox.aar"
if ($LibboxAarUrl -ne "") {
  Download-File $LibboxAarUrl $aarPath
  Write-Output "Installed libbox.aar from custom URL."
} elseif (Test-Path $aarPath) {
  Write-Output "Found existing android/app/libs/libbox.aar ($([math]::Round((Get-Item $aarPath).Length/1MB, 2)) MB)"
} else {
  Write-Output "NOTE: android/app/libs/libbox.aar not yet present."
  Write-Output "Trigger GitHub Actions workflow '.github/workflows/build-libbox.yml' (or pass -LibboxAarUrl) to bundle real Android libbox.aar."
}

Write-Output "=== Done fetching assets ==="
