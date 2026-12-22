@echo off
title Linggango Beyond updater
powershell -NoProfile -ExecutionPolicy Bypass -Command "$env:LB_SELF = '%~f0'; $env:LB_ARGS = '%*'; $s = Get-Content -Raw -LiteralPath '%~f0'; $i = $s.IndexOf('#PS' + 'START'); Invoke-Expression $s.Substring($i)"
if "%LB_AUTO%"=="1" exit /b
echo %* | findstr /i /c:"-auto" >nul && exit /b
echo.
pause
exit /b
#PSSTART
# Linggango Beyond updater: installs what our servers need on top of the official CurseForge packs
# (Linggango, All the Mods 9 Expert). The pack itself always comes from CurseForge.
# It only touches what the release's manifest lists: mods it names, folders and files it names, removals it names,
# and one-value config fixes. Everything stays inside that pack's profile folder.
# Project Zomboid (third choice): the ZombieBuddy loader files in the game folder plus one line in
# ProjectZomboid64.json (backed up once), our own mods in Zomboid\mods, removals it names. The game fetches the
# Workshop mods itself when joining; SteamCMD is used only with -ForceWorkshop (or LB_PZ_WORKSHOP=force).
# Check-up report (for the host, to compare players): made at the end of every Project Zomboid run and of every run
# that ends in a problem, and by menu choice 4. Names, user paths, PC name, IP / e-mail / Steam ids are blanked out
# before anything goes in it. It is sent ONLY to the Discord webhook written in report-url.txt (in the repo, next to
# server-pz.txt). If that file is missing / PLACEHOLDER, or sending fails, the zip is saved on the Desktop instead.
# Auto mode: -Auto on the command line or LB_AUTO=1 -> no questions, remembered pack, never closes the game, no pause.
# Test switches (environment): LB_PACK (linggango|atm9e|pz|report), LB_MEMDIR, LB_MANIFEST (local manifest file),
# LB_LOCALFILES (folder with release files), LB_PZ_GAMEDIR, LB_PZ_USERDIR, LB_PZ_SERVERFILE, LB_PZ_WORKSHOP (skip|force),
# LB_STEAMCMD_DIR, LB_PZ_DETECTONLY, LB_STEAM_ROOTS (fake Steam folders, ';'-separated, or none), LB_ZB_DIR (fake
# .zombie_buddy folder), LB_CF_ROOT (fake CurseForge Instances folder), LB_SERVERPACK (local server-pack.txt),
# LB_DESKTOP (fake Desktop), LB_REPORT_URLFILE (local report-url.txt), LB_REPORT_URL, LB_TEST=1 (also allows
# http://127.0.0.1 report addresses, for a local fake endpoint), LB_NO_REPORT=1 (no check-up report at all; set by
# release.ps1 for its own run), LB_PZ_OPEN_AT_APPROVE=1 (test: act as if the game was started while the Java question
# was on screen).
# Java add-ons (v12): ZombieBuddy asks the player to approve each Java mod at game start. With the player's yes, the
# updater writes those answers itself into .zombie_buddy\mod_approvals.json, but ONLY for jars on this PC whose sha256 is
# exactly the one in the release's java_approvals list. Never a blanket setting, never over an existing deny.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$RelBase = 'https://github.com/dariuskmoore1-ux/linggango-beyond/releases/latest/download/'
$RawBase = 'https://raw.githubusercontent.com/dariuskmoore1-ux/linggango-beyond/main/'
# One row per pack this updater can look after. addon/file = the pack's official CurseForge ids (used only to
# ask the CurseForge app to install the pack the first time). words = what people may type instead of the number.
$Packs = @(
    @{ key = 'linggango'; title = 'Linggango'; match = '*Linggango*'; manifest = 'manifest.json'; serverpack = 'server-pack.txt'; addon = 1343057; mem = 'instance.txt'; words = @('linggango', 'lingango', 'linggang', 'lingo', 'ling') },
    @{ key = 'atm9e'; title = 'All the Mods 9 Expert'; match = '*All the Mods 9 Expert*'; manifest = 'manifest-atm9e.json'; serverpack = 'server-pack-atm9e.txt'; addon = 1769568; mem = 'instance-atm9e.txt'; words = @('all the mods', 'allthemods', 'atm', 'expert') },
    @{ key = 'pz'; title = 'Project Zomboid'; type = 'pz'; manifest = 'manifest-pz.json'; serverfile = 'server-pz.txt'; words = @('zomboid', 'zombie', 'zomb', 'pz', 'project z') }
)
$ReportWords = @('report', 'broken', 'broke', 'problem', 'help', 'bug', 'wrong', 'error', 'issue', 'crash', 'not work', 'doesnt work')
$UA = @{ 'User-Agent' = 'linggango-beyond-updater'; 'Cache-Control' = 'no-cache'; 'Pragma' = 'no-cache' }
$UpdaterVersion = 12
$Self = $env:LB_SELF
$SafeRoots = @('mods', 'config', 'tacz', 'resourcepacks', 'shaderpacks', 'kubejs', 'defaultconfigs')
$script:Auto = ($env:LB_AUTO -eq '1') -or ("$env:LB_ARGS" -match '(?i)(^|\s)[-/]Auto(\s|$)')
$script:EOF = $false; $script:Problem = $null; $script:ErrorDetail = $null; $script:Action = 'update'; $script:PackSel = $null
$script:M = $null; $script:PZ = @{}; $script:MC = @{}; $script:ReportLine = $null; $script:LogFile = $null; $script:Rerun = $false
$script:MemDir = $null; $script:Done = $null

# ---------------- talking to the player ----------------
# A problem the player can understand: shown in the red block as it is.
function Fail($msg) { throw ('LBPROBLEM:' + $msg) }
function ReadAnswer($prompt) {
    if ($script:Auto -or $script:EOF) { return $null }
    # A window that cannot be typed into (e.g. started from a non-interactive shell) counts as "no answer", not an error.
    $a = $null; try { $a = Read-Host "  $prompt" } catch { $script:EOF = $true; return $null }
    if ($null -eq $a) { $script:EOF = $true }
    return $a
}
function Norm($a) { $s = "$a".ToLowerInvariant() -replace '[\[\]\(\)"''.,:;!?#=]', ' '; return ($s -replace '\s+', ' ').Trim() }
# options: @(@{ n = 1; words = @(...) }, ...). Sloppy input is fine; plain Enter = default; re-asks on nonsense.
function AskChoice($prompt, $options, $default) {
    for ($t = 0; $t -lt 6; $t++) {
        $raw = ReadAnswer $prompt
        $s = Norm $raw
        if (-not $s) { return $default }
        $hit = @($options | Where-Object { $o = $_; @($o.words | Where-Object { $s.Contains($_) }).Count -gt 0 })
        if ($hit.Count -eq 1) { return $hit[0].n }
        if ($s -match '^\D*(\d+)\D*$') { $n = [int]$Matches[1]; if (@($options | Where-Object { $_.n -eq $n }).Count) { return $n } }
        Write-Host '  Sorry, I did not get that. Type just the number (like 1) and press Enter.' -ForegroundColor Yellow
    }
    return $default
}
function AskYesNo($prompt, $defYes) {
    for ($t = 0; $t -lt 6; $t++) {
        $s = Norm (ReadAnswer $prompt)
        if (-not $s) { return [bool]$defYes }
        if ($s -match '^(y|ye|yes|yeah|yea|yep|yup|ja|j|jo|ok|okay|sure|si|oui|da|1)( |$)') { return $true }
        if ($s -match '^(n|no|nope|nah|nein|non|0)( |$)') { return $false }
        Write-Host '  Type Y (yes) or N (no) and press Enter.' -ForegroundColor Yellow
    }
    return [bool]$defYes
}
function CleanLabel($s) { $s = ("$s" -replace '[^A-Za-z0-9 _\-]', '').Trim(); if ($s.Length -gt 20) { $s = $s.Substring(0, 20).Trim() }; return $s }
# Short name for the report, so the host can tell players apart. Asked once; Enter = a random tag that stays.
function GetLabel([switch]$Ask) {
    $f = Join-Path $script:MemDir 'player-name.txt'
    if (Test-Path $f) { $l = CleanLabel (Get-Content $f -Raw); if ($l) { return $l } }
    $tf = Join-Path $script:MemDir 'player-tag.txt'
    $tag = if (Test-Path $tf) { CleanLabel (Get-Content $tf -Raw) } else { '' }
    if (-not $tag) { $tag = -join (1..4 | ForEach-Object { [char](Get-Random -Minimum 65 -Maximum 91) }); Set-Content $tf $tag }
    if ($Ask -and -not $script:Auto) {
        Write-Host '  First time here. What do your friends call you?' -ForegroundColor Cyan
        $l = CleanLabel (ReadAnswer 'Type a short name and press Enter (or just press Enter)')
        if (-not $l) { $l = $tag }
        Set-Content $f $l; Write-Host ''
        return $l
    }
    return $tag
}
# Closes only the game's own process, and only when the player says so. Auto mode never closes anything.
function WaitClosed($what, [scriptblock]$find) {
    for ($t = 0; $t -lt 12; $t++) {
        $procs = @(& $find)
        if ($procs.Count -eq 0) { return }
        if ($script:Auto) { Fail "$what is open. Auto mode never closes it, so nothing was changed. Run this again later." }
        Write-Host ''
        Write-Host "  >>> $($what.ToUpper()) IS OPEN. IT HAS TO BE CLOSED FIRST. <<<" -ForegroundColor Yellow
        if (AskYesNo 'Press Enter and I close it for you (or type N to close it yourself)' $true) {
            foreach ($p in $procs) { try { Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop } catch {} }
            Write-Host "  Closing $what..."
            for ($w = 0; $w -lt 20 -and @(& $find).Count -gt 0; $w++) { Start-Sleep 1 }
        } else { $null = ReadAnswer "Close $what, then press Enter" }
    }
    Fail "$what is still open. Close it, then run this again."
}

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

function GetManifest($pack) {
    if ($env:LB_MANIFEST) { return (Get-Content $env:LB_MANIFEST -Raw | ConvertFrom-Json) }
    return (Invoke-RestMethod -Uri ($RelBase + $pack.manifest + '?t=' + [DateTime]::UtcNow.Ticks) -Headers $UA -UseBasicParsing)
}
# A newer updater is published: check its fingerprint, replace this file, run the new one (from the top level).
function CheckSelfUpdate($m) {
    if ($m.updater_version -and [int]$m.updater_version -gt $UpdaterVersion -and $m.updater_url -and $Self) {
        Write-Host '  Getting the newest updater first...'
        $new = Join-Path $env:TEMP 'Update-Linggango.new.bat'
        Invoke-WebRequest -Uri $m.updater_url -OutFile $new -Headers $UA -UseBasicParsing
        if ((Get-FileHash $new -Algorithm SHA256).Hash -ne "$($m.updater_sha256)".ToUpper()) { Fail 'The new updater did not download correctly. Run this again.' }
        Copy-Item $new $Self -Force
        Write-Host '  Done. Starting the new updater...'; Write-Host ''
        $env:LB_PACK = $script:PackSel.key
        throw 'LBRERUN'
    }
}

