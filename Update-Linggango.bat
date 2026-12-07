@echo off
title Linggango Beyond updater
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s = Get-Content -Raw -LiteralPath '%~f0'; $i = $s.IndexOf('#PS' + 'START'); Invoke-Expression $s.Substring($i)"
echo.
pause
exit /b
#PSSTART
# Linggango Beyond updater: installs the extra files the Linggango server needs into your CurseForge Linggango profile.
# Only touches: mods\linggango_holy-*.jar, mods\tacz-forge-*.jar, the tacz folder, and linggango-beyond-version.txt.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Manifest = 'https://github.com/dariuskmoore1-ux/linggango-beyond/releases/latest/download/manifest.json'
$UA = @{ 'User-Agent' = 'linggango-beyond-updater' }

function Fail($msg) { Write-Host ''; Write-Host "  PROBLEM: $msg" -ForegroundColor Red; return }

try {
    Write-Host ''
    Write-Host '  LINGGANGO BEYOND - server files updater' -ForegroundColor Yellow
    Write-Host ''

    # 1. Find the Linggango profile (remembered after the first run)
    $memDir = Join-Path $env:APPDATA 'LinggangoBeyond'; $mem = Join-Path $memDir 'instance.txt'
    $inst = $null
    if (Test-Path $mem) { $inst = (Get-Content $mem -Raw).Trim(); if (-not (Test-Path (Join-Path $inst 'mods'))) { $inst = $null } }
    if (-not $inst) {
        $root = Join-Path $env:USERPROFILE 'curseforge\minecraft\Instances'
        $found = @(Get-ChildItem $root -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*Linggango*' -and (Test-Path (Join-Path $_.FullName 'mods')) })
        if ($found.Count -eq 1) { $inst = $found[0].FullName }
        else {
            Write-Host '  Could not find your Linggango profile automatically.'
            Write-Host '  In CurseForge: right-click Linggango > Open Folder, then pick that folder in the window that opens.'
            Add-Type -AssemblyName System.Windows.Forms
            $d = New-Object System.Windows.Forms.FolderBrowserDialog
            $d.Description = 'Pick your Linggango profile folder (the one that has "mods" in it)'
            if ($d.ShowDialog() -ne 'OK') { Fail 'No folder picked.'; return }
            $inst = $d.SelectedPath
            if (-not (Test-Path (Join-Path $inst 'mods'))) { Fail 'That folder has no "mods" folder in it. Pick the Linggango profile folder.'; return }
        }
        New-Item -ItemType Directory -Force $memDir | Out-Null; Set-Content $mem $inst
    }
    Write-Host "  Profile: $inst"

    # 2. Minecraft must be closed
    $esc = [Regex]::Escape($inst)
    $running = Get-CimInstance Win32_Process -Filter "Name='javaw.exe' OR Name='java.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match $esc }
    if ($running) { Fail 'Minecraft is open. Close it, then run this again.'; return }

    # 3. What is the newest version?
    $m = Invoke-RestMethod -Uri $Manifest -Headers $UA -UseBasicParsing
    $verFile = Join-Path $inst 'linggango-beyond-version.txt'
    $have = if (Test-Path $verFile) { (Get-Content $verFile -Raw).Trim() } else { 'none' }
    Write-Host "  You have: $have    Latest: $($m.version)"
    if ($have -eq $m.version) { Write-Host ''; Write-Host '  Already up to date. Have fun!' -ForegroundColor Green; return }
    if ($m.notes) { Write-Host "  What's new: $($m.notes)" }
    Write-Host ''

    $tmp = Join-Path $env:TEMP ('linggango-beyond-' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
    try {
        # 4. Download everything first and check fingerprints, so a broken download changes nothing
        foreach ($f in $m.files) {
            Write-Host "  Downloading $($f.name) ($([math]::Round($f.size/1MB,1)) MB)..."
            $out = Join-Path $tmp $f.name
            Invoke-WebRequest -Uri $f.url -OutFile $out -Headers $UA -UseBasicParsing
            $h = (Get-FileHash $out -Algorithm SHA256).Hash
            if ($h -ne $f.sha256.ToUpper()) { throw "Download of $($f.name) was damaged (fingerprint mismatch). Nothing was changed. Try again." }
        }
        # 5. Install
        $mods = Join-Path $inst 'mods'
        foreach ($f in $m.files) {
            $src = Join-Path $tmp $f.name
            if ($f.kind -eq 'mod') {
                Get-ChildItem $mods -Filter $f.replaces | Where-Object { $_.Name -ne $f.name } | Remove-Item -Force
                Copy-Item $src (Join-Path $mods $f.name) -Force
                Write-Host "  Installed mods\$($f.name)" -ForegroundColor Green
            } elseif ($f.kind -eq 'tacz') {
                $tz = Join-Path $inst 'tacz'; New-Item -ItemType Directory -Force $tz | Out-Null
                $gp = Join-Path $tz 'tacz_default_gun'; if (Test-Path $gp) { Remove-Item $gp -Recurse -Force }
                Expand-Archive -LiteralPath $src -DestinationPath $tz -Force
                Write-Host "  Installed gun pack (tacz folder)" -ForegroundColor Green
            }
        }
        Set-Content $verFile $m.version
        Write-Host ''
        Write-Host "  Done! You're on version $($m.version). Start Linggango from CurseForge as normal." -ForegroundColor Green
    } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
} catch { Fail $_.Exception.Message }
