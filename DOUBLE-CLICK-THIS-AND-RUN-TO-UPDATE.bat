@echo off
title Linggango Beyond updater
powershell -NoProfile -ExecutionPolicy Bypass -Command "$env:LB_SELF = '%~f0'; $env:LB_ARGS = '%*'; $s = Get-Content -Raw -LiteralPath '%~f0'; $i = $s.IndexOf('#PS' + 'START'); Invoke-Expression $s.Substring($i)"
echo.
pause
exit /b
#PSSTART
# Linggango Beyond updater: installs what our servers need on top of the official CurseForge packs
# (Linggango, All the Mods 9 Expert). The pack itself always comes from CurseForge.
# It only touches what the release's manifest lists: mods it names, folders and files it names, removals it names,
# and one-value config fixes. Everything stays inside that pack's profile folder.
# Project Zomboid (third choice): the ZombieBuddy loader files in the game folder plus one line in
# ProjectZomboid64.json (backed up once), our own mods in Zomboid\mods, removals it names. Workshop mods are
# only downloaded (with SteamCMD) when the player asks for it (menu choice or -ForceWorkshop).
# Test switches (environment): LB_PACK, LB_MEMDIR, LB_MANIFEST (local manifest file), LB_LOCALFILES (folder with
# release files), LB_PZ_GAMEDIR, LB_PZ_USERDIR, LB_PZ_SERVERFILE, LB_PZ_WORKSHOP (skip|force), LB_STEAMCMD_DIR, LB_PZ_DETECTONLY.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$RelBase = 'https://github.com/dariuskmoore1-ux/linggango-beyond/releases/latest/download/'
$RawBase = 'https://raw.githubusercontent.com/dariuskmoore1-ux/linggango-beyond/main/'
# One row per pack this updater can look after. addon/file = the pack's official CurseForge ids (used only to
# ask the CurseForge app to install the pack the first time).
$Packs = @(
    @{ key = 'linggango'; title = 'Linggango'; match = '*Linggango*'; manifest = 'manifest.json'; serverpack = 'server-pack.txt'; addon = 1343057; mem = 'instance.txt' },
    @{ key = 'atm9e'; title = 'All the Mods 9 Expert'; match = '*All the Mods 9 Expert*'; manifest = 'manifest-atm9e.json'; serverpack = 'server-pack-atm9e.txt'; addon = 1769568; mem = 'instance-atm9e.txt' },
    @{ key = 'pz'; title = 'Project Zomboid'; type = 'pz'; manifest = 'manifest-pz.json'; serverfile = 'server-pz.txt' }
)
$UA = @{ 'User-Agent' = 'linggango-beyond-updater'; 'Cache-Control' = 'no-cache'; 'Pragma' = 'no-cache' }
$UpdaterVersion = 10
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
function FindPZGame {
    $roots = @()
    foreach ($k in 'HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'HKLM:\SOFTWARE\Valve\Steam') {
        try { $p = Get-ItemProperty $k -ErrorAction Stop; foreach ($v in @($p.SteamPath, $p.InstallPath)) { if ($v) { $roots += [IO.Path]::GetFullPath(($v -replace '/', '\')) } } } catch {}
    }
    $roots = @($roots | Sort-Object -Unique)
    $libs = @()
    foreach ($r in $roots) {
        $libs += $r
        $vdf = Join-Path $r 'steamapps\libraryfolders.vdf'
        if (Test-Path $vdf) { foreach ($mm in [Regex]::Matches((Get-Content $vdf -Raw), '"path"\s+"([^"]+)"')) { $libs += ($mm.Groups[1].Value -replace '\\\\', '\') } }
    }
    foreach ($l in @($libs | Sort-Object -Unique)) {
        $acf = Join-Path $l 'steamapps\appmanifest_108600.acf'
        $dir = 'ProjectZomboid'
        if (Test-Path $acf) { $im = [Regex]::Match((Get-Content $acf -Raw), '"installdir"\s+"([^"]+)"'); if ($im.Success) { $dir = $im.Groups[1].Value } }
        $g = Join-Path $l "steamapps\common\$dir"
        if (Test-Path (Join-Path $g 'ProjectZomboid64.json')) { return @{ game = $g; steam = $roots } }
    }
    return @{ game = $null; steam = $roots }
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
    if (-not (Test-Path $jf)) { throw "ProjectZomboid64.json is missing in $game. In Steam: Project Zomboid > Properties > Installed Files > Verify." }
    $bytes = [IO.File]::ReadAllBytes($jf)
    $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $txt = [IO.File]::ReadAllText($jf)
    $before = @(($txt | ConvertFrom-Json).vmArgs)
    if (@($before | Where-Object { $_ -eq $arg -or "$_".StartsWith("$arg=") }).Count -gt 0) { Write-Host '  Game start settings: ZombieBuddy line already there'; return $false }
    $mm = [Regex]::Match($txt, '"vmArgs"\s*:\s*\[(\s*)')
    if (-not $mm.Success) { throw 'ProjectZomboid64.json has no vmArgs list. Nothing was changed.' }
    $rest = $txt.Substring($mm.Index + $mm.Length)
    $ins = if ($rest.StartsWith(']')) { '"' + $arg + '"' } else { '"' + $arg + '",' + $mm.Groups[1].Value }
    $new = $txt.Substring(0, $mm.Index + $mm.Length) + $ins + $rest
    $after = @(($new | ConvertFrom-Json).vmArgs)
    $ok = ($after.Count -eq $before.Count + 1) -and ($after[0] -eq $arg) -and ((@($after | Select-Object -Skip 1) -join "`n") -ceq ($before -join "`n"))
    if (-not $ok) { throw 'Could not add the ZombieBuddy line safely. Nothing was changed.' }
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
    if ((Get-FileHash $out -Algorithm SHA256).Hash -ne "$($f.sha256)".ToUpper()) { throw "Download of $($f.name) was damaged (fingerprint mismatch). Nothing was changed. Try again." }
    return $out
}

function UpdatePZ($memDir) {
    # 1. Game folder (Steam lookup, remembered) and the user folder (Zomboid)
    $userDir = if ($env:LB_PZ_USERDIR) { $env:LB_PZ_USERDIR } else { Join-Path $env:USERPROFILE 'Zomboid' }
    $gameMem = Join-Path $memDir 'pz-game.txt'
    $game = $env:LB_PZ_GAMEDIR; $steamRoots = @()
    if (-not $game) {
        if (Test-Path $gameMem) { $game = (Get-Content $gameMem -Raw).Trim(); if (-not (Test-Path (Join-Path $game 'ProjectZomboid64.json'))) { $game = $null } }
        $found = FindPZGame; $steamRoots = @($found.steam)
        if (-not $game) { $game = $found.game }
        if ($env:LB_PZ_DETECTONLY) { Write-Host "  Detected game folder: $game"; Write-Host "  Steam folder(s): $($steamRoots -join ', ')"; return }
        if (-not $game) {
            Write-Host '  Could not find Project Zomboid automatically.'
            Write-Host '  In Steam: right-click Project Zomboid > Manage > Browse local files, and copy that folder''s path.'
            $game = "$(Read-Host '  Paste the game folder path and press Enter')".Trim().Trim('"')
        }
        if (-not $game -or -not (Test-Path (Join-Path $game 'ProjectZomboid64.json'))) { Fail 'That is not the Project Zomboid game folder (no ProjectZomboid64.json in it).'; return }
        Set-Content $gameMem $game
    }
    Write-Host "  Game folder: $game"
    Write-Host "  Zomboid folder: $userDir"
    New-Item -ItemType Directory -Force (PZSafe $userDir 'mods') | Out-Null

    # 2. The game must be closed
    $gq = [Regex]::Escape($game.TrimEnd('\'))
    $running = Get-CimInstance Win32_Process -Filter "Name='ProjectZomboid64.exe' OR Name='java.exe' OR Name='javaw.exe'" -ErrorAction SilentlyContinue | Where-Object { "$($_.ExecutablePath) $($_.CommandLine)" -match $gq }
    if ($running) { Fail 'Project Zomboid is open. Close it, then run this again.'; return }

    # 3. Newest version (and a newer updater, if any)
    $m = if ($env:LB_MANIFEST) { Get-Content $env:LB_MANIFEST -Raw | ConvertFrom-Json } else { Invoke-RestMethod -Uri ($RelBase + $PackSel.manifest + '?t=' + [DateTime]::UtcNow.Ticks) -Headers $UA -UseBasicParsing }
    if ($m.updater_version -and [int]$m.updater_version -gt $UpdaterVersion -and $m.updater_url -and $Self) {
        Write-Host '  Updating the updater itself...'
        $new = Join-Path $env:TEMP 'Update-Linggango.new.bat'
        Invoke-WebRequest -Uri $m.updater_url -OutFile $new -Headers $UA -UseBasicParsing
        if ((Get-FileHash $new -Algorithm SHA256).Hash -ne $m.updater_sha256.ToUpper()) { throw 'Updater download was damaged. Try again.' }
        Copy-Item $new $Self -Force
        Write-Host '  Done. Running the new updater...'; Write-Host ''
        $env:LB_PACK = 'pz'; $t = Get-Content -Raw -LiteralPath $Self; Invoke-Expression $t.Substring($t.IndexOf('#PS' + 'START')); return
    }
    $verFile = Join-Path $userDir 'linggango-beyond-version.txt'
    $have = if (Test-Path $verFile) { (Get-Content $verFile -Raw).Trim() } else { 'none' }
    Write-Host "  You have: $have    Latest: $($m.version)"
    if ($have -ne $m.version -and $m.notes) { Write-Host "  What's new: $($m.notes)" }

    # 4. Workshop mods: normally the game downloads them when you join. Option 2 fetches them now with SteamCMD.
    $ws = "$env:LB_PZ_WORKSHOP"
    if ("$env:LB_ARGS" -match '(?i)-ForceWorkshop') { $ws = 'force' }
    if (-not $ws -and @($m.workshop).Count -gt 0) {
        Write-Host ''
        Write-Host '  Steam Workshop mods for this server:'
        Write-Host '    [1] Let the game download them when I join (normal)'
        Write-Host '    [2] Download them now with SteamCMD (only if the game''s download keeps failing)'
        $wa = Read-Host '  Type a number and press Enter (just Enter = 1)'
        $ws = if ($wa -eq '2') { 'force' } else { 'skip' }
    }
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
            if ($skipJson) { Write-Host '  ZombieBuddy is already in your Steam launch options - start settings file left alone.' }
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

    # 9. Workshop mods now, if asked
    if ($ws -eq 'force') { Write-Host ''; $n = PZForceWorkshop $m $userDir; Write-Host "  Workshop copies in Zomboid\mods: $n" }

    # 10. What to expect, and where to join
    Write-Host ''
    if ($changes -eq 0) { Write-Host "  Our files: already up to date (version $($m.version))." -ForegroundColor Green } else { Write-Host "  Done! You're on version $($m.version)." -ForegroundColor Green }
    $jm = @($m.java_mods | Where-Object { $_ })
    if ($jm.Count) {
        Write-Host ''
        Write-Host '  The game will ask you once to approve these Java mods (a ZombieBuddy box at start):' -ForegroundColor Yellow
        foreach ($j in $jm) { Write-Host "    - $j" -ForegroundColor Yellow }
        Write-Host '  Click Yes, then choose to remember it. Never pick "deny" and remember: that blocks the mod for good.' -ForegroundColor Yellow
        Write-Host '  After a Workshop update of one of these, the box shows again. That is normal.' -ForegroundColor Yellow
    }
    $addr = $null
    try { $addr = if ($env:LB_PZ_SERVERFILE) { (Get-Content $env:LB_PZ_SERVERFILE -Raw) } else { "$(Invoke-RestMethod -Uri ($RawBase + $PackSel.serverfile + '?t=' + [DateTime]::UtcNow.Ticks) -Headers $UA -UseBasicParsing)" } } catch {}
    $addr = "$addr".Trim()
    Write-Host ''
    if (-not $addr -or $addr -match 'PLACEHOLDER') { Write-Host '  Server address: not published yet - ask the host.' }
    else { Write-Host "  Join: start Project Zomboid > Join > add server: $addr" -ForegroundColor Cyan }
    Write-Host '  In the main menu > Mods, the server list must be on; then fully restart the game before joining.'
}

try {
    Write-Host ''
    Write-Host '  LINGGANGO BEYOND - server files updater' -ForegroundColor Yellow
    Write-Host ''

    # 0. Which pack
    $memDir = if ($env:LB_MEMDIR) { $env:LB_MEMDIR } else { Join-Path $env:APPDATA 'LinggangoBeyond' }; New-Item -ItemType Directory -Force $memDir | Out-Null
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
    if ($PackSel.type -eq 'pz') { Write-Host ''; UpdatePZ $memDir; return }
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
