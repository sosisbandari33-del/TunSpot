$ErrorActionPreference = "Stop"

Write-Host ""
Write-Host "==========================================" -ForegroundColor Cyan
Write-Host "   TunSpot - Automated Windows Installer  " -ForegroundColor DarkYellow
Write-Host "==========================================" -ForegroundColor Cyan
Write-Host ""

$repo = "sosisbandari33-del/TunSpot"
$installDir = Join-Path $env:LOCALAPPDATA "Programs\TunSpot"
$tempZip = Join-Path $env:TEMP "TunSpot-Latest-Windows.zip"

Write-Host "[1/5] Checking latest TunSpot release on GitHub..." -ForegroundColor Cyan
$releaseUrl = "https://api.github.com/repos/$repo/releases/latest"
$release = Invoke-RestMethod -Uri $releaseUrl -Headers @{ "User-Agent" = "TunSpot-Installer" }

$winAsset = $release.assets | Where-Object { $_.name -like "*Windows*.zip" } | Select-Object -First 1
if (-not $winAsset) {
    Write-Host "Error: Could not find a Windows ZIP package in release $($release.tag_name)." -ForegroundColor Red
    exit 1
}

Write-Host "      Found version: $($release.tag_name) ($($winAsset.name))" -ForegroundColor Green

Write-Host "[2/5] Downloading $($winAsset.name)..." -ForegroundColor Cyan
Invoke-WebRequest -Uri $winAsset.browser_download_url -OutFile $tempZip -UseBasicParsing

Write-Host "[3/5] Installing to $installDir..." -ForegroundColor Cyan
Get-Process -Name "tunspot" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 400

if (Test-Path $installDir) {
    Remove-Item -Recurse -Force $installDir
}
New-Item -ItemType Directory -Force -Path $installDir | Out-Null
Expand-Archive -Path $tempZip -DestinationPath $installDir -Force
Remove-Item -Force $tempZip -ErrorAction SilentlyContinue

$exePath = Join-Path $installDir "tunspot.exe"
if (-not (Test-Path $exePath)) {
    $foundExe = Get-ChildItem -Path $installDir -Filter "tunspot.exe" -Recurse | Select-Object -First 1
    if ($foundExe) {
        $exePath = $foundExe.FullName
        $installDir = $foundExe.DirectoryName
    }
}

Write-Host "[4/5] Creating Desktop & Start Menu shortcuts and adding 'tunspot' to CMD PATH..." -ForegroundColor Cyan
$wsh = New-Object -ComObject WScript.Shell

$desktopPath = [Environment]::GetFolderPath("Desktop")
$desktopShortcut = $wsh.CreateShortcut((Join-Path $desktopPath "TunSpot.lnk"))
$desktopShortcut.TargetPath = $exePath
$desktopShortcut.WorkingDirectory = $installDir
$desktopShortcut.IconLocation = "$exePath,0"
$desktopShortcut.Description = "TunSpot - Share VPN over Hotspot"
$desktopShortcut.Save()

$startMenuPath = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs"
$startShortcut = $wsh.CreateShortcut((Join-Path $startMenuPath "TunSpot.lnk"))
$startShortcut.TargetPath = $exePath
$startShortcut.WorkingDirectory = $installDir
$startShortcut.IconLocation = "$exePath,0"
$startShortcut.Description = "TunSpot - Share VPN over Hotspot"
$startShortcut.Save()

$userPath = [Environment]::GetEnvironmentVariable("Path", "User")
if (-not $userPath) { $userPath = "" }
if ($userPath -notlike "*$installDir*") {
    $newPath = if ($userPath.EndsWith(";") -or $userPath -eq "") { "$userPath$installDir" } else { "$userPath;$installDir" }
    [Environment]::SetEnvironmentVariable("Path", $newPath, "User")
}

Write-Host "[5/5] Launching TunSpot..." -ForegroundColor Green
Start-Process -FilePath $exePath -WorkingDirectory $installDir

Write-Host ""
Write-Host "TunSpot $($release.tag_name) installed successfully!" -ForegroundColor Green
Write-Host "You can now run 'tunspot' directly from any new CMD window or use the Desktop shortcut." -ForegroundColor Yellow
Write-Host ""
