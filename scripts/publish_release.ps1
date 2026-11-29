param(
    [Parameter(Mandatory = $true)]
    [string]$Version,
    [int]$BuildNumber = 0
)

$ErrorActionPreference = "Stop"
$cleanVer = $Version.TrimStart('v')
$tag = "v$cleanVer"

$pubspecPath = Join-Path $PSScriptRoot "..\pubspec.yaml"
$content = Get-Content $pubspecPath -Raw
if ($BuildNumber -le 0) {
    if ($content -match 'version:\s*[^\+]+\+(\d+)') {
        $BuildNumber = ([int]$Matches[1]) + 1
    } else {
        $BuildNumber = 2005
    }
}

$updated = $content -replace 'version:\s*\S+', "version: $cleanVer+$BuildNumber"
[System.IO.File]::WriteAllText($pubspecPath, $updated, [System.Text.UTF8Encoding]::new($false))

git add pubspec.yaml
git commit -m "chore(release): bump version to $tag ($cleanVer+$BuildNumber)"
git tag -a $tag -m "Release AXIOM $tag"
git push origin main
git push origin $tag

Write-Host "Pushed $tag! GitHub Actions (.github/workflows/release.yml) is now building Android APKs + Windows Setup/Portable and publishing GitHub Release $tag."
