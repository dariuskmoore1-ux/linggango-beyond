# Linggango Beyond

Extra files for **our private Linggango server** (holy spell rework + TaCZ guns with our balance). Not a public modpack.

## Players
1. Download **DOUBLE CLICK THIS AND RUN TO UPDATE** from the [latest release](../../releases/latest).
2. Close Minecraft, double-click it. (First time, Windows may warn: click **More info > Run anyway**.)
3. Run it again whenever there's an update. It shows your version and the latest.

It only touches `mods/linggango_holy-*.jar`, `mods/tacz-forge-*.jar` and the `tacz` folder in your Linggango CurseForge profile.
TaCZ itself is downloaded from its official Modrinth page.

## Project Zomboid
Pick **Project Zomboid** in the same updater (close the game first). It:
- copies the ZombieBuddy Java loader (`ZombieBuddy.jar`, `zbNative.dll`, downloaded from ZombieBuddy's official GitHub releases) into your game folder and adds `-agentlib:zbNative` to `ProjectZomboid64.json` if it is missing (the original is saved once as `ProjectZomboid64.json.linggango-beyond.bak`; memory settings are not touched);
- puts our own non-Workshop mods into `%USERPROFILE%\Zomboid\mods`;
- leaves Workshop mods to the game, unless you pick "download them now" (or start it with `-ForceWorkshop`), which fetches them with Valve's SteamCMD.
Java mods: the updater asks once if it may approve them for you. On yes it writes an approval into
`%USERPROFILE%\.zombie_buddy\mod_approvals.json` only for jars that are exactly the server's files (by sha256); anything
else, and anything you denied before, is left for the game to ask. Workshop mods arrive with your first join, so run the
updater once more after that.

## Check-up report
After every Project Zomboid run (and after any run that goes wrong) the updater sends the host a small check-up report:
game logs, the mod list with fingerprints and your PC's basics, so the host can see why two players do not match.
Your Windows name, user folder, PC name, IP addresses, e-mail addresses and Steam ids are blanked out first; saves,
server passwords, the server list and chat logs are never included. If it cannot send, it saves the zip on your Desktop.
Menu choice **4 (Something is broken)** sends one again. Start the updater with `-Auto` to run with no questions.
