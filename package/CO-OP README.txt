SURROUNDEAD CO-OP (early test version, two players)

INSTALL (both players)
1. Close the game. In Steam, right-click SurrounDead > Manage > Browse local files.
2. Drag everything from this zip into that folder, next to SurrounDead.exe.
3. Double-click "Play Co-op".

Both players need the same game version and the same version of this mod.

HOST
Main menu > HOST A GAME (in the middle, under the logo). The password is optional.
Choose EXISTING SAVE or NEW GAME. If Windows asks about the network, allow private networks.

JOIN
Main menu > JOIN A GAME. Type the host's address, and the password if there is one.
Wait until the host is playing before you connect. You get a character about 10 seconds later.
The first time, you create your look. F6 opens or closes that screen.
To leave, open the pause menu and click LEAVE CO-OP. Only the host can save.

THE HOST'S ADDRESS
Same home: the host's IPv4 address, shown in Windows network settings.
Different homes: both players use a private network app (a VPN), and the host shares the address it shows.
Forwarding UDP port 7777 on the host's router also works in principle, but is not recommended for now:
it lets anyone on the internet reach your game, and the latest password fixes are not tested yet.
Only give your address to people you trust. The password is a simple lock, not strong security:
someone without it gets no character, but can still connect to the game itself.

YOUR SAVES
Co-op uses its own copy of your saves, made the first time you start it.
Your normal saves are not changed, and co-op progress does not go back into them.
To play normally, start the game from Steam as usual.

UNINSTALL
Delete from the SurrounDead folder: "Play Co-op.cmd" and "CO-OP README.txt".
Delete from SurrounDead\Binaries\Win64: dwmapi.dll, steam_appid.txt and the ue4ss folder.
Co-op saves are in %LOCALAPPDATA%\SurrounDead\Saved_SDCoopHost.

Uses UE4SS (its licence is in the ue4ss folder).
