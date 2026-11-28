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

Write-Output "=== 2. Fetching comprehensive curated MetaCubeX/meta-rules-dat (sing) binary .srs rule-sets ==="
$base = "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo"
$rulesets = @{
  "geosite-category-ads-all.srs" = "$base/geosite/category-ads-all.srs"
  "geosite-category-ai-!cn.srs"  = "$base/geosite/category-ai-!cn.srs"
  "geosite-openai.srs"           = "$base/geosite/openai.srs"
  "geosite-anthropic.srs"        = "$base/geosite/anthropic.srs"
  "geosite-telegram.srs"         = "$base/geosite/telegram.srs"
  "geoip-telegram.srs"           = "$base/geoip/telegram.srs"
  "geosite-youtube.srs"          = "$base/geosite/youtube.srs"
  "geosite-netflix.srs"          = "$base/geosite/netflix.srs"
  "geosite-disney.srs"           = "$base/geosite/disney.srs"
  "geosite-spotify.srs"          = "$base/geosite/spotify.srs"
  "geosite-tiktok.srs"           = "$base/geosite/tiktok.srs"
  "geosite-github.srs"           = "$base/geosite/github.srs"
  "geosite-google.srs"           = "$base/geosite/google.srs"
  "geosite-microsoft.srs"        = "$base/geosite/microsoft.srs"
  "geosite-apple.srs"            = "$base/geosite/apple.srs"
  "geosite-steam.srs"            = "$base/geosite/steam.srs"
  "geosite-bilibili.srs"         = "$base/geosite/bilibili.srs"
  "geosite-cn.srs"               = "$base/geosite/cn.srs"
  "geoip-cn.srs"                 = "$base/geoip/cn.srs"
  "geosite-geolocation-!cn.srs"  = "$base/geosite/geolocation-!cn.srs"
}

foreach ($kv in $rulesets.GetEnumerator()) {
  $dest = Join-Path $RulesetDir $kv.Key
  if (-not (Test-Path $dest) -or (Get-Item $dest).Length -lt 64) {
    Download-File $kv.Value $dest
  } else {
    Write-Output "Cached: $($kv.Key) ($([math]::Round((Get-Item $dest).Length/1KB, 1)) KB)"
  }
}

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
