# SurrounDead Co-op

A two-player co-op mod for SurrounDead. One player hosts their save and a friend joins it.

It is an original mod written in Lua for [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS). It runs on top of the game and does not change any of the game's own files.

> **Early test version.** Co-op has only been tested with two copies on one PC so far. Expect bugs, and see [What works](#what-works).

## Install (both players)

Both players need SurrounDead on Steam, in the same game version, and the same version of this mod.

1. Close the game.
2. In Steam, right-click SurrounDead, then **Manage > Browse local files**.
3. Drag everything from the mod's zip into that folder, next to `SurrounDead.exe`.
4. Double-click **Play Co-op**.

Always start co-op with **Play Co-op**. To play alone, start the game from Steam as usual.

## How to use

HOST A GAME and JOIN A GAME are in the middle of the main menu, under the logo.

### Host

1. Click **HOST A GAME**.
2. Type a password if you want one. **SHOW** and **HIDE** switch between readable text and dots.
3. Click **EXISTING SAVE** or **NEW GAME**, then load or create your character as usual.
4. If Windows asks about network access, allow private networks.
5. Give your friend your address (see below).

### Join

1. Wait until the host is playing in the world.
2. Click **JOIN A GAME**.
3. Type the host's address, and the password if there is one.
4. Click **CONNECT**. You get a character next to the host after about 10 seconds.
5. The first time, you create your look. The host remembers it for next time.

### Which address?

| Where you are | Address to use |
| --- | --- |
| Two copies on the same PC | `127.0.0.1` |
| Same home network | The host's IPv4 address, shown in Windows network settings |
| Different homes | Recommended: the address from a private network app (a VPN) that you both use |
| Different homes, no VPN | Not recommended for now: the host's public address, with UDP port 7777 forwarded on their router |

To use another port, type `address:port`. Only give your address to people you trust.

**About the password:** it is a simple lock, not strong security. It stops someone without it from getting a character, and the mod ignores their messages, but they can still connect to the game itself. The latest password fixes have not been tested in the game yet. Until they are, play on your home network or over a VPN instead of forwarding a port, because a forwarded port lets anyone on the internet reach your game.

### While playing

- **Dying as the joiner:** you drop your items in a box and come back next to the host. If the host is dead too, you wait until they are back.
- **F6 (joiner):** opens or closes the character creation screen.
- **Leaving (joiner):** open the pause menu and click **LEAVE CO-OP**.
- **Saving:** only the host saves. Quick save is turned off for the joiner, because saving there crashes the game.

## Your saves

Co-op uses its own copy of your saves, made the first time you start it. Your normal saves are not changed, and co-op progress does not go back into them.

| Folder in `%LOCALAPPDATA%\SurrounDead` | What it holds |
| --- | --- |
| `Saved` | Your normal saves. Co-op only reads them, once |
| `Saved_SDCoopHost` | Your co-op saves, and the looks and items of players who joined you |

## What works

**Tested on one PC:** hosting, joining, seeing each other move, shared looks and character creation, the same zombies with the same bodies, zombie damage to the joiner, the joiner coming back after dying.

**Built, not confirmed yet:** the new menu, sounds from the host's world, stopping the menu music for the joiner, people, animals, vehicles, loose items, doors, camps, loot, keeping the joiner's items with their wear, attachments, ammo and slots, the password, hosting a new game, and playing between two PCs.

**Known limits:**
- Two players only.
- The joiner's items are saved every 10 seconds when something moved, and their wear every 30, so the last moments before leaving may be missing.
- Whether the joiner can drive vehicles or use traders is not known.
- People in camps may wear different clothes in each game.

## Something went wrong

| Problem | Try this |
| --- | --- |
| No HOST and JOIN on the main menu | Start with **Play Co-op**, and check that `dwmapi.dll` and the `ue4ss` folder are in `SurrounDead\Binaries\Win64` |
| COULD NOT CONNECT | Check the address, that the host is in the world, and that Windows Firewall allows the game |
| Anything else | Send both players' `SurrounDead\Binaries\Win64\ue4ss\UE4SS.log`. It is replaced at each start, so copy it first. It can contain your Windows user name and the folder paths on your PC |

## Uninstall

1. From the SurrounDead folder, delete `Play Co-op.cmd` and `CO-OP README.txt`.
2. From `SurrounDead\Binaries\Win64`, delete `dwmapi.dll`, `steam_appid.txt` and the `ue4ss` folder.
3. If you no longer want your co-op saves, delete `%LOCALAPPDATA%\SurrounDead\Saved_SDCoopHost`. Do not delete `Saved`.

## For developers

| Folder | Contents |
| --- | --- |
| `mods/SDCoop/Scripts` | The mod's Lua code |
| `ue4ss-config` | UE4SS settings this game needs |
| `package` | The files players see next to the game |
| `scripts` | Install, uninstall, backup, test and package scripts |
| `NOTES.md`, `CLAUDE.md` | Confirmed findings about the game, and the plan and status |

UE4SS and game files are not in this repository. Download `UE4SS_v4.0.0.zip` from the [official UE4SS releases](https://github.com/UE4SS-RE/RE-UE4SS/releases). The scripts check its fingerprint before using it.

Build the zip for players. The script prints where it is; attach it to a GitHub release, it is not kept in this repository:

```powershell
.\scripts\Build-Package.ps1 -Version 0.1.1 -Ue4ssZip C:\path\to\UE4SS_v4.0.0.zip
```

The test scripts expect two separate copies of the game, `C:\Modding\SurrounDead\game` (host) and `C:\Modding\SurrounDead\game-client` (joiner), and refuse to install into the Steam folder. Run them with the game closed.

- `Backup-Saves.ps1`: makes a dated, verified backup of your normal saves in `C:\Modding\SurrounDead\save-backups`. To restore one, copy its `Saved\SaveGames` over `%LOCALAPPDATA%\SurrounDead\Saved\SaveGames`.
- `Install-Mod.ps1` and `Uninstall-Mod.ps1`: act on `game`. Add `-GameDir` for the other copy.
- `Start-NoSteam.cmd` starts the host copy, `Start-Client.cmd` the joiner copy with its own saves in `Saved_SDCoopClient`.
- To make a joiner new again, delete their `SDCoopChar_<id>.txt` in `Saved_SDCoopHost`. Their items are in `SDCoopItems_<id>.txt` and `SDCoopKept_<id>.txt` there, and in `SaveGames\SDCoop_<id>_*.sav`.

This is an unofficial fan project, not connected to the makers of SurrounDead.
