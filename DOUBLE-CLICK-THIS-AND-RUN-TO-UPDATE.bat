@echo off
title Linggango Beyond updater
powershell -NoProfile -ExecutionPolicy Bypass -Command "$env:LB_SELF = '%~f0'; $s = Get-Content -Raw -LiteralPath '%~f0'; $i = $s.IndexOf('#PS' + 'START'); Invoke-Expression $s.Substring($i)"
echo.
pause
exit /b
#PSSTART
# Linggango Beyond updater: installs what the Linggango server needs on top of the CurseForge Linggango pack.
# It only touches what the release's manifest lists: mods it names, folders and files it names, removals it names,
# and one-value config fixes. Everything stays inside your Linggango profile folder.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Manifest = 'https://github.com/dariuskmoore1-ux/linggango-beyond/releases/latest/download/manifest.json'
$ServerPack = 'https://raw.githubusercontent.com/dariuskmoore1-ux/linggango-beyond/main/server-pack.txt'
$UA = @{ 'User-Agent' = 'linggango-beyond-updater'; 'Cache-Control' = 'no-cache'; 'Pragma' = 'no-cache' }
$UpdaterVersion = 7
$Self = $env:LB_SELF
$SafeRoots = @('mods', 'config', 'tacz', 'resourcepacks', 'shaderpacks', 'kubejs', 'defaultconfigs')

