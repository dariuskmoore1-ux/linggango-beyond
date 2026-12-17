@echo off
title Linggango Beyond updater
powershell -NoProfile -ExecutionPolicy Bypass -Command "$env:LB_SELF = '%~f0'; $s = Get-Content -Raw -LiteralPath '%~f0'; $i = $s.IndexOf('#PS' + 'START'); Invoke-Expression $s.Substring($i)"
echo.
pause
exit /b
#PSSTART
# Linggango Beyond updater: installs what our servers need on top of the official CurseForge packs
# (Linggango, All the Mods 9 Expert). The pack itself always comes from CurseForge.
# It only touches what the release's manifest lists: mods it names, folders and files it names, removals it names,
# and one-value config fixes. Everything stays inside that pack's profile folder.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$RelBase = 'https://github.com/dariuskmoore1-ux/linggango-beyond/releases/latest/download/'
$RawBase = 'https://raw.githubusercontent.com/dariuskmoore1-ux/linggango-beyond/main/'
# One row per pack this updater can look after. addon/file = the pack's official CurseForge ids (used only to
# ask the CurseForge app to install the pack the first time).
$Packs = @(
    @{ key = 'linggango'; title = 'Linggango'; match = '*Linggango*'; manifest = 'manifest.json'; serverpack = 'server-pack.txt'; addon = 1343057; mem = 'instance.txt' },
    @{ key = 'atm9e'; title = 'All the Mods 9 Expert'; match = '*All the Mods 9 Expert*'; manifest = 'manifest-atm9e.json'; serverpack = 'server-pack-atm9e.txt'; addon = 1769568; mem = 'instance-atm9e.txt' }
)
$UA = @{ 'User-Agent' = 'linggango-beyond-updater'; 'Cache-Control' = 'no-cache'; 'Pragma' = 'no-cache' }
$UpdaterVersion = 9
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

    # 0. Which pack
    $memDir = Join-Path $env:APPDATA 'LinggangoBeyond'; New-Item -ItemType Directory -Force $memDir | Out-Null
    $lastFile = Join-Path $memDir 'last-pack.txt'
    $last = if (Test-Path $lastFile) { (Get-Content $lastFile -Raw).Trim() } else { '' }
    $def = 1; for ($i = 0; $i -lt $Packs.Count; $i++) { if ($Packs[$i].key -eq $last) { $def = $i + 1 } }
    Write-Host '  Which pack do you want to update?'
    for ($i = 0; $i -lt $Packs.Count; $i++) { Write-Host "    [$($i + 1)] $($Packs[$i].title)" }
    $ans = ''
    if ($env:LB_PACK) { for ($i = 0; $i -lt $Packs.Count; $i++) { if ($Packs[$i].key -eq $env:LB_PACK) { $ans = "$($i + 1)" } } }
    if (-not $ans) { $ans = Read-Host "  Type a number and press Enter (just Enter = $def)" }
    if (-not $ans) { $ans = "$def" }
    if ($ans -notmatch '^\d+$' -or [int]$ans -lt 1 -or [int]$ans -gt $Packs.Count) { Fail 'That is not one of the numbers.'; return }
    $PackSel = $Packs[[int]$ans - 1]; Set-Content $lastFile $PackSel.key
    $Manifest = $RelBase + $PackSel.manifest; $ServerPack = $RawBase + $PackSel.serverpack
    Write-Host ''

    # 1. Find the pack's CurseForge profile (remembered after the first run); offer to install the pack if missing
    $mem = Join-Path $memDir $PackSel.mem
    $cfRoot = Join-Path $env:USERPROFILE 'curseforge\minecraft\Instances'
    function FindProfiles { @(Get-ChildItem $cfRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like $PackSel.match -and (Test-Path (Join-Path $_.FullName 'mods')) }) }
    $inst = $null
    if (Test-Path $mem) { $inst = (Get-Content $mem -Raw).Trim(); if (-not (Test-Path (Join-Path $inst 'mods'))) { $inst = $null } }
    if (-not $inst) {
        $found = FindProfiles
        if ($found.Count -eq 0) {
            Write-Host "  You do not have $($PackSel.title) installed in CurseForge yet."
            $srvFile = $null
            try { $srvFile = "$(Invoke-RestMethod -Uri ($RawBase + ($PackSel.serverpack -replace '\.txt$', '-file.txt') + '?t=' + [DateTime]::UtcNow.Ticks) -Headers $UA -UseBasicParsing)".Trim() } catch {}
            $link = "curseforge://install?addonId=$($PackSel.addon)"; if ($srvFile -match '^\d+$') { $link += "&fileId=$srvFile" }
            $yn = Read-Host '  Install it through the CurseForge app now? (Y/N)'
            if ($yn -notmatch '^[Yy]') { Fail "Install $($PackSel.title) in CurseForge first, then run this again."; return }
            try { Start-Process $link } catch { Fail 'Could not open the CurseForge app. Install CurseForge, then run this again.'; return }
            Write-Host '  CurseForge is installing the pack. This can take several minutes.'
            Write-Host '  Waiting for it to finish (leave this window open)...'
            $deadline = (Get-Date).AddMinutes(60); $stable = 0; $lastCount = -1
            while ((Get-Date) -lt $deadline) {
                Start-Sleep 10
                $found = FindProfiles
                if ($found.Count -ge 1) {
                    $count = @(Get-ChildItem (Join-Path $found[0].FullName 'mods') -File -ErrorAction SilentlyContinue).Count
                    $ok = $false; try { $ok = [bool](Get-Content (Join-Path $found[0].FullName 'minecraftinstance.json') -Raw | ConvertFrom-Json).installedModpack } catch {}
                    if ($ok -and $count -gt 50 -and $count -eq $lastCount) { $stable++ } else { $stable = 0 }
                    $lastCount = $count
                    if ($stable -ge 3) { break }
                }
            }
            $found = FindProfiles
            if ($found.Count -eq 0) { Fail 'The pack did not finish installing. Finish it in CurseForge, then run this again.'; return }
            Write-Host '  Pack installed.' -ForegroundColor Green
        }
        if ($found.Count -eq 1) { $inst = $found[0].FullName }
        else {
            Write-Host "  Could not pick your $($PackSel.title) profile automatically."
            Write-Host "  In CurseForge: right-click $($PackSel.title) > Open Folder, then pick that folder in the window that opens."
            Add-Type -AssemblyName System.Windows.Forms
            $d = New-Object System.Windows.Forms.FolderBrowserDialog
            $d.Description = "Pick your $($PackSel.title) profile folder (the one that has ""mods"" in it)"
            if ($d.ShowDialog() -ne 'OK') { Fail 'No folder picked.'; return }
            $inst = $d.SelectedPath
            if (-not (Test-Path (Join-Path $inst 'mods'))) { Fail 'That folder has no "mods" folder in it. Pick the pack profile folder.'; return }
        }
        Set-Content $mem $inst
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
        Write-Host "  $($PackSel.title) pack: yours $myPack    server $srvPack"
        if ([version]$myPack -lt [version]$srvPack) {
            Write-Host ''
            Write-Host "  YOUR PACK IS OUT OF DATE ($myPack). THE SERVER NEEDS $srvPack." -ForegroundColor Red
            Write-Host "  1. Open CurseForge, go to $($PackSel.title) and click Update (or pick version $srvPack)." -ForegroundColor Red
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
        Write-Host "  Done! You're on version $($m.version). Start $($PackSel.title) from CurseForge as normal." -ForegroundColor Green
    } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
} catch { Fail $_.Exception.Message }
