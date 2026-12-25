# SurrounDead co-op mod: plan and status

## Rules
- Never edit or delete original game files or touch the Steam folder. Work on `C:\Modding\SurrounDead\game`.
- Test only on save copies: host uses `Saved_SDCoopHost`, joiner `Saved_SDCoopClient`. Never the real `Saved`.
- Back up saves before the first modded launch and before risky changes.
- UE4SS only from its official GitHub. Ask before any download.
- Do not copy, decompile or adapt the existing Nexus co-op mod.
- Do not guess class, function or property names; confirm from dumps or logs.
- One milestone at a time; stop until the user confirms (2026-12-25: the user asked to build everything that is left without stopping). Explain in plain language, with exact test steps.
- Commit each working step. Findings go in NOTES.md.

## Milestones
- [x] 0. Setup: UE4SS v4.0.0 loads in the copy and the game stays up (2026-12-25)
- [x] 1. Lua mod logging player position every second: `mods/SDCoop` (confirmed 2026-12-25)
- [x] 2. Dump classes; identify player, zombies, game mode, inventory, saves (2026-12-25, see NOTES.md)
- [x] 3. Test listen server and one-PC testing: user chose Unreal built-in networking, our code fills gaps (2026-12-25)
  - Hosting works with `-nosteam` plus IpNetDriver (confirmed 2026-12-25). A second copy joined on one PC and the connection held (confirmed 2026-12-25).
- [ ] 4. Two players see each other move and animate
  - Both players see each other move on one PC, using CTRL+F8 on the host (user confirmed 2026-12-25).
  - Joiner jitter fixed: the host was echoing the joiner's old body position (user confirmed 2026-12-25).
  - Looks are shared between both copies (user confirmed 2026-12-25). User wants the host to keep characters, and new joiners to create theirs on joining.
  - One CO-OP menu: host (existing save or new game), join (address box), optional password (built, not tested).
  - Drag-and-drop package for other players: `scripts\Build-Package.ps1` (built, not tested).
  - Saving on the joiner crashes it, so its quick-save key and pause menu save buttons are removed while connected (F5 confirmed 2026-12-25).
  - The host keeps characters, new joiners create theirs, F6 reopens the screen (user confirmed 2026-12-25).
  - Left: check crouch, jump and aim, then two PCs.
- [ ] 5. Host-controlled zombies: same zombies and bodies in both copies (user confirmed 2026-12-25). Left: the joiner gets a new character when the host respawns (built, not tested)
- [ ] 6. Combat, then loot, doors, saves; the joiner's clothes come with inventory; also match time of day and weather
  - Confirmed by the user: snow gone, HUD, joiner respawns next to the host, hit timing and damage on the joiner (2026-12-25). User chose: the joiner drops their items on death.
  - Built, not confirmed: fog, joiner hits, some doors, host clothes, joiner items kept on the host, item drop, injuries cured, shared camps, icons, messages and Geiger counter on the right screen.
  - Built 2026-12-25 after test 11, not run yet: centered HOST and JOIN menu with SHOW for the password, sounds.lua, share.lua (people, animals, vehicles,
    items), hud.lua (old HUD), leave.lua (LEAVE CO-OP), more doors, creatures.lua (joiner hits on people and animals).
  - Built 2026-12-25, not run yet: subway and built garage doors, keep.lua (exact items of a returning joiner).
  - Built 2026-12-25 after a security audit, not run yet: the host ignores messages without the password, and messages only the host may send.
  - GitHub folder: `C:\Users\<user>\Repos\SurrounDead-Coop`, a clean copy. Private GitHub repository; the zip goes in a release, current one 0.1.1 (0.1.0 was removed, it lacked the security fixes). Never push or publish without being asked.
  - Open: loot (relies on the game's own calls), driving and trading by the joiner, whether the host save picks up the joiner's body.

Log: `C:\Modding\SurrounDead\game\SurrounDead\Binaries\Win64\ue4ss\UE4SS.log`