# ---------------- Project Zomboid ----------------
$PZRoots = @('mods')
function PZSafe($userDir, $rel) {
    $rel = ($rel -replace '/', '\').Trim('\')
    if (-not $rel -or $rel -match '\.\.' -or [IO.Path]::IsPathRooted($rel)) { throw "Refusing unsafe path: $rel" }
    if ($PZRoots -notcontains ($rel -split '\\')[0]) { throw "Refusing path outside the allowed folders: $rel" }
    return (Join-Path $userDir $rel)
}
function PZName($n) { if ("$n" -notmatch '^[A-Za-z0-9 _.\-]+$' -or "$n" -match '^\.+$') { throw "Refusing odd file name: $n" }; return "$n" }

# Steam library lookup: registry -> libraryfolders.vdf -> appmanifest_108600.acf -> steamapps\common\<installdir>
function SteamRoots {
    if ($env:LB_STEAM_ROOTS) { if ($env:LB_STEAM_ROOTS -eq 'none') { return @() }; return @($env:LB_STEAM_ROOTS -split ';' | Where-Object { $_ }) }
    $roots = @()
    foreach ($k in 'HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'HKLM:\SOFTWARE\Valve\Steam') {
        try { $p = Get-ItemProperty $k -ErrorAction Stop; foreach ($v in @($p.SteamPath, $p.InstallPath)) { if ($v) { $roots += [IO.Path]::GetFullPath(($v -replace '/', '\')) } } } catch {}
    }
    return @($roots | Sort-Object -Unique)
}
function FindPZGame {
    $roots = @(SteamRoots)
    $libs = @()
    foreach ($r in $roots) {
        $libs += $r
        $vdf = Join-Path $r 'steamapps\libraryfolders.vdf'
        if (Test-Path $vdf) { foreach ($mm in [Regex]::Matches((Get-Content $vdf -Raw), '"path"\s+"([^"]+)"')) { $libs += ($mm.Groups[1].Value -replace '\\\\', '\') } }
    }
    $libs = @($libs | Sort-Object -Unique)
    foreach ($l in $libs) {
        $acf = Join-Path $l 'steamapps\appmanifest_108600.acf'
        $dir = 'ProjectZomboid'
        if (Test-Path $acf) { $im = [Regex]::Match((Get-Content $acf -Raw), '"installdir"\s+"([^"]+)"'); if ($im.Success) { $dir = $im.Groups[1].Value } }
        $g = Join-Path $l "steamapps\common\$dir"
        if (Test-Path (Join-Path $g 'ProjectZomboid64.json')) { return @{ game = $g; steam = $roots; libs = $libs } }
    }
    return @{ game = $null; steam = $roots; libs = $libs }
}
# A pasted path: quotes and spaces are fine, and so is a path to any file in the game folder or a folder above it.
function FindGameRoot($p) {
    $p = "$p".Trim().Trim([char[]]@([char]34, [char]39, [char]0x201C, [char]0x201D, [char]32)).Trim()
    if (-not $p) { return $null }
    $p = [Environment]::ExpandEnvironmentVariables($p) -replace '/', '\'
    try { if (-not (Test-Path -LiteralPath $p)) { return $null } } catch { return $null }
    $d = if (Test-Path -LiteralPath $p -PathType Leaf) { Split-Path $p -Parent } else { $p.TrimEnd('\') }
    foreach ($sub in @('ProjectZomboid', 'common\ProjectZomboid', 'steamapps\common\ProjectZomboid')) { $c = Join-Path $d $sub; if (Test-Path -LiteralPath (Join-Path $c 'ProjectZomboid64.json')) { return $c } }
    for ($i = 0; $i -lt 6 -and $d; $i++) { if (Test-Path -LiteralPath (Join-Path $d 'ProjectZomboid64.json')) { return $d }; $d = Split-Path $d -Parent }
    return $null
}
function AskGameFolder {
    if ($script:Auto) { Fail 'Could not find the Project Zomboid game folder. Run this once by hand to set it.' }
    Write-Host ''
    Write-Host '  I could not find Project Zomboid by myself.' -ForegroundColor Yellow
    Write-Host '  In Steam: right-click Project Zomboid > Manage > Browse local files.'
    Write-Host '  Click the bar at the top of that window, copy it, paste it here (right-click pastes).'
    for ($t = 0; $t -lt 6; $t++) {
        $a = ReadAnswer 'Paste it and press Enter'
        if ($script:EOF) { break }
        $g = FindGameRoot $a
        if ($g) { Write-Host '  Found it.' -ForegroundColor Green; return $g }
        Write-Host '  That is not the Project Zomboid folder (it has ProjectZomboid64.exe in it). Try again.' -ForegroundColor Yellow
    }
    Fail 'Could not find the Project Zomboid game folder.'
}

# Implementation-Version from a jar's manifest (to leave a newer, Steam-updated ZombieBuddy alone)
function JarVersion($path) {
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $z = [IO.Compression.ZipFile]::OpenRead($path)
        try {
            $e = $z.GetEntry('META-INF/MANIFEST.MF'); if (-not $e) { return $null }
            $r = New-Object IO.StreamReader($e.Open())
            try { for ($i = 0; $i -lt 40; $i++) { $l = $r.ReadLine(); if ($null -eq $l) { break }; if ($l -match '^Implementation-Version:\s*(\S+)') { return $Matches[1] } } } finally { $r.Close() }
        } finally { $z.Dispose() }
    } catch {}
    return $null
}
function VerNewerOrSame($a, $b) { try { return ([version]$a -ge [version]$b) } catch { return $false } }

# Adds the loader line at the front of the top-level vmArgs, only if it is missing. Keeps a one-time backup of the
# original file. Changes nothing else (memory and GC settings stay as they are); checks the result before saving.
function PZLaunchArg($game, $arg) {
    $jf = Join-Path $game 'ProjectZomboid64.json'
    if (-not (Test-Path $jf)) { Fail 'A game file is missing (ProjectZomboid64.json). In Steam: right-click Project Zomboid > Properties > Installed Files > Verify, then run this again.' }
    $bytes = [IO.File]::ReadAllBytes($jf)
    $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $txt = [IO.File]::ReadAllText($jf)
    $before = @(($txt | ConvertFrom-Json).vmArgs)
    if (@($before | Where-Object { $_ -eq $arg -or "$_".StartsWith("$arg=") }).Count -gt 0) { Write-Host '  Game start settings: Java loader line already there'; return $false }
    $mm = [Regex]::Match($txt, '"vmArgs"\s*:\s*\[(\s*)')
    if (-not $mm.Success) { Fail 'The game start settings look unusual, so I did not change them. Send the report to the host.' }
    $rest = $txt.Substring($mm.Index + $mm.Length)
    $ins = if ($rest.StartsWith(']')) { '"' + $arg + '"' } else { '"' + $arg + '",' + $mm.Groups[1].Value }
    $new = $txt.Substring(0, $mm.Index + $mm.Length) + $ins + $rest
    $after = @(($new | ConvertFrom-Json).vmArgs)
    $ok = ($after.Count -eq $before.Count + 1) -and ($after[0] -eq $arg) -and ((@($after | Select-Object -Skip 1) -join "`n") -ceq ($before -join "`n"))
    if (-not $ok) { Fail 'Could not add the Java loader line safely, so nothing was changed.' }
    $bak = "$jf.linggango-beyond.bak"
    if (-not (Test-Path $bak)) { Copy-Item $jf $bak; Write-Host '  Saved a copy of the original start settings (ProjectZomboid64.json.linggango-beyond.bak)' }
    [IO.File]::WriteAllText($jf, $new, (New-Object Text.UTF8Encoding $bom))
    Write-Host "  Game start settings: added $arg" -ForegroundColor Green
    return $true
}

# Downloads every listed Workshop id with SteamCMD (anonymous) and copies the mod folders into Zomboid\mods.
function PZForceWorkshop($m, $userDir) {
    $ids = @($m.workshop | Where-Object { $_ -and "$($_.id)" -match '^\d+$' })
    $stateFile = Join-Path $userDir 'linggango-beyond-workshop.txt'
    if ($ids.Count -eq 0 -and -not (Test-Path $stateFile)) { Write-Host '  No Workshop mods are listed.'; return 0 }
    $scDir = if ($env:LB_STEAMCMD_DIR) { $env:LB_STEAMCMD_DIR } else { Join-Path $env:LOCALAPPDATA 'LinggangoBeyond\steamcmd' }
    New-Item -ItemType Directory -Force $scDir | Out-Null
    $sc = Join-Path $scDir 'steamcmd.exe'
    if ($ids.Count -gt 0 -and -not (Test-Path $sc)) {
        Write-Host '  Getting SteamCMD from Valve...'
        $zip = Join-Path $scDir 'steamcmd.zip'
        Invoke-WebRequest -Uri 'https://steamcdn-a.akamaihd.net/client/installer/steamcmd.zip' -OutFile $zip -Headers $UA -UseBasicParsing
        Expand-Archive -LiteralPath $zip -DestinationPath $scDir -Force; Remove-Item $zip -Force
        Write-Host '  First SteamCMD start (it updates itself, about a minute)...'
        & $sc +quit | Out-Null
    }
    if ($ids.Count -gt 0) {
        $a = @('+login', 'anonymous'); foreach ($w in $ids) { $a += @('+workshop_download_item', '108600', "$($w.id)", 'validate') }; $a += '+quit'
        Write-Host "  Downloading $($ids.Count) Workshop item(s) with SteamCMD (big ones can take a while)..."
        & $sc @a | ForEach-Object { if ("$_" -match 'Success|ERROR|rror!|ailed|Timeout') { Write-Host "    $_" } }
    }
    $old = @{}; if (Test-Path $stateFile) { Get-Content $stateFile | ForEach-Object { $p = $_ -split '=', 2; if ($p.Count -eq 2) { $old[$p[0]] = $p[1] } } }
    $now = @{}; $bad = @()
    $modsDir = PZSafe $userDir 'mods'; New-Item -ItemType Directory -Force $modsDir | Out-Null
    foreach ($w in $ids) {
        $src = Join-Path $scDir "steamapps\workshop\content\108600\$($w.id)\mods"
        if (-not (Test-Path $src)) { $bad += "$($w.id) $($w.title)"; continue }
        foreach ($d in @(Get-ChildItem $src -Directory)) {
            $name = PZName $d.Name; $dst = PZSafe $userDir "mods\$name"
            if (Test-Path $dst) { Remove-Item $dst -Recurse -Force }
            Copy-Item $d.FullName $dst -Recurse -Force
            $now[$name] = "$($w.id)"
            Write-Host "  Workshop $($w.id) -> mods\$name" -ForegroundColor Green
        }
    }
    # folders this updater copied before but that are no longer on the list
    foreach ($k in @($old.Keys)) {
        if ($now.ContainsKey($k)) { continue }
        if (@($bad | Where-Object { $_ -like "$($old[$k]) *" }).Count -gt 0) { $now[$k] = $old[$k]; continue }   # failed this time: keep the old copy
        $p = PZSafe $userDir "mods\$(PZName $k)"
        if (Test-Path $p) { Remove-Item $p -Recurse -Force; Write-Host "  Removed old Workshop copy mods\$k" -ForegroundColor Green }
    }
    ($now.GetEnumerator() | Sort-Object Key | ForEach-Object { "$($_.Key)=$($_.Value)" }) | Set-Content $stateFile
    if ($bad.Count) { Write-Host "  These Workshop items did not download: $($bad -join '; ')" -ForegroundColor Yellow }
    return $now.Count
}

function PZGetFile($f, $tmp) {
    $out = Join-Path $tmp (PZName $f.name)
    $local = if ($env:LB_LOCALFILES) { Join-Path $env:LB_LOCALFILES (PZName $f.name) } else { $null }
    if ($local -and (Test-Path $local)) { Copy-Item $local $out -Force }
    else { Write-Host "  Downloading $($f.name) ($([math]::Round($f.size / 1MB, 1)) MB)..."; Invoke-WebRequest -Uri $f.url -OutFile $out -Headers $UA -UseBasicParsing }
    if ((Get-FileHash $out -Algorithm SHA256).Hash -ne "$($f.sha256)".ToUpper()) { Fail "A download came out damaged ($($f.name)). Nothing was changed. Run this again." }
    return $out
}

function PZServerAddress {
    $addr = $null
    try { $addr = if ($env:LB_PZ_SERVERFILE) { (Get-Content $env:LB_PZ_SERVERFILE -Raw) } else { "$(Invoke-RestMethod -Uri ($RawBase + $script:PackSel.serverfile + '?t=' + [DateTime]::UtcNow.Ticks) -Headers $UA -UseBasicParsing)" } } catch {}
    $addr = "$addr".Trim()
    if (-not $addr -or $addr -match 'PLACEHOLDER') { return $null }
    return $addr
}

# ---------------- Java add-ons (ZombieBuddy answers file) ----------------
# ZombieBuddy 2.3.4 reads %USERPROFILE%\.zombie_buddy\mod_approvals.json: { "formatVersion": 2, "mods": [ { "id",
# "workshop_id" (number, optional), "jar_hash" (sha256, lower hex), "decision" (true/false), "time" } ] } and matches
# ONLY by jar_hash (a later entry with the same hash wins). decision=true = loads without asking; false = never loads.
function ZBFile { $zb = if ($env:LB_ZB_DIR) { $env:LB_ZB_DIR } else { Join-Path $env:USERPROFILE '.zombie_buddy' }; return (Join-Path $zb 'mod_approvals.json') }
function PZLibs($game) {
    $libs = @(@(FindPZGame).libs)
    if ($game -and (Split-Path (Split-Path $game -Parent) -Leaf) -eq 'common') { $libs += (Split-Path (Split-Path (Split-Path $game -Parent) -Parent) -Parent) }
    return @($libs | Where-Object { $_ } | Sort-Object -Unique)
}
# Reads the answers file. ok=$false = unreadable / unknown format: then it is never written.
function ZBRead($af) {
    if (-not (Test-Path -LiteralPath $af)) { return @{ ok = $true; exists = $false; data = $null; mods = @() } }
    try {
        $data = [IO.File]::ReadAllText($af) | ConvertFrom-Json
        if ($data -isnot [Management.Automation.PSCustomObject]) { throw 'not an object' }
        $fv = $data.PSObject.Properties['formatVersion']; if ($fv -and "$($fv.Value)" -ne '2') { throw 'unknown formatVersion' }
        $mp = $data.PSObject.Properties['mods']; if ($mp -and $null -ne $mp.Value -and $mp.Value -isnot [Array]) { throw 'mods is not a list' }
        return @{ ok = $true; exists = $true; data = $data; mods = @(if ($mp) { @($mp.Value) | Where-Object { $null -ne $_ } }) }
    } catch { return @{ ok = $false; exists = $true; data = $null; mods = @(); why = "$($_.Exception.Message)" } }
}
function SafeRel($p) { $p = "$p" -replace '/', '\'; if (-not $p -or $p -match '\.\.' -or [IO.Path]::IsPathRooted($p) -or $p -match '[:*?"<>|]') { return $null }; return $p.TrimStart('\') }
# One row per release entry: state = already | denied | ready (exact jar here, not approved yet) | different | missing
function PZJavaStatus($m, $userDir, $libs, $zbmods) {
    $allow = @{}; $denyHash = @{}; $denyId = @{}
    foreach ($e in $zbmods) {
        $h = "$($e.jar_hash)".ToLowerInvariant(); $d = $e.decision
        if ($d -eq $true) { if ($h) { $allow[$h] = $true } }
        elseif ($d -eq $false) { if ($h) { $denyHash[$h] = $true }; if ($e.id) { $denyId["$($e.id)"] = $true } }
    }
    $rows = @()
    foreach ($j in @($m.java_approvals | Where-Object { $_ })) {
        $want = "$($j.sha256)".ToLowerInvariant(); $rel = SafeRel $j.path; $wid = 0; [void][long]::TryParse("$($j.workshop_id)", [ref]$wid)
        $paths = @()
        if ($rel -and $want -match '^[0-9a-f]{64}$') {
            if ($wid -gt 0) { foreach ($l in $libs) { $paths += (Join-Path $l "steamapps\workshop\content\108600\$wid\$rel") }; $paths += (Join-Path $userDir $rel) }
            else { $paths += (Join-Path $userDir "mods\$rel") }
        }
        $exact = $null; $other = $false
        foreach ($p in $paths) { if (Test-Path -LiteralPath $p -PathType Leaf) { if ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant() -eq $want) { $exact = $p; break } else { $other = $true } } }
        $state = if ($denyHash[$want] -or $denyId["$($j.id)"]) { 'denied' } elseif ($allow[$want]) { 'already' } elseif ($exact) { 'ready' } elseif ($other) { 'different' } else { 'missing' }
        if ($denyHash[$want] -and $allow[$want] -and -not $denyId["$($j.id)"]) { $state = 'already' }   # both in the file: ZombieBuddy uses the later one; we leave both alone
        $rows += [pscustomobject]@{ id = "$($j.id)"; name = "$($j.name)"; wid = $wid; hash = $want; state = $state }
    }
    return $rows
}
# Pretty JSON in the same shape as PZModLab approve_jars.py (2 spaces), keeps every field of every existing entry.
function JsonStr([string]$s) {
    $sb = New-Object Text.StringBuilder; [void]$sb.Append('"')
    foreach ($ch in $s.ToCharArray()) {
        switch ($ch) { '"' { [void]$sb.Append('\"') } '\' { [void]$sb.Append('\\') } "`n" { [void]$sb.Append('\n') } "`r" { [void]$sb.Append('\r') } "`t" { [void]$sb.Append('\t') }
            default { if ([int]$ch -lt 32) { [void]$sb.Append(('\u{0:x4}' -f [int]$ch)) } else { [void]$sb.Append($ch) } } }
    }
    [void]$sb.Append('"'); return $sb.ToString()
}
function JsonOut($v, [int]$ind) {
    $p0 = '  ' * $ind; $p1 = '  ' * ($ind + 1); $inv = [Globalization.CultureInfo]::InvariantCulture
    if ($null -eq $v) { return 'null' }
    if ($v -is [bool]) { if ($v) { return 'true' } else { return 'false' } }
    if ($v -is [string]) { return (JsonStr $v) }
    if ($v -is [double] -or $v -is [single]) { return $v.ToString('R', $inv) }
    if ($v -is [int] -or $v -is [long] -or $v -is [decimal] -or $v -is [int16] -or $v -is [byte]) { return $v.ToString($inv) }
    if ($v -is [Management.Automation.PSCustomObject]) {
        $ps = @($v.PSObject.Properties); if ($ps.Count -eq 0) { return '{}' }
        return "{`n" + (@($ps | ForEach-Object { $p1 + (JsonStr $_.Name) + ': ' + (JsonOut $_.Value ($ind + 1)) }) -join ",`n") + "`n$p0}"
    }
    if ($v -is [Collections.IEnumerable]) {
        $items = @($v); if ($items.Count -eq 0) { return '[]' }
        return "[`n" + (@($items | ForEach-Object { $p1 + (JsonOut $_ ($ind + 1)) }) -join ",`n") + "`n$p0]"
    }
    return (JsonStr "$v")
}
function PZJavaCounts($rows) { $c = @{ total = @($rows).Count }; foreach ($s in 'already', 'denied', 'ready', 'different', 'missing') { $c[$s] = @($rows | Where-Object { $_.state -eq $s }).Count }; return $c }

# Asks once per run (only while something can still be approved), remembers the answer for auto mode, then writes
# approvals for exact-hash jars only. Result in $script:PZ.jv for the screen, WHAT TO DO NOW and the report.
function PZJavaApprove($m, $userDir, $game, [scriptblock]$gameOpen) {
    $list = @($m.java_approvals | Where-Object { $_ }); if ($list.Count -eq 0) { return }
    $af = ZBFile; $zr = ZBRead $af
    $jv = @{ total = $list.Count; approvedNow = 0; answer = $null; note = $null }
    $script:PZ.jv = $jv
    Write-Host ''
    if (-not $zr.ok) { $jv.note = 'unreadable'; Write-Host '  Java add-ons: the game''s answers file could not be read, so I left it alone. The game will ask.' -ForegroundColor Yellow; return }
    $rows = @(PZJavaStatus $m $userDir (PZLibs $game) $zr.mods); $c = PZJavaCounts $rows; $jv.rows = $rows
    $unapproved = $c.ready + $c.different + $c.missing
    $memF = Join-Path $script:MemDir 'pz-java-approve.txt'
    $said = if (Test-Path $memF) { (Get-Content $memF -Raw).Trim() } else { '' }
    if ($unapproved -eq 0) {
        Write-Host "  Java add-ons: all $($c.already) approved already.$(if ($c.denied) { " ($($c.denied) you denied before were left as they are.)" })" -ForegroundColor Green
        return
    }
    # nothing can be approved right now and the player already answered once: no question, just the count
    if ($c.ready -eq 0 -and $said) {
        $jv.consent = ($said -eq 'yes')
        Write-Host "  Java add-ons: $($c.already) approved, $($c.different + $c.missing) will be asked by the game (not downloaded yet or a different version)."
        return
    }
    $yes = $false
    if ($script:Auto) {
        if ($said -ne 'yes') { $jv.note = 'auto-no-consent'; return }   # auto mode never decides for the player
        $yes = $true; $jv.answer = 'yes (remembered)'; $jv.consent = $true
    } else {
        Write-Host "  The game uses $($c.total) Java add-ons from our server's mod list." -ForegroundColor Cyan
        $a = ReadAnswer 'Approve them for you now, so the game does not ask? (Enter = yes, N = no, I will click them myself in the game)'
        for ($t = 0; $t -lt 5 -and -not $script:EOF; $t++) {
            $s = Norm $a
            if (-not $s -or $s -match '^(y|ye|yes|yeah|yea|yep|yup|ja|j|ok|okay|sure|1)( |$)') { $yes = $true; break }
            if ($s -match '^(n|no|nope|nah|nein|non|0)( |$)') { break }
            Write-Host '  Press Enter for yes, or type N and press Enter for no.' -ForegroundColor Yellow
            $a = ReadAnswer 'Approve them now? (Enter = yes, N = no)'
        }
        if ($script:EOF) { $jv.note = 'no-answer'; Write-Host '  (no answer - nothing approved)'; return }   # a closed window is not a yes
        $jv.answer = if ($yes) { 'yes' } else { 'no' }; $jv.consent = $yes
        Set-Content $memF $jv.answer
    }
    if (-not $yes) { Write-Host '  OK. The game will ask you about each one: click Yes, tick "save decisions", never pick deny.'; return }
    # the game may have been started while the question was on screen
    if ($env:LB_PZ_OPEN_AT_APPROVE -eq '1' -or @(& $gameOpen).Count -gt 0) { $jv.note = 'game-open'; Write-Host '  Project Zomboid is open now, so I approved nothing. Close it and run this again.' -ForegroundColor Yellow; return }
    $zr = ZBRead $af   # read again right before writing
    if (-not $zr.ok) { $jv.note = 'unreadable'; Write-Host '  The game''s answers file could not be read, so I left it alone.' -ForegroundColor Yellow; return }
    $rows = @(PZJavaStatus $m $userDir (PZLibs $game) $zr.mods); $jv.rows = $rows
    $now = [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture); $new = @(); $seen = @{}
    foreach ($r in @($rows | Where-Object { $_.state -eq 'ready' })) {
        if ($seen[$r.hash]) { continue }; $seen[$r.hash] = $true
        $o = [ordered]@{ id = $r.id }; if ($r.wid -gt 0) { $o.workshop_id = [long]$r.wid }
        $o.jar_hash = $r.hash; $o.decision = $true; $o.time = $now
        $new += [pscustomobject]$o
    }
    if ($new.Count) {
        $old = @($zr.mods)
        if ($zr.exists) { $data = $zr.data; if ($data.PSObject.Properties['mods']) { $data.mods = @($old + $new) } else { $data | Add-Member -NotePropertyName mods -NotePropertyValue @($old + $new) } }
        else { $data = [pscustomobject]([ordered]@{ formatVersion = 2; mods = @($new) }) }
        $text = (JsonOut $data 0) + "`n"
        $dir = Split-Path $af; New-Item -ItemType Directory -Force $dir | Out-Null
        $bak = "$af.linggango-beyond.bak"
        if ($zr.exists -and -not (Test-Path -LiteralPath $bak)) { Copy-Item -LiteralPath $af $bak }
        $tmpF = "$af.linggango-beyond.tmp"
        [IO.File]::WriteAllText($tmpF, $text, (New-Object Text.UTF8Encoding $false))
        # check before replacing: valid JSON, every old entry unchanged and in place, exactly the new ones added
        $chk = ZBRead $tmpF; $ok = $chk.ok -and @($chk.mods).Count -eq ($old.Count + $new.Count)
        if ($ok) { for ($i = 0; $i -lt $old.Count; $i++) { $x = $chk.mods[$i]; $y = $old[$i]; if ("$($x.id)|$($x.jar_hash)|$($x.decision)|$($x.workshop_id)" -cne "$($y.id)|$($y.jar_hash)|$($y.decision)|$($y.workshop_id)") { $ok = $false; break } } }
        if (-not $ok) { Remove-Item -LiteralPath $tmpF -Force -ErrorAction SilentlyContinue; $jv.note = 'check-failed'; Write-Host '  Could not write the Java answers safely, so nothing was changed. The game will ask.' -ForegroundColor Yellow; return }
        if ($zr.exists) { [IO.File]::Replace($tmpF, $af, [NullString]::Value) } else { [IO.File]::Move($tmpF, $af) }
        $jv.approvedNow = $new.Count
        $byF = Join-Path $script:MemDir 'pz-java-approved-by-updater.txt'
        Add-Content $byF @($new | ForEach-Object { $_.jar_hash })
        $rows = @(PZJavaStatus $m $userDir (PZLibs $game) (ZBRead $af).mods); $jv.rows = $rows
    }
    $c = PZJavaCounts $rows
    Write-Host "  Java add-ons: $($c.already) approved, $($c.different + $c.missing) will be asked by the game (not downloaded yet or a different version)." -ForegroundColor Green
    if ($c.denied) { Write-Host "  ($($c.denied) you denied before were left as they are.)" }
}

function UpdatePZ {
    $memDir = $script:MemDir
    # 1. Game folder (Steam lookup, remembered) and the user folder (Zomboid)
    $userDir = if ($env:LB_PZ_USERDIR) { $env:LB_PZ_USERDIR } else { Join-Path $env:USERPROFILE 'Zomboid' }
    $script:PZ.userDir = $userDir
    $gameMem = Join-Path $memDir 'pz-game.txt'
    $found = FindPZGame; $steamRoots = @($found.steam); $script:PZ.libs = @($found.libs); $script:PZ.steam = $steamRoots
    $game = $env:LB_PZ_GAMEDIR
    if (-not $game) {
        if (Test-Path $gameMem) { $game = (Get-Content $gameMem -Raw).Trim(); if (-not (Test-Path -LiteralPath (Join-Path $game 'ProjectZomboid64.json'))) { $game = $null } }
        if (-not $game) { $game = $found.game }
        if ($env:LB_PZ_DETECTONLY) { Write-Host "  Detected game folder: $game"; Write-Host "  Steam folder(s): $($steamRoots -join ', ')"; $script:Done = 'detect'; return }
        if (-not $game) { $game = AskGameFolder }
        Set-Content $gameMem $game
    }
    $script:PZ.game = $game
    Write-Host "  Game folder: $game"
    New-Item -ItemType Directory -Force (PZSafe $userDir 'mods') | Out-Null

    # 2. The game must be closed (offer to close it: only the game started from this game folder)
    $gq = [Regex]::Escape($game.TrimEnd('\'))
    $gameOpen = { @(Get-CimInstance Win32_Process -Filter "Name='ProjectZomboid64.exe' OR Name='ProjectZomboid32.exe' OR Name='java.exe' OR Name='javaw.exe'" -ErrorAction SilentlyContinue | Where-Object { "$($_.ExecutablePath) $($_.CommandLine)" -match $gq }) }.GetNewClosure()
    WaitClosed 'Project Zomboid' $gameOpen

    # 3. Newest version (and a newer updater, if any)
    $m = GetManifest $script:PackSel; $script:M = $m
    CheckSelfUpdate $m
    $verFile = Join-Path $userDir 'linggango-beyond-version.txt'
    $have = if (Test-Path $verFile) { (Get-Content $verFile -Raw).Trim() } else { 'none' }
    Write-Host "  You have: $have    Newest: $($m.version)"
    if ($have -ne $m.version -and $m.notes) { Write-Host "  What's new: $($m.notes)" }

    # 4. Workshop mods: the game downloads them when joining. SteamCMD only with -ForceWorkshop / LB_PZ_WORKSHOP=force.
    $ws = if ("$env:LB_PZ_WORKSHOP" -eq 'force' -or "$env:LB_ARGS" -match '(?i)-ForceWorkshop') { 'force' } else { 'skip' }
    Write-Host ''

    $shaFile = Join-Path $userDir 'linggango-beyond-files.txt'
    $haveSha = @{}; if (Test-Path $shaFile) { Get-Content $shaFile | ForEach-Object { $p = $_ -split '=', 2; if ($p.Count -eq 2) { $haveSha[$p[0]] = $p[1] } } }
    $changes = 0
    $tmp = Join-Path $env:TEMP ('linggango-beyond-' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
    try {
        # 5. Download what changed and check fingerprints first, so a broken download changes nothing
        $newerLoader = $false
        foreach ($f in @($m.files | Where-Object { $_.kind -eq 'loader' -and $_.name -like '*.jar' })) {
            $cur = Join-Path $game (PZName $f.name)
            if ((Test-Path $cur) -and (Get-FileHash $cur -Algorithm SHA256).Hash -ne "$($f.sha256)".ToUpper()) {
                $v = JarVersion $cur
                if ($v -and $f.version -and (VerNewerOrSame $v $f.version)) { $newerLoader = $true; Write-Host "  $($f.name): you have $v (newer or same as $($f.version), from Steam) - kept" }
            }
        }
        $todo = @()
        foreach ($f in @($m.files)) {
            $sha = "$($f.sha256)".ToUpper()
            if ($f.kind -eq 'loader') {
                $cur = Join-Path $game (PZName $f.name)
                if ((Test-Path $cur) -and ($newerLoader -or (Get-FileHash $cur -Algorithm SHA256).Hash -eq $sha)) { Write-Host "  $($f.name): already current"; continue }
            } elseif ($f.kind -eq 'folder') {
                $there = if ($f.root) { Test-Path (PZSafe $userDir (Join-Path $f.dest (PZName $f.root))) } else { $true }
                if ($there -and $haveSha[$f.id] -eq $sha) { Write-Host "  $($f.name): already current"; continue }
            } else { Write-Host "  Skipping $($f.name): unknown kind '$($f.kind)' (run the newest updater)"; continue }
            $f | Add-Member -NotePropertyName tmpPath -NotePropertyValue (PZGetFile $f $tmp) -Force
            $todo += $f
        }
        # 6. Install
        foreach ($f in $todo) {
            switch ($f.kind) {
                'loader' {
                    Copy-Item $f.tmpPath (Join-Path $game (PZName $f.name)) -Force
                    Write-Host "  Installed $($f.name) into the game folder ($($f.why))" -ForegroundColor Green
                }
                'folder' {
                    $dest = PZSafe $userDir $f.dest; New-Item -ItemType Directory -Force $dest | Out-Null
                    # a folder this updater never installed (own working copy, hand-copied version): keep it, outside mods
                    if ($f.root -and -not $haveSha.ContainsKey($f.id)) {
                        $own = PZSafe $userDir (Join-Path $f.dest (PZName $f.root))
                        if (Test-Path $own) {
                            $bk = Join-Path $userDir ('linggango-beyond-backup\' + (PZName $f.root) + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
                            New-Item -ItemType Directory -Force (Split-Path $bk) | Out-Null; Move-Item $own $bk
                            Write-Host "  Your existing mods\$($f.root) was moved to linggango-beyond-backup\ (not deleted)" -ForegroundColor Yellow
                        }
                    }
                    foreach ($c in @($f.clean)) { if ($c) { $cp = PZSafe $userDir (Join-Path $f.dest (PZName $c)); if (Test-Path $cp) { Remove-Item $cp -Recurse -Force } } }
                    Expand-Archive -LiteralPath $f.tmpPath -DestinationPath $dest -Force
                    Write-Host "  Installed $($f.dest)\$($f.root) ($($f.why))" -ForegroundColor Green
                }
            }
            $haveSha[$f.id] = "$($f.sha256)".ToUpper(); $changes++
        }
        # 7. The loader line in the game's start settings (checked every run: a Steam "verify files" resets it)
        if (@($m.files | Where-Object { $_.kind -eq 'loader' }).Count -gt 0 -and $m.launch_arg) {
            $skipJson = $false
            foreach ($sr in $steamRoots) { foreach ($lc in @(Get-ChildItem (Join-Path $sr 'userdata\*\config\localconfig.vdf') -ErrorAction SilentlyContinue)) { if ((Get-Content $lc.FullName -Raw) -match [Regex]::Escape($m.launch_arg)) { $skipJson = $true } } }
            if ($skipJson) { Write-Host '  The Java loader is already in your Steam launch options - start settings file left alone.' }
            elseif (PZLaunchArg $game $m.launch_arg) { $changes++ }
        }
        # 8. Removals (only inside Zomboid\mods)
        foreach ($r in @($m.removals)) {
            if (-not $r) { continue }
            $p = PZSafe $userDir $r.path
            if ((Split-Path $p) -eq $userDir) { continue }
            Get-ChildItem (Split-Path $p) -Filter (Split-Path $p -Leaf) -ErrorAction SilentlyContinue | ForEach-Object { Remove-Item $_.FullName -Recurse -Force; Write-Host "  Removed $($_.Name) ($($r.why))" -ForegroundColor Green; $changes++ }
        }
        if ($changes -gt 0 -or $have -ne $m.version) {
            ($haveSha.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) | Set-Content $shaFile
            Set-Content $verFile $m.version
        }
    } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }

    # 9. Workshop mods now, only if forced
    if ($ws -eq 'force') { Write-Host ''; $n = PZForceWorkshop $m $userDir; Write-Host "  Workshop copies in Zomboid\mods: $n" }

    Write-Host ''
    if ($changes -eq 0) { Write-Host "  Our files: already up to date (version $($m.version))." -ForegroundColor Green } else { Write-Host "  Updated to version $($m.version)." -ForegroundColor Green }
    $script:PZ.java = @($m.java_mods | Where-Object { $_ })
    # 10. Java add-ons: approve exactly the server's jars for the player (asks first)
    PZJavaApprove $m $userDir $game $gameOpen
    $script:PZ.addr = PZServerAddress
    $script:Done = 'pz'
}

# ---------------- Minecraft packs ----------------
function CFRoot { if ($env:LB_CF_ROOT) { return $env:LB_CF_ROOT }; return (Join-Path $env:USERPROFILE 'curseforge\minecraft\Instances') }
function FindProfiles($pack) { @(Get-ChildItem (CFRoot) -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like $pack.match -and (Test-Path (Join-Path $_.FullName 'mods')) }) }
function GetRelFile($f, $out) {
    $local = if ($env:LB_LOCALFILES) { Join-Path $env:LB_LOCALFILES ([IO.Path]::GetFileName($f.name)) } else { $null }
    if ($local -and (Test-Path -LiteralPath $local)) { Copy-Item -LiteralPath $local $out -Force }
    else { Write-Host "  Downloading $($f.name) ($([math]::Round($f.size / 1MB, 1)) MB)..."; Invoke-WebRequest -Uri $f.url -OutFile $out -Headers $UA -UseBasicParsing }
}

function UpdateMC {
    $PackSel = $script:PackSel
    $ServerPack = $RawBase + $PackSel.serverpack
    # 1. Find the pack's CurseForge profile (remembered after the first run); offer to install the pack if missing
    $mem = Join-Path $script:MemDir $PackSel.mem
    $inst = $null
    if (Test-Path $mem) { $inst = (Get-Content $mem -Raw).Trim(); if (-not (Test-Path (Join-Path $inst 'mods'))) { $inst = $null } }
    if (-not $inst) {
        $found = FindProfiles $PackSel
        if ($found.Count -eq 0) {
            if ($script:Auto) { Fail "$($PackSel.title) is not installed in CurseForge. Run this once by hand." }
            Write-Host "  You do not have $($PackSel.title) in CurseForge yet."
            $srvFile = $null
            try { $srvFile = "$(Invoke-RestMethod -Uri ($RawBase + ($PackSel.serverpack -replace '\.txt$', '-file.txt') + '?t=' + [DateTime]::UtcNow.Ticks) -Headers $UA -UseBasicParsing)".Trim() } catch {}
            $link = "curseforge://install?addonId=$($PackSel.addon)"; if ($srvFile -match '^\d+$') { $link += "&fileId=$srvFile" }
            if (-not (AskYesNo 'Install it through the CurseForge app now? Press Enter for yes (N = no)' $true)) { Fail "Install $($PackSel.title) in CurseForge first, then run this again." }
            try { Start-Process $link } catch { Fail 'Could not open the CurseForge app. Install CurseForge, then run this again.' }
            Write-Host '  CurseForge is installing the pack. This can take several minutes.'
            Write-Host '  Waiting for it to finish (leave this window open)...'
            $deadline = (Get-Date).AddMinutes(60); $stable = 0; $lastCount = -1
            while ((Get-Date) -lt $deadline) {
                Start-Sleep 10
                $found = FindProfiles $PackSel
                if ($found.Count -ge 1) {
                    $count = @(Get-ChildItem (Join-Path $found[0].FullName 'mods') -File -ErrorAction SilentlyContinue).Count
                    $ok = $false; try { $ok = [bool](Get-Content (Join-Path $found[0].FullName 'minecraftinstance.json') -Raw | ConvertFrom-Json).installedModpack } catch {}
                    if ($ok -and $count -gt 50 -and $count -eq $lastCount) { $stable++ } else { $stable = 0 }
                    $lastCount = $count
                    if ($stable -ge 3) { break }
                }
            }
            $found = FindProfiles $PackSel
            if ($found.Count -eq 0) { Fail 'The pack did not finish installing. Finish it in CurseForge, then run this again.' }
            Write-Host '  Pack installed.' -ForegroundColor Green
        }
        if ($found.Count -eq 1) { $inst = $found[0].FullName }
        else {
            if ($script:Auto) { Fail "More than one $($PackSel.title) profile. Run this once by hand to pick one." }
            Write-Host "  You have more than one $($PackSel.title) profile."
            Write-Host "  In CurseForge: right-click $($PackSel.title) > Open Folder. Pick that same folder in the window that opens."
            Add-Type -AssemblyName System.Windows.Forms
            $d = New-Object System.Windows.Forms.FolderBrowserDialog
            $d.Description = "Pick your $($PackSel.title) profile folder (the one that has ""mods"" in it)"
            if ($d.ShowDialog() -ne 'OK') { Fail 'No folder was picked. Run this again and pick the pack folder.' }
            $inst = $d.SelectedPath
            if (-not (Test-Path (Join-Path $inst 'mods'))) { Fail 'That folder has no "mods" folder in it. Run this again and pick the pack folder.' }
        }
        Set-Content $mem $inst
    }
    $script:MC.inst = $inst
    Write-Host "  Profile: $inst"

    # 2. Minecraft must be closed (offer to close only the Minecraft started from this profile)
    $iq = [Regex]::Escape($inst)
    WaitClosed 'Minecraft' ({ @(Get-CimInstance Win32_Process -Filter "Name='javaw.exe' OR Name='java.exe'" -ErrorAction SilentlyContinue | Where-Object { "$($_.CommandLine)" -match $iq }) }.GetNewClosure())

    # 2b. Their CurseForge pack must match the server's pack version (the server publishes it in server-pack.txt)
    $myPack = $null
    try { $ci = Get-Content (Join-Path $inst 'minecraftinstance.json') -Raw | ConvertFrom-Json; if ("$($ci.installedModpack.installedFile.fileName)" -match '(\d+(\.\d+)+)') { $myPack = $Matches[1] } } catch {}
    if (-not $myPack) { try { $myPack = (Get-Content (Join-Path $inst 'manifest.json') -Raw | ConvertFrom-Json).version } catch {} }
    $srvPack = $null
    try { $srvPack = if ($env:LB_SERVERPACK) { (Get-Content $env:LB_SERVERPACK -Raw).Trim() } else { "$(Invoke-RestMethod -Uri ($ServerPack + '?t=' + [DateTime]::UtcNow.Ticks) -Headers $UA -UseBasicParsing)".Trim() } } catch {}
    $script:MC.myPack = $myPack; $script:MC.srvPack = $srvPack
    if ($myPack -match '^\d+(\.\d+)+$' -and $srvPack -match '^\d+(\.\d+)+$') {
        Write-Host "  $($PackSel.title) pack: yours $myPack    server $srvPack"
        if ([version]$myPack -lt [version]$srvPack) {
            $cfExe = Join-Path $env:LOCALAPPDATA 'Programs\CurseForge Windows\CurseForge.exe'
            if (-not $script:Auto -and -not $env:LB_CF_ROOT -and (Test-Path $cfExe)) { Start-Process $cfExe; Write-Host '  (Opening CurseForge for you...)' }
            Fail "Your $($PackSel.title) pack is out of date ($myPack, the server needs $srvPack). In CurseForge click Update on it, then run this again."
        }
        if ([version]$myPack -gt [version]$srvPack) { Write-Host "  Heads up: your pack is newer than the server's. You may not be able to join until the server updates to $myPack." -ForegroundColor Yellow }
    }
    # 3. Newest version (and a newer updater, if any)
    $m = GetManifest $PackSel; $script:M = $m
    CheckSelfUpdate $m
    $verFile = Join-Path $inst 'linggango-beyond-version.txt'
    $have = if (Test-Path $verFile) { (Get-Content $verFile -Raw).Trim() } else { 'none' }
    Write-Host "  You have: $have    Newest: $($m.version)"
    if ($have -eq $m.version) { ApplyConfigFixes $inst $m; Write-Host ''; Write-Host '  Our files: already up to date.' -ForegroundColor Green; $script:Done = 'mc'; return }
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
            $out = Join-Path $tmp $f.name
            GetRelFile $f $out
            if ((Get-FileHash $out -Algorithm SHA256).Hash -ne $sha) { Fail "A download came out damaged ($($f.name)). Nothing was changed. Run this again." }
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
        Write-Host "  Updated to version $($m.version)." -ForegroundColor Green
    } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    $script:Done = 'mc'
}

# ---------------- check-up report ----------------
# Hard privacy rule: every name and every line in the zip and in the message goes through Scrub first.
function Scrub([string]$t) {
    if (-not $t) { return $t }
    $prof = "$env:USERPROFILE"
    if ($prof.Length -gt 3) { foreach ($p in @($prof, ($prof -replace '\\', '/'), ($prof -replace '\\', '\\'))) { $t = [Regex]::Replace($t, [Regex]::Escape($p), '<HOME>', 'IgnoreCase') } }
    $t = [Regex]::Replace($t, '(?i)\b[a-z]:(\\\\|\\|/)+users(\\\\|\\|/)+[^\\/\r\n"'':;,|<>]+', '<HOME>')
    $names = @("$env:USERNAME", [Environment]::UserName, (Split-Path $prof -Leaf), "$env:COMPUTERNAME", "$env:USERDOMAIN", [Environment]::MachineName) | Where-Object { $_ -and $_.Length -ge 2 } | Select-Object -Unique | Sort-Object Length -Descending
    foreach ($n in $names) {
        $tok = if ($n -ieq "$env:COMPUTERNAME" -or $n -ieq [Environment]::MachineName -or $n -ieq "$env:USERDOMAIN") { '<PC>' } else { '<USER>' }
        $rx = if ($n.Length -ge 3) { [Regex]::Escape($n) } else { '\b' + [Regex]::Escape($n) + '\b' }
        $t = [Regex]::Replace($t, $rx, $tok, 'IgnoreCase')
    }
    $t = [Regex]::Replace($t, '(?i)[a-z0-9._%+\-]+@[a-z0-9\-]+(\.[a-z0-9\-]+)*\.[a-z]{2,}', '<EMAIL>')
    $t = [Regex]::Replace($t, '(?<!\d)7656\d{13}(?!\d)', '<STEAMID>')
    $t = [Regex]::Replace($t, '(?i)\[U:1:\d+\]', '<STEAMID>')
    $t = [Regex]::Replace($t, '(?<![\d.])(?:(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(?!\d)', '<IP>')
    $t = [Regex]::Replace($t, '(?i)(?<![0-9a-f:])(?:[0-9a-f]{1,4}:){7}[0-9a-f]{1,4}(?![0-9a-f:])', '<IP>')
    return $t
}
function ReadTail($path, $n) { try { return @(Get-Content -LiteralPath $path -Tail $n -ErrorAction Stop) } catch { return @() } }
# Chat and password lines never go in (logs can hold them).
function CleanLog($lines) {
    $keep = New-Object Collections.Generic.List[string]; $drop = 0
    foreach ($l in $lines) { if ("$l" -match '(?i)chat|passw|webhook|token') { $drop++ } else { $keep.Add("$l") } }
    if ($drop) { $keep.Insert(0, "($drop line(s) about chat or passwords left out)") }
    return , $keep.ToArray()
}
function Sha256Text($s) { return ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))) -replace '-', '') }
# One fingerprint for a whole folder (path + file fingerprint of every file, fixed order), so two players compare by line.
function FolderHash($dir) {
    $files = @(Get-ChildItem -LiteralPath $dir -Recurse -File -Force -ErrorAction SilentlyContinue)
    $keys = [string[]]@($files | ForEach-Object { $_.FullName.Substring($dir.Length).TrimStart('\') -replace '\\', '/' })
    $full = [string[]]@($files | ForEach-Object { $_.FullName })
    if ($files.Count -gt 1) { [Array]::Sort($keys, $full, [StringComparer]::OrdinalIgnoreCase) }
    $sb = New-Object Text.StringBuilder
    for ($i = 0; $i -lt $files.Count; $i++) { [void]$sb.Append($keys[$i] + "`t" + (Get-FileHash -LiteralPath $full[$i] -Algorithm SHA256).Hash + "`n") }
    $size = 0; foreach ($f in $files) { $size += $f.Length }
    return @{ sha = (Sha256Text $sb.ToString()); count = $files.Count; mb = [math]::Round($size / 1MB, 1) }
}
function ModIds($dir) {
    $ids = @()
    foreach ($mi in @(Get-ChildItem -LiteralPath $dir -Recurse -Filter 'mod.info' -File -Depth 3 -ErrorAction SilentlyContinue)) {
        foreach ($l in @(Get-Content -LiteralPath $mi.FullName -ErrorAction SilentlyContinue)) { if ($l -match '^\s*id\s*=\s*(.+?)\s*$') { $ids += $Matches[1].TrimStart('\') } }
    }
    return @($ids | Select-Object -Unique)
}
function WorkshopItems($libs) {
    $items = @()
    foreach ($l in $libs) {
        $c = Join-Path $l 'steamapps\workshop\content\108600'
        if (-not (Test-Path -LiteralPath $c)) { continue }
        $times = @{}
        $acf = Join-Path $l 'steamapps\workshop\appworkshop_108600.acf'
        if (Test-Path -LiteralPath $acf) {
            $txt = Get-Content -LiteralPath $acf -Raw; $wi = $txt.IndexOf('WorkshopItemsInstalled'); $we = $txt.IndexOf('WorkshopItemDetails')
            if ($wi -ge 0) {
                $seg = if ($we -gt $wi) { $txt.Substring($wi, $we - $wi) } else { $txt.Substring($wi) }
                foreach ($mm in [Regex]::Matches($seg, '"(\d+)"\s*\{([^{}]*)\}')) {
                    $tu = [Regex]::Match($mm.Groups[2].Value, '"timeupdated"\s*"(\d+)"')
                    if ($tu.Success) { $times[$mm.Groups[1].Value] = [DateTimeOffset]::FromUnixTimeSeconds([long]$tu.Groups[1].Value).UtcDateTime.ToString('yyyy-MM-dd HH:mm') + ' UTC' }
                }
            }
        }
        foreach ($d in @(Get-ChildItem -LiteralPath $c -Directory)) { $items += [pscustomobject]@{ id = $d.Name; ids = @(ModIds (Join-Path $d.FullName 'mods')); updated = $times[$d.Name] } }
    }
    return $items
}
# ZombieBuddy's answers file: only ids, jar fingerprints and yes/no go in the report.
function ApprovalRows($file) {
    $rows = @()
    $stack = New-Object Collections.Stack; $stack.Push((Get-Content -LiteralPath $file -Raw | ConvertFrom-Json))
    while ($stack.Count) {
        $o = $stack.Pop()
        if ($null -eq $o) { continue }
        if ($o -is [Array]) { foreach ($x in $o) { $stack.Push($x) }; continue }
        if ($o -isnot [Management.Automation.PSCustomObject]) { continue }
        $props = @($o.PSObject.Properties)
        $idp = $props | Where-Object { $_.Name -match '^(id|mod_?id|name)$' -and $_.Value -is [string] } | Select-Object -First 1
        if ($idp) {
            $h = $props | Where-Object { $_.Name -match '(?i)hash|sha' } | Select-Object -First 1
            $dp = $props | Where-Object { $_.Name -match '(?i)^(decision|approved|allowed?|state|status)$' } | Select-Object -First 1
            $rows += [pscustomobject]@{ id = $idp.Value; hash = "$(if ($h) { $h.Value })"; decision = "$(if ($dp) { $dp.Value })" }
        }
        foreach ($p in $props) { if ($p.Value -is [Array] -or $p.Value -is [Management.Automation.PSCustomObject]) { $stack.Push($p.Value) } }
    }
    return $rows
}
function SystemText($drive) {
    $L = @()
    try { $os = Get-CimInstance Win32_OperatingSystem; $L += "Windows: $($os.Caption) (build $($os.BuildNumber), $($os.OSArchitecture))"; $L += "RAM: $([math]::Round($os.TotalVisibleMemorySize / 1MB, 1)) GB (free now $([math]::Round($os.FreePhysicalMemory / 1MB, 1)) GB)" } catch { $L += 'Windows: (could not read)' }
    try { foreach ($v in @(Get-CimInstance Win32_VideoController)) { $L += "GPU: $($v.Name) (driver $($v.DriverVersion))" } } catch {}
    if ($drive -match '^[A-Za-z]:$') { try { $dk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$drive'"; $L += "Free disk on the game drive ($drive): $([math]::Round($dk.FreeSpace / 1GB, 1)) GB of $([math]::Round($dk.Size / 1GB, 1)) GB" } catch {} }
    $L += "PowerShell: $($PSVersionTable.PSVersion)"
    return ($L -join "`r`n")
}
function ReadKV($file) { $h = @{}; if (Test-Path -LiteralPath $file) { Get-Content -LiteralPath $file | ForEach-Object { $p = $_ -split '=', 2; if ($p.Count -eq 2) { $h[$p[0]] = $p[1] } } }; return $h }
function TryManifest { if ($script:M) { return $script:M }; try { return (GetManifest $script:PackSel) } catch { return $null } }

function ReportPZ($R) {
    $Bad = $R.wrong
    $m = TryManifest
    if (-not $m) { $Bad.Add('Could not get the server''s list of files (no internet?), so nothing was compared.') }
    $userDir = if ($script:PZ.userDir) { $script:PZ.userDir } elseif ($env:LB_PZ_USERDIR) { $env:LB_PZ_USERDIR } else { Join-Path $env:USERPROFILE 'Zomboid' }
    $found = FindPZGame
    $game = $script:PZ.game
    if (-not $game) { $game = $env:LB_PZ_GAMEDIR }
    if (-not $game) { $gm = Join-Path $script:MemDir 'pz-game.txt'; if (Test-Path $gm) { $game = (Get-Content $gm -Raw).Trim() } }
    if (-not $game) { $game = $found.game }
    if ($game -and -not (Test-Path -LiteralPath (Join-Path $game 'ProjectZomboid64.json'))) { $Bad.Add("The game folder I know ($game) has no ProjectZomboid64.json."); }
    $libs = @($found.libs)
    if ($game -and (Split-Path (Split-Path $game -Parent) -Leaf) -eq 'common') { $libs += (Split-Path (Split-Path (Split-Path $game -Parent) -Parent) -Parent) }
    $libs = @($libs | Where-Object { $_ } | Sort-Object -Unique)

    # game folder, version, loader, start settings
    $G = @("Game folder: $(if ($game) { $game } else { 'NOT FOUND' })")
    $drive = $null
    if (-not $game) { $Bad.Add('The Project Zomboid game folder was not found.') }
    else {
        $drive = $game.Substring(0, 2)
        foreach ($l in $libs) { $acf = Join-Path $l 'steamapps\appmanifest_108600.acf'; if (Test-Path -LiteralPath $acf) { $a = Get-Content -LiteralPath $acf -Raw; $b = [Regex]::Match($a, '"buildid"\s*"(\d+)"').Groups[1].Value; $lu = [Regex]::Match($a, '"LastUpdated"\s*"(\d+)"').Groups[1].Value; $br = [Regex]::Match($a, '"betakey"\s*"([^"]*)"').Groups[1].Value; $G += "Steam build id: $b  (updated $(if ($lu) { [DateTimeOffset]::FromUnixTimeSeconds([long]$lu).UtcDateTime.ToString('yyyy-MM-dd HH:mm') + ' UTC' }))  branch: $(if ($br) { $br } else { 'normal' })" } }
        $jf = Join-Path $game 'ProjectZomboid64.json'
        $hasLine = $false
        if (Test-Path -LiteralPath $jf) {
            $jt = Get-Content -LiteralPath $jf -Raw; $R.files['pz-start-settings.json'] = $jt
            try { $va = @(($jt | ConvertFrom-Json).vmArgs); $G += 'Start settings (vmArgs): ' + ($va -join ' | '); if ($m -and $m.launch_arg) { $hasLine = @($va | Where-Object { $_ -eq $m.launch_arg -or "$_".StartsWith("$($m.launch_arg)=") }).Count -gt 0 } } catch { $G += 'Start settings: could not be read (broken file?)'; $Bad.Add('The game start settings file (ProjectZomboid64.json) is broken.') }
        }
        $G += "Original start settings backup: $(if (Test-Path -LiteralPath "$jf.linggango-beyond.bak") { 'yes' } else { 'no' })"
        $inSteam = $false
        if ($m -and $m.launch_arg) { foreach ($sr in @($found.steam)) { foreach ($lc in @(Get-ChildItem (Join-Path $sr 'userdata\*\config\localconfig.vdf') -ErrorAction SilentlyContinue)) { if ((Get-Content $lc.FullName -Raw) -match [Regex]::Escape($m.launch_arg)) { $inSteam = $true } } } }
        $G += "Java loader line in start settings: $(if ($hasLine) { 'yes' } else { 'no' })    in Steam launch options: $(if ($inSteam) { 'yes' } else { 'no' })"
        if ($m -and $m.launch_arg -and -not $hasLine -and -not $inSteam) { $Bad.Add('The Java loader start line is missing from the game start settings.') }
        $loaders = @($m.files | Where-Object { $_ -and $_.kind -eq 'loader' })
        $lnames = @(@('ZombieBuddy.jar', 'zbNative.dll') + @($loaders | ForEach-Object { $_.name }) | Select-Object -Unique)
        foreach ($n in $lnames) {
            $p = Join-Path $game $n; $want = $loaders | Where-Object { $_.name -eq $n } | Select-Object -First 1
            if (-not (Test-Path -LiteralPath $p)) { $G += "${n}: MISSING"; if ($want) { $Bad.Add("Java loader file $n is missing in the game folder.") }; continue }
            $h = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash; $v = if ($n -like '*.jar') { JarVersion $p } else { $null }
            $G += "${n}: present, $((Get-Item -LiteralPath $p).Length) bytes, sha256 $h$(if ($v) { ", version $v" })"
            if ($want -and $h -ne "$($want.sha256)".ToUpper() -and -not ($v -and $want.version -and (VerNewerOrSame $v $want.version))) { $Bad.Add("Java loader file $n is different from the server's.") }
        }
    }
    $con = Join-Path $userDir 'console.txt'
    if (Test-Path -LiteralPath $con) { $vl = @(Get-Content -LiteralPath $con -TotalCount 400 | Where-Object { $_ -match '(?i)version' -and $_ -match '4\d\.\d' } | Select-Object -First 5); if ($vl) { $G += 'Game version lines from console.txt:'; $G += @($vl | ForEach-Object { "  $_" }) } }
    $R.files['pz-game.txt'] = $G -join "`r`n"

    # Zomboid\mods: one line per folder with its mod ids and one fingerprint
    $where = @{}
    $modsDir = Join-Path $userDir 'mods'
    $ML = @('Folder | mod ids | files | MB | sha256 over all files (compare between players)')
    foreach ($d in @(Get-ChildItem -LiteralPath $modsDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name)) {
        $ids = @(ModIds $d.FullName); $fh = FolderHash $d.FullName
        $ML += "$($d.Name) | $($ids -join ', ') | $($fh.count) | $($fh.mb) | $($fh.sha)"
        foreach ($i in $ids) { if (-not $where[$i]) { $where[$i] = @() }; $where[$i] += "Zomboid\mods\$($d.Name)" }
    }
    $R.files['pz-mods.txt'] = $ML -join "`r`n"
    foreach ($x in @(@('mods\default.txt', 'pz-mods-default.txt'), @('linggango-beyond-files.txt', 'linggango-beyond-files.txt'), @('linggango-beyond-version.txt', 'linggango-beyond-version.txt'), @('linggango-beyond-workshop.txt', 'linggango-beyond-workshop.txt'))) {
        $p = Join-Path $userDir $x[0]; if (Test-Path -LiteralPath $p) { $R.files[$x[1]] = Get-Content -LiteralPath $p -Raw }
    }

    # Steam Workshop folders
    $ws = @(WorkshopItems $libs)
    $WL = @('Workshop id | mod ids | Steam updated | on the server list')
    $listed = @{}; foreach ($w in @($m.workshop)) { if ($w) { $listed["$($w.id)"] = $true } }
    foreach ($w in $ws) {
        $WL += "$($w.id) | $($w.ids -join ', ') | $($w.updated) | $(if ($listed[$w.id]) { 'yes' } else { 'no' })"
        foreach ($i in $w.ids) { if (-not $where[$i]) { $where[$i] = @() }; $where[$i] += "Workshop $($w.id)" }
    }
    $R.files['pz-workshop.txt'] = $WL -join "`r`n"
    $have = @{}; foreach ($w in $ws) { $have[$w.id] = $true }
    $miss = @($listed.Keys | Where-Object { -not $have[$_] } | Sort-Object)
    if ($miss.Count) { $Bad.Add("$($miss.Count) of the server's $($listed.Count) Workshop items are not downloaded yet (normal before the first join): $(@($miss | Select-Object -First 12) -join ', ')$(if ($miss.Count -gt 12) { ', ...' })") }
    $dups = @($where.Keys | Where-Object { @($where[$_]).Count -gt 1 } | Sort-Object)
    foreach ($i in @($dups | Select-Object -First 10)) { $Bad.Add("Mod id $i is in more than one place: $(@($where[$i]) -join ', ')") }

    # our own files against the server's list
    $hs = ReadKV (Join-Path $userDir 'linggango-beyond-files.txt')
    if ($m) {
        foreach ($f in @($m.files | Where-Object { $_ -and $_.kind -eq 'folder' -and $_.root })) {
            if (-not (Test-Path -LiteralPath (Join-Path $userDir (Join-Path $f.dest $f.root)))) { $Bad.Add("Our mod $($f.root) is missing (Zomboid\mods\$($f.root)).") }
            elseif ($hs[$f.id] -ne "$($f.sha256)".ToUpper()) { $Bad.Add("Our mod $($f.root) is not the server's version.") }
        }
        foreach ($r in @($m.removals | Where-Object { $_ })) { $rp = Join-Path $userDir ($r.path -replace '/', '\'); if (Test-Path $rp) { $Bad.Add("Old mod $($r.path) should be gone but is still there.") } }
        $vf = Join-Path $userDir 'linggango-beyond-version.txt'; $hv = if (Test-Path $vf) { (Get-Content $vf -Raw).Trim() } else { 'none' }
        if ($hv -ne $m.version) { $Bad.Add("Our files are version $hv, the newest is $($m.version).") }
    }

    # Java mod answers (ZombieBuddy)
    $zb = if ($env:LB_ZB_DIR) { $env:LB_ZB_DIR } else { Join-Path $env:USERPROFILE '.zombie_buddy' }
    $af = Join-Path $zb 'mod_approvals.json'
    if (Test-Path -LiteralPath $af) {
        try {
            $ar = @(ApprovalRows $af)
            $R.files['pz-java-approvals.txt'] = (@('Java mod | jar sha256 | decision') + @($ar | ForEach-Object { "$($_.id) | $($_.hash) | $($_.decision)" })) -join "`r`n"
            foreach ($a in $ar) { if ($a.decision -match '^(?i)(false|deny|denied|no|0|blocked)$') { $Bad.Add("Java mod $($a.id) was DENIED and remembered, so it never loads.") } }
        } catch { $R.files['pz-java-approvals.txt'] = 'could not be read' }
    } else { $R.files['pz-java-approvals.txt'] = 'no answers file yet (the game has not asked about Java mods yet)' }
    # the server's Java add-ons vs this PC (v12): approved / pending (missing, different jar) / denied
    if ($m -and @($m.java_approvals | Where-Object { $_ }).Count) {
        $zr = ZBRead $af
        $rows = @(PZJavaStatus $m $userDir $libs $zr.mods); $c = PZJavaCounts $rows
        $byF = Join-Path $script:MemDir 'pz-java-approved-by-updater.txt'
        $by = @{}; if (Test-Path $byF) { Get-Content $byF | ForEach-Object { $by["$_".Trim()] = $true } }
        $byUs = @($rows | Where-Object { $_.state -eq 'already' -and $by[$_.hash] }).Count
        $jv = $script:PZ.jv
        $line = "Java add-ons ($($c.total) on the server's list): $($c.already) approved ($byUs of them by the updater$(if ($jv -and $jv.approvedNow) { ", $($jv.approvedNow) this run" })), $($c.missing) not downloaded yet, $($c.different) different version from the server's, $($c.ready) here but not approved, $($c.denied) denied."
        if (-not $zr.ok) { $line += ' The answers file could not be read.' }
        if ($jv) { $line += " This run: answer $(if ($jv.answer) { $jv.answer } else { 'none' })$(if ($jv.note) { ", $($jv.note)" })." }
        $R.notes.Add($line)
        foreach ($jr in @($rows | Where-Object { $_.state -eq 'different' } | Select-Object -First 8)) { $Bad.Add("Java add-on $($jr.id) is a different version from the server's (the game will ask about it).") }
        $R.files['pz-java-status.txt'] = (@($line, '', 'Java add-on | workshop id | state | server jar sha256') + @($rows | ForEach-Object { "$($_.id) | $($_.wid) | $($_.state) | $($_.hash)" })) -join "`r`n"
    }

    # logs (chat and password lines left out; no saves, server settings, server list, players.db)
    if (Test-Path -LiteralPath $con) { $R.logs['pz-console-tail.txt'] = CleanLog (ReadTail $con 3000) }
    $logDir = Join-Path $userDir 'Logs'
    $since = (Get-Date).AddDays(-2)
    $lf = @(Get-ChildItem -LiteralPath $logDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt $since -and $_.Extension -match '^\.(txt|log)$' -and $_.Name -match '(?i)debuglog|console' -and $_.Name -notmatch '(?i)chat|user|admin|pvp|perk|cmd|item|map|safehouse|clientaction|player' } | Sort-Object LastWriteTime -Descending | Select-Object -First 8)
    foreach ($f in $lf) { $R.logs["logs/$($f.Name)"] = CleanLog (ReadTail $f.FullName 1500) }
    return $drive
}

function ReportMC($R) {
    $Bad = $R.wrong
    $inst = $script:MC.inst
    if (-not $inst) { $mem = Join-Path $script:MemDir $script:PackSel.mem; if (Test-Path $mem) { $inst = (Get-Content $mem -Raw).Trim() } }
    if (-not $inst) { $p = @(FindProfiles $script:PackSel); if ($p.Count -eq 1) { $inst = $p[0].FullName } }
    if (-not $inst -or -not (Test-Path -LiteralPath (Join-Path $inst 'mods'))) { $Bad.Add("Could not find the $($script:PackSel.title) pack folder."); return $null }
    $m = TryManifest
    $ML = @("Pack folder: $inst", "Pack version: yours $($script:MC.myPack)  server $($script:MC.srvPack)", '', 'mods file | bytes | sha256')
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $inst 'mods') -File -ErrorAction SilentlyContinue | Sort-Object Name)) { $ML += "$($f.Name) | $($f.Length) | $((Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash)" }
    $R.files['mc-mods.txt'] = $ML -join "`r`n"
    foreach ($x in 'linggango-beyond-files.txt', 'linggango-beyond-version.txt') { $p = Join-Path $inst $x; if (Test-Path -LiteralPath $p) { $R.files[$x] = Get-Content -LiteralPath $p -Raw } }
    $ll = Join-Path $inst 'logs\latest.log'; if (Test-Path -LiteralPath $ll) { $R.logs['mc-latest-log-tail.txt'] = CleanLog (ReadTail $ll 2000) }
    $cr = @(Get-ChildItem -LiteralPath (Join-Path $inst 'crash-reports') -File -Filter '*.txt' -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt (Get-Date).AddDays(-2) } | Sort-Object LastWriteTime -Descending | Select-Object -First 1)
    foreach ($c in $cr) { $R.logs["mc-crash-$($c.Name)"] = CleanLog (ReadTail $c.FullName 1500) }
    if ($m) {
        foreach ($f in @($m.files | Where-Object { $_ })) {
            $p = if ($f.kind -eq 'mod') { Join-Path $inst "mods\$($f.name)" } elseif ($f.kind -eq 'file') { Join-Path $inst (Join-Path $f.dest $f.name) } else { $null }
            if (-not $p) { continue }
            if (-not (Test-Path -LiteralPath $p)) { $Bad.Add("Our file $($f.name) is missing.") }
            elseif ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ne "$($f.sha256)".ToUpper()) { $Bad.Add("Our file $($f.name) is not the server's version.") }
        }
        foreach ($r in @($m.removals | Where-Object { $_ })) { $rp = Join-Path $inst ($r.path -replace '/', '\'); if (@(Get-ChildItem (Split-Path $rp) -Filter (Split-Path $rp -Leaf) -ErrorAction SilentlyContinue).Count) { $Bad.Add("Old file $($r.path) should be gone but is still there.") } }
    } else { $Bad.Add('Could not get the server''s list of files (no internet?), so nothing was compared.') }
    if ($script:MC.myPack -and $script:MC.srvPack -and $script:MC.myPack -ne $script:MC.srvPack) { $Bad.Add("Pack version: yours $($script:MC.myPack), the server's $($script:MC.srvPack).") }
    return $inst.Substring(0, 2)
}

function BuildReport($label) {
    $R = @{ files = New-Object Collections.Specialized.OrderedDictionary; logs = New-Object Collections.Specialized.OrderedDictionary; wrong = New-Object Collections.Generic.List[string]; notes = New-Object Collections.Generic.List[string] }
    $title = if ($script:PackSel) { $script:PackSel.title } else { '(no game picked)' }
    $drive = $null
    try {
        if ($script:PackSel -and $script:PackSel.type -eq 'pz') { $drive = ReportPZ $R }
        elseif ($script:PackSel) { $drive = ReportMC $R }
    } catch { $R.files['report-errors.txt'] = "Part of the report failed: $($_.Exception.Message)`r`n$($_.ScriptStackTrace)" }
    try { $R.files['system.txt'] = SystemText $drive } catch {}
    if ($script:ErrorDetail) { $R.files['error-details.txt'] = $script:ErrorDetail }
    if ($script:LogFile -and (Test-Path $script:LogFile)) { $R.logs['updater-this-run.txt'] = CleanLog (ReadTail $script:LogFile 2000) }
    $status = if ($script:Problem) { 'PROBLEM' } else { 'OK' }
    $S = @('Linggango Beyond check-up report', '',
        "Player: $label", "Game: $title", "Updater: v$UpdaterVersion", "Made: $(Get-Date -Format 'yyyy-MM-dd HH:mm') (player's clock)",
        "This run: $status$(if ($script:Problem) { ' - ' + $script:Problem })", '')
    if ($R.wrong.Count) { $S += 'THINGS THAT LOOK WRONG:'; $S += @($R.wrong | ForEach-Object { "- $_" }) } else { $S += 'Nothing looks wrong compared with the server''s list.' }
    if ($R.notes.Count) { $S += ''; $S += @($R.notes) }
    $S += @('', 'To compare two players: open the same file from both reports (pz-mods.txt, pz-workshop.txt, pz-game.txt,',
        'mc-mods.txt) and look for lines that differ. Names, user folders, PC name, IP / e-mail / Steam ids are blanked out.')
    $R.files.Insert(0, 'SUMMARY.txt', ($S -join "`r`n"))
    $msg = "**Linggango check-up** | player **$label** | $title | updater v$UpdaterVersion | **$status**"
    if ($script:Problem) { $msg += "`n$($script:Problem)" }
    if ($R.wrong.Count) { $msg += "`n" + (@($R.wrong | Select-Object -First 8 | ForEach-Object { "- $_" }) -join "`n"); if ($R.wrong.Count -gt 8) { $msg += "`n(+$($R.wrong.Count - 8) more in SUMMARY.txt)" } } else { $msg += "`nNothing looks wrong compared with the server's list." }
    foreach ($n in $R.notes) { $msg += "`n$n" }
    $msg = Scrub $msg; if ($msg.Length -gt 1900) { $msg = $msg.Substring(0, 1900) + ' ...' }
    $R.message = $msg
    return $R
}
function PackZip($files) {
    Add-Type -AssemblyName System.IO.Compression
    $ms = New-Object IO.MemoryStream
    $z = New-Object IO.Compression.ZipArchive($ms, [IO.Compression.ZipArchiveMode]::Create, $true)
    foreach ($k in @($files.Keys)) {
        $name = (Scrub "$k") -replace '[^A-Za-z0-9 _.\-/]', '_'
        $w = New-Object IO.StreamWriter($z.CreateEntry($name, [IO.Compression.CompressionLevel]::Optimal).Open(), (New-Object Text.UTF8Encoding $false))
        $w.Write((Scrub ([string]$files[$k]))); $w.Close()
    }
    $z.Dispose()
    return , $ms.ToArray()
}
# Stay under Discord's file limit: shorter logs first, then drop the biggest log.
function BuildZip($R) {
    $cap = 3000; $logs = $R.logs
    while ($true) {
        $all = New-Object Collections.Specialized.OrderedDictionary
        foreach ($k in @($R.files.Keys)) { $all[$k] = $R.files[$k] }
        foreach ($k in @($logs.Keys)) { $lines = @($logs[$k]); $all[$k] = (@($lines | Select-Object -Last $cap) -join "`r`n") }
        $bytes = PackZip $all
        if ($bytes.Length -le 7.5MB) { return , $bytes }
        if ($cap -gt 250) { $cap = [int]($cap / 2); continue }
        if ($logs.Count -eq 0) { return , $bytes }
        $big = @($logs.Keys | Sort-Object { (@($logs[$_]) -join "`n").Length } -Descending)[0]
        $logs.Remove($big); $R.files["left-out-$big.txt"] = 'This log was left out to keep the report small.'
    }
}
function ReportUrlOk($v) {
    $u = $null
    if (-not [Uri]::TryCreate($v, [UriKind]::Absolute, [ref]$u)) { return $false }
    if ($u.UserInfo) { return $false }
    if ($u.Scheme -eq 'https' -and ($u.Host -eq 'discord.com' -or $u.Host -eq 'discordapp.com') -and $u.IsDefaultPort -and $u.AbsolutePath -match '^/api/webhooks/\d+/[A-Za-z0-9_\-]+/?$' -and $u.Query -match '^(\?((wait=true|thread_id=\d+)&?)+)?$') { return $true }
    if ($env:LB_TEST -eq '1' -and $u.Scheme -eq 'http' -and $u.Host -eq '127.0.0.1') { return $true }
    return $false
}
# The ONLY places a report address may come from: LB_REPORT_URL, LB_REPORT_URLFILE (tests) or report-url.txt in the repo.
function GetReportUrl {
    $v = $null
    try {
        if ($env:LB_REPORT_URL) { $v = $env:LB_REPORT_URL }
        elseif ($env:LB_REPORT_URLFILE) { if (Test-Path -LiteralPath $env:LB_REPORT_URLFILE) { $v = Get-Content -LiteralPath $env:LB_REPORT_URLFILE -Raw } }
        else { $v = "$(Invoke-RestMethod -Uri ($RawBase + 'report-url.txt?t=' + [DateTime]::UtcNow.Ticks) -Headers $UA -UseBasicParsing -TimeoutSec 20)" }
    } catch { return $null }
    $v = (("$v" -split "`n") | Where-Object { $_.Trim() } | Select-Object -First 1)
    $v = "$v".Trim()
    if (-not $v -or $v -match 'PLACEHOLDER') { return $null }
    if (ReportUrlOk $v) { return $v }
    return $null
}
function PostReport($url, $msg, [byte[]]$bytes, $name) {
    Add-Type -AssemblyName System.Net.Http
    $h = New-Object Net.Http.HttpClientHandler; $h.AllowAutoRedirect = $false
    $c = New-Object Net.Http.HttpClient($h); $c.Timeout = [TimeSpan]::FromSeconds(90)
    try {
        $c.DefaultRequestHeaders.UserAgent.ParseAdd('linggango-beyond-updater'); $c.DefaultRequestHeaders.ExpectContinue = $false
        $mp = New-Object Net.Http.MultipartFormDataContent
        $json = @{ username = 'PZ check-up'; content = $msg; allowed_mentions = @{ parse = @() } } | ConvertTo-Json -Compress -Depth 4
        $mp.Add((New-Object Net.Http.StringContent($json, [Text.Encoding]::UTF8, 'application/json')), 'payload_json')
        $fc = [Net.Http.ByteArrayContent]::new($bytes); $fc.Headers.ContentType = [Net.Http.Headers.MediaTypeHeaderValue]::Parse('application/zip')
        $mp.Add($fc, 'files[0]', $name)
        $r = $c.PostAsync($url, $mp).GetAwaiter().GetResult()
        if (-not $r.IsSuccessStatusCode) { throw "report not accepted ($([int]$r.StatusCode))" }
    } finally { $c.Dispose() }
}
function SaveOnDesktop([byte[]]$bytes, $name) {
    $desk = if ($env:LB_DESKTOP) { $env:LB_DESKTOP } else { [Environment]::GetFolderPath('Desktop') }
    if (-not $desk -or -not (Test-Path -LiteralPath $desk)) { $desk = Join-Path $env:USERPROFILE 'Desktop'; New-Item -ItemType Directory -Force $desk | Out-Null }
    $p = Join-Path $desk $name
    [IO.File]::WriteAllBytes($p, $bytes)
    # keep only the newest 3 of our own report files there
    Get-ChildItem -LiteralPath $desk -Filter 'linggango-report-*.zip' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -Skip 3 | Remove-Item -Force -ErrorAction SilentlyContinue
    return $p
}
function SendReport {
    $label = GetLabel
    $url = GetReportUrl
    if ($url) { Write-Host '  Sending a small check-up report to the host (game logs and mod list; names and addresses blanked out).' }
    else { Write-Host '  Making a small check-up report for the host (game logs and mod list; names and addresses blanked out).' }
    StopLog
    $R = BuildReport $label
    $bytes = BuildZip $R
    $name = "linggango-report-$(Get-Date -Format 'yyyyMMdd-HHmm').zip"
    if ($url) {
        try { PostReport $url $R.message $bytes $name; $script:ReportLine = 'The host got a check-up report.'; Write-Host '  Sent. The host has it.' -ForegroundColor Green; return }
        catch { $script:ErrorDetail = "$($script:ErrorDetail)`r`nSending the report failed: $($_.Exception.Message)" }
    }
    $p = SaveOnDesktop $bytes $name
    $script:ReportLine = "Check-up report saved on your Desktop: $name"
    if ($url) { Write-Host "  Could not send it. It is saved on your Desktop instead: $name" -ForegroundColor Yellow } else { Write-Host "  Saved on your Desktop: $name" }
}

# ---------------- run ----------------
function StartLog {
    if ($global:LBLogging) { return }
    $script:LogFile = Join-Path $env:TEMP ('linggango-beyond-run-' + [guid]::NewGuid().ToString('N') + '.txt')
    try { Start-Transcript -Path $script:LogFile -Force | Out-Null; $global:LBLogging = $true } catch { $script:LogFile = $null }
}
function StopLog { if ($global:LBLogging) { try { Stop-Transcript | Out-Null } catch {}; $global:LBLogging = $false } }
function PlainError($e) {
    $msg = "$($e.Exception.Message)"
    if ($msg.StartsWith('LBPROBLEM:')) { return $msg.Substring(10) }
    $x = $e.Exception
    while ($x) {
        $tn = $x.GetType().FullName
        if ($tn -in 'System.Net.WebException', 'System.Net.Http.HttpRequestException', 'System.Net.Sockets.SocketException') { return 'Could not download from the internet. Check your internet, then run this again.' }
        if ($x -is [UnauthorizedAccessException]) { return 'Windows did not allow a file to be changed. Close the game, then run this again.' }
        if ($x -is [IO.IOException] -and $x.Message -match 'used by another process') { return 'A game file is in use. Close the game, then run this again.' }
        if ($x -is [IO.IOException] -and $x.Message -match 'not enough space|disk is full') { return 'Your disk is full. Free some space, then run this again.' }
        $x = $x.InnerException
    }
    return 'The updater hit an error it did not expect. The details are in the report for the host.'
}
function ErrorText($e) {
    $t = "$($e.Exception.GetType().FullName): $($e.Exception.Message)`r`n$($e.InvocationInfo.PositionMessage)`r`n$($e.ScriptStackTrace)"
    $x = $e.Exception.InnerException; while ($x) { $t += "`r`nInner: $($x.GetType().FullName): $($x.Message)"; $x = $x.InnerException }
    return $t
}
function FinalBlock {
    Write-Host ''
    $bar = '  ' + ('=' * 56)
    if ($script:Problem) {
        Write-Host $bar -ForegroundColor Red
        Write-Host '    SOMETHING WENT WRONG' -ForegroundColor Red
        Write-Host $bar -ForegroundColor Red
        Write-Host "  $($script:Problem)" -ForegroundColor Red
        if ($script:ReportLine) { Write-Host "  $($script:ReportLine)" }
        return
    }
    Write-Host $bar -ForegroundColor Green
    Write-Host '    ALL DONE' -ForegroundColor Green
    Write-Host $bar -ForegroundColor Green
    if ($script:Action -eq 'report') { if ($script:ReportLine) { Write-Host "  $($script:ReportLine)" }; return }
    if ($script:Done -eq 'pz') {
        Write-Host '  WHAT TO DO NOW:' -ForegroundColor Green
        $n = 1
        Write-Host "    $n. Start Project Zomboid from Steam."; $n++
        $jv = $script:PZ.jv; $jc = if ($jv -and $jv.rows) { PZJavaCounts $jv.rows } else { $null }
        $jLeft = if ($jc) { $jc.ready + $jc.different + $jc.missing } else { @($script:PZ.java).Count }
        if ($jLeft -gt 0) { Write-Host "    $n. If a box asks about Java mods: click Yes, tick ""save decisions"". Never pick deny."; $n++ }
        if ($script:PZ.addr) { Write-Host "    $n. Click Join, add the server: $($script:PZ.addr)" -ForegroundColor Cyan } else { Write-Host "    $n. Click Join and add the server (ask the host for the address)." }
        $n++
        Write-Host "    $n. The first join downloads a lot of mods. Just wait, it can take a while."
        if ($jc -and $jv.consent -and ($jc.missing + $jc.different) -gt 0) { $n++; Write-Host "    $n. After that first join: close the game and run this updater once more (it approves the rest)." }
    } elseif ($script:Done -eq 'mc') {
        Write-Host '  WHAT TO DO NOW:' -ForegroundColor Green
        Write-Host "    1. Start $($script:PackSel.title) from CurseForge as normal."
        Write-Host '    2. Join the server like always.'
    }
    if ($script:ReportLine) { Write-Host "  ($($script:ReportLine))" -ForegroundColor DarkGray }
}

function Main {
    Write-Host ''
    Write-Host '  LINGGANGO BEYOND - updater' -ForegroundColor Yellow
    if ($script:Auto) { Write-Host '  (auto mode: no questions)' }
    Write-Host ''
    $script:MemDir = if ($env:LB_MEMDIR) { $env:LB_MEMDIR } else { Join-Path $env:APPDATA 'LinggangoBeyond' }; New-Item -ItemType Directory -Force $script:MemDir | Out-Null
    $lastFile = Join-Path $script:MemDir 'last-pack.txt'
    $last = if (Test-Path $lastFile) { (Get-Content $lastFile -Raw).Trim() } else { '' }
    $def = 1; for ($i = 0; $i -lt $Packs.Count; $i++) { if ($Packs[$i].key -eq $last) { $def = $i + 1 } }
    $null = GetLabel -Ask
    $opts = @(); for ($i = 0; $i -lt $Packs.Count; $i++) { $opts += @{ n = $i + 1; words = $Packs[$i].words } }
    $choice = $null
    if ($env:LB_PACK) { if ($env:LB_PACK -eq 'report') { $choice = 4 } else { for ($i = 0; $i -lt $Packs.Count; $i++) { if ($Packs[$i].key -eq $env:LB_PACK) { $choice = $i + 1 } } } }
    if (-not $choice -and $script:Auto) { if (-not $last) { Fail 'Auto mode needs one normal run first, so it knows which game to update.' }; $choice = $def }
    if (-not $choice) {
        Write-Host '  What do you want to do?'
        for ($i = 0; $i -lt $Packs.Count; $i++) { Write-Host "    [$($i + 1)] Update $($Packs[$i].title)" }
        Write-Host "    [$($Packs.Count + 1)] Something is broken - send a report to the host"
        $choice = AskChoice "Type a number and press Enter (just Enter = $def)" ($opts + @(@{ n = $Packs.Count + 1; words = $ReportWords })) $def
    }
    if ($choice -eq $Packs.Count + 1) {
        $script:Action = 'report'
        $rc = $def
        if (-not $script:Auto) {
            Write-Host ''
            Write-Host '  Which game has the problem?'
            for ($i = 0; $i -lt $Packs.Count; $i++) { Write-Host "    [$($i + 1)] $($Packs[$i].title)" }
            $rc = AskChoice "Type a number and press Enter (just Enter = $def)" $opts $def
        }
        $script:PackSel = $Packs[$rc - 1]
        return
    }
    $script:PackSel = $Packs[$choice - 1]; Set-Content $lastFile $script:PackSel.key
    Write-Host ''
    if ($script:PackSel.type -eq 'pz') { UpdatePZ } else { UpdateMC }
}

StartLog
try { Main } catch {
    if ("$($_.Exception.Message)" -eq 'LBRERUN') { $script:Rerun = $true }
    else { $script:Problem = PlainError $_; $script:ErrorDetail = ErrorText $_ }
}
if ($script:Rerun) { StopLog; $t = Get-Content -Raw -LiteralPath $Self; Invoke-Expression $t.Substring($t.IndexOf('#PS' + 'START')); return }
# Report: every Project Zomboid run, every run that ended in a problem, and menu choice 4.
if ($env:LB_NO_REPORT -eq '1') { Write-Host ''; Write-Host '  (no check-up report: LB_NO_REPORT is set)' -ForegroundColor DarkGray }
elseif ($script:Done -ne 'detect' -and ($script:Action -eq 'report' -or $script:Problem -or ($script:PackSel -and $script:PackSel.type -eq 'pz'))) {
    Write-Host ''
    try { SendReport } catch { $script:ReportLine = 'Could not make the check-up report.'; Write-Host "  $($script:ReportLine)" -ForegroundColor Yellow }
}
StopLog
FinalBlock