function Fail($msg) { Write-Host ''; Write-Host "  PROBLEM: $msg" -ForegroundColor Red }
function SafePath($inst, $rel) {
    $rel = ($rel -replace '/', '\').TrimStart('\')
    if ($rel -match '\.\.' -or [IO.Path]::IsPathRooted($rel)) { throw "Refusing unsafe path: $rel" }
    if ($SafeRoots -notcontains ($rel -split '\\')[0]) { throw "Refusing path outside the allowed folders: $rel" }
    return (Join-Path $inst $rel)
}

function ApplyConfigFixes($inst, $m) {
    foreach ($c in @($m.config_patches)) {
        if (-not $c) { continue }
        $cf = SafePath $inst $c.file
        if (-not (Test-Path $cf)) { continue }
        $txt = [IO.File]::ReadAllText($cf)
        $from = 0; if ($c.section) { $from = $txt.IndexOf($c.section); if ($from -lt 0) { continue } }
        $mm = [Regex]::new('(?m)^(\s*' + [Regex]::Escape($c.key) + '\s*=\s*\[)([^\]]*)\]').Match($txt, $from)
        if ($mm.Success -and $mm.Groups[2].Value -notmatch ('"' + [Regex]::Escape($c.add) + '"')) {
            $inner = $mm.Groups[2].Value.Trim(); $newInner = if ($inner) { $inner + ', "' + $c.add + '"' } else { '"' + $c.add + '"' }
            $txt = $txt.Substring(0, $mm.Index) + $mm.Groups[1].Value + $newInner + ']' + $txt.Substring($mm.Index + $mm.Length)
            [IO.File]::WriteAllText($cf, $txt)
            Write-Host "  Fixed config: $($c.why)" -ForegroundColor Green
        }
    }
}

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
    $running = Get-CimInstance Win32_Process -Filter "Name='javaw.exe' OR Name='java.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match [Regex]::Escape($inst) }
    if ($running) { Fail 'Minecraft is open. Close it, then run this again.'; return }

    # 2b. Their CurseForge pack must match the server's pack version (the server publishes it in server-pack.txt)
    $myPack = $null
    try { $ci = Get-Content (Join-Path $inst 'minecraftinstance.json') -Raw | ConvertFrom-Json; if ("$($ci.installedModpack.installedFile.fileName)" -match '(\d+(\.\d+)+)') { $myPack = $Matches[1] } } catch {}
    if (-not $myPack) { try { $myPack = (Get-Content (Join-Path $inst 'manifest.json') -Raw | ConvertFrom-Json).version } catch {} }
    $srvPack = $null
    try { $srvPack = "$(Invoke-RestMethod -Uri ($ServerPack + '?t=' + [DateTime]::UtcNow.Ticks) -Headers $UA -UseBasicParsing)".Trim() } catch {}
    if ($myPack -match '^\d+(\.\d+)+$' -and $srvPack -match '^\d+(\.\d+)+$') {
        Write-Host "  Linggango pack: yours $myPack    server $srvPack"
        if ([version]$myPack -lt [version]$srvPack) {
            Write-Host ''
            Write-Host "  YOUR LINGGANGO PACK IS OUT OF DATE ($myPack). THE SERVER NEEDS $srvPack." -ForegroundColor Red
            Write-Host '  1. Open CurseForge, go to Linggango and click Update.' -ForegroundColor Red
            Write-Host '  2. Then run this updater again (the pack update can undo some of our fixes, this puts them back).' -ForegroundColor Red
            $cfExe = Join-Path $env:LOCALAPPDATA 'Programs\CurseForge Windows\CurseForge.exe'
            if (Test-Path $cfExe) { Start-Process $cfExe; Write-Host '  (Opening CurseForge for you...)' }
            return
        }
        if ([version]$myPack -gt [version]$srvPack) { Write-Host "  Heads up: your pack is newer than the server's. You may not be able to join until the server updates to $myPack." -ForegroundColor Yellow }
    }
    # 3. Newest version (and a newer updater, if any)
    $m = Invoke-RestMethod -Uri ($Manifest + '?t=' + [DateTime]::UtcNow.Ticks) -Headers $UA -UseBasicParsing
    if ($m.updater_version -and [int]$m.updater_version -gt $UpdaterVersion -and $m.updater_url -and $Self) {
        Write-Host '  Updating the updater itself...'
        $new = Join-Path $env:TEMP 'Update-Linggango.new.bat'
        Invoke-WebRequest -Uri $m.updater_url -OutFile $new -Headers $UA -UseBasicParsing
        if ((Get-FileHash $new -Algorithm SHA256).Hash -ne $m.updater_sha256.ToUpper()) { throw 'Updater download was damaged. Try again.' }
        Copy-Item $new $Self -Force
        Write-Host '  Done. Running the new updater...'; Write-Host ''
        $t = Get-Content -Raw -LiteralPath $Self; Invoke-Expression $t.Substring($t.IndexOf('#PS' + 'START')); return
    }
    $verFile = Join-Path $inst 'linggango-beyond-version.txt'
    $have = if (Test-Path $verFile) { (Get-Content $verFile -Raw).Trim() } else { 'none' }
    Write-Host "  You have: $have    Latest: $($m.version)"
    if ($have -eq $m.version) { ApplyConfigFixes $inst $m; Write-Host ''; Write-Host '  Already up to date. Have fun!' -ForegroundColor Green; return }
    if ($m.notes) { Write-Host "  What's new: $($m.notes)" }
    Write-Host ''

    $shaFile = Join-Path $inst 'linggango-beyond-files.txt'
    $haveSha = @{}; if (Test-Path $shaFile) { Get-Content $shaFile | ForEach-Object { $p = $_ -split '=', 2; if ($p.Count -eq 2) { $haveSha[$p[0]] = $p[1] } } }
    $tmp = Join-Path $env:TEMP ('linggango-beyond-' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
    try {
        # 4. Download what changed and check fingerprints first, so a broken download changes nothing
        $todo = @()
        foreach ($f in @($m.files)) {
            $sha = $f.sha256.ToUpper()
            $current = $false
            if ($f.kind -eq 'mod') { $cur = SafePath $inst ('mods\' + $f.name); $current = (Test-Path $cur) -and ((Get-FileHash $cur -Algorithm SHA256).Hash -eq $sha) }
            elseif ($f.kind -eq 'file') { $cur = SafePath $inst (Join-Path $f.dest $f.name); $current = (Test-Path $cur) -and ((Get-FileHash $cur -Algorithm SHA256).Hash -eq $sha) }
            else { $current = $haveSha[$f.id] -eq $sha }
            if ($current) { Write-Host "  $($f.name): already current"; continue }
            Write-Host "  Downloading $($f.name) ($([math]::Round($f.size / 1MB, 1)) MB)..."
            $out = Join-Path $tmp $f.name
            Invoke-WebRequest -Uri $f.url -OutFile $out -Headers $UA -UseBasicParsing
            if ((Get-FileHash $out -Algorithm SHA256).Hash -ne $sha) { throw "Download of $($f.name) was damaged (fingerprint mismatch). Nothing was changed. Try again." }
            $todo += $f
        }
        # 5. Install
        foreach ($f in $todo) {
            $src = Join-Path $tmp $f.name
            switch ($f.kind) {
                'mod' {
                    $mods = SafePath $inst 'mods'
                    if ($f.replaces) { Get-ChildItem $mods -Filter $f.replaces | Where-Object { $_.Name -ne $f.name } | Remove-Item -Force }
                    Copy-Item $src (Join-Path $mods $f.name) -Force
                    Write-Host "  Installed mods\$($f.name)" -ForegroundColor Green
                }
                'folder' {
                    $dest = SafePath $inst $f.dest; New-Item -ItemType Directory -Force $dest | Out-Null
                    foreach ($c in @($f.clean)) { if ($c) { $cp = Join-Path $dest $c; if (Test-Path $cp) { Remove-Item $cp -Recurse -Force } } }
                    Expand-Archive -LiteralPath $src -DestinationPath $dest -Force
                    Write-Host "  Installed $($f.dest)\ ($($f.why))" -ForegroundColor Green
                }
                'file' {
                    $dest = SafePath $inst $f.dest; New-Item -ItemType Directory -Force $dest | Out-Null
                    Copy-Item $src (Join-Path $dest $f.name) -Force
                    Write-Host "  Installed $($f.dest)\$($f.name)" -ForegroundColor Green
                }
            }
            $haveSha[$f.id] = $f.sha256.ToUpper()
        }
        # 6. Removals (only inside the allowed folders)
        foreach ($r in @($m.removals)) {
            if (-not $r) { continue }
            $p = SafePath $inst $r.path
            Get-ChildItem (Split-Path $p) -Filter (Split-Path $p -Leaf) -ErrorAction SilentlyContinue | ForEach-Object { Remove-Item $_.FullName -Recurse -Force; Write-Host "  Removed $($_.Name) ($($r.why))" -ForegroundColor Green }
        }
        # 7. Config fixes (also re-run when already up to date: a CurseForge pack update can reset these files)
        ApplyConfigFixes $inst $m
        ($haveSha.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) | Set-Content $shaFile
        Set-Content $verFile $m.version
        Write-Host ''
        Write-Host "  Done! You're on version $($m.version). Start Linggango from CurseForge as normal." -ForegroundColor Green
    } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
} catch { Fail $_.Exception.Message }
