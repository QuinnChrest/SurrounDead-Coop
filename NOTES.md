# Confirmed findings

## Game (2026-12-25)
- Steam app 1645820, build 27632406. Engine: `++UE5+Release-5.6-CL-44394996`.
- Shipping exe SHA-256: `c58993dd80e03430e892bf9c006b42fd8b02f472488c4d1c387475f8bce28abf`
- No existing mods. No SteamStub section and no common anti-cheat strings found in the exe.
- Saves: `%LOCALAPPDATA%\SurrounDead\Saved\SaveGames`. Each world has a folder (e.g. `test`)
  plus `<world>_*.sav` files. A `steam_autocloud.vdf` is present.
- The exe contains `/Script/SurrounDead`, `/Script/EasyMultiSave`, `/Script/SteamCore`,
  `/Script/SteamSockets`, and `IpNetDriver` strings. These show code is present, not that hosting works.

## UE4SS
- Using official v4.0.0, SHA-256 `251ad0d1381a241750e036f5918cbf2b5d7ec58ebc608cb2dd09d459d0c81e45`.
- Issue 1204 (open): automatic scan misses StaticConstructObject_Internal on this game; with a manual
  pattern the reporter's March 2026 build loaded, then crashed at the main menu.
- The Drainsim pattern matches once, at file offset 0x15DBC50.

## Milestone 0 launch test (2026-12-25, 10:30:26 to 10:32:22)
- UE4SS v4.0.0 loaded in the copy. All scans succeeded, StaticConstructObject_Internal came from our Lua
  pattern, "Using engine version: 5.6", and the object hash table self test passed.
- User report: "It stayed up". The log ends with a normal "Event loop end"; no crash dumps found.
- The March main-menu crash from issue 1204 did not happen.
- The copy has no Saved folder of its own: it wrote settings to `%LOCALAPPDATA%\SurrounDead\Saved`,
  the same folder the Steam version uses. The save files were not changed in this test.

## Milestone 1 position test (2026-12-25, 10:34 to 10:36)
- World `test` loaded and played with UE4SS and our Lua mod active. User confirmed it worked. 64 readings,
  about one a second, no Lua errors, no crash dumps, normal shutdown, save files unchanged.
- Player class: `/Game/Blueprints/BP_PlayerCharacter.BP_PlayerCharacter_C` (a Blueprint class).
- Gameplay level: `/Game/Levels/PersistentLevel`. No player pawn was reported before the world loaded.
- `K2_GetActorLocation` and `K2_GetActorRotation` work on the player. The longest straight run moved about
  395 units per second; the fastest reading was about 700.
- A jump was caught at 10:36:14: Z rose 95 units while X and Y stayed the same.
- Actor yaw only changed in readings where the position also changed. Likely the body turns with movement
  and not with the camera, but this is not confirmed. Matters for milestone 4 (aim direction may need separate data).

## Milestone 2 game map (2026-12-25, build 27632406)
Source: CTRL+F9 snapshot plus `ue4ss\UE4SS_ObjectDump.txt` (77 MB, not in git) in world `test`.
Only loaded classes are listed, so missing from the dump does not mean missing from the game.

### Class chains (seen live)
- Player: `BP_PlayerCharacter_C < BP_MasterPlayer_C < Character < Pawn < Actor`
- Player controller: `BP_PlayerController_C < BP_MasterPlayerController_C < PlayerController`
- Player state: plain engine `PlayerState`
- Zombie: `BP_Zombie_Roamer_C < BP_MasterZombie_C < BP_Zombie_C < BP_MainEnemy_C < BP_Human_C < BP_AI_C < Character`
  - AI controller `BP_ZombieRoamer_AIController_C`. Other loaded kinds: Infected, Radiated, Dog, ZombieBoss.
- Zombie spawners: `BP_AISpawner_Zombies_C` (853 in the level)
- Game mode: `BP_SurroundeadGameMode_C < GameModeBase`; game state: `BP_SurroundeadGameState_C < GameStateBase`
- Game instance: `SD_GameInstance_C` (has GameMode_SpawnPlayer, Survival_SpawnPlayer, Survival_Respawn)
- Vehicles: `Vehicle_*_C < BP_VehicleMaster_C < WheeledVehiclePawn`

### Important members
- Player components: CharacterMesh0 (animation class `AnimBP_PlayerCharacter_C`), CharMoveComp, MedicalComponent
  (Health, MaxHealth), StaminaComponent, BP_JigMultiplayer (inventory). Clothing and body parts are separate meshes.
- Animation variables: PlayerVelocity, PlayerDirection, AOPitch, AOYaw, Sprinting?, Crouched?, ADS?, PlayerFalling?
- Zombie: DamageComponent (CurrentHealth, MaxHealth), IsDead?, OnRep_IsDead?, AttackDamage, Looted?
- Inventory: third-party style system in `/Game/JigSInventory`, component `BP_JigComponent_C`, used by the player,
  zombies and `BP_LootContainer_C`.
- Doors: base `BP_MasterDoor_C`; several doors have `MC_OpenDoor`.
- Saves: Easy Multi Save plugin (`/Script/EasyMultiSave`), `Save_Player_C`, `Save_General_C`, `Save_Difficulties_C`.
- The game's own C++ module is tiny (3 classes), so nearly all game logic is in Blueprints.

### Signs of multiplayer support in the game's Blueprints
- Counts of loaded function names: OnRep_ 100, MC_ 57, Multicast 42, Client_ 52, Server_ 53.
- HasAuthority and IsServer checks appear in the player, spawners and AI animation Blueprints.
- Player, zombies, animals and vehicles all have bReplicates = true.
- The inventory has CLIENT_* and MC_* functions, S_Replicated* structs and Svr_RequestRespawn* on the controller.
- No host/join menu or lobby Blueprint was found among loaded classes.
- These are names and flags only. Whether the functions are really networked, or work, is untested.

### Camera and body direction
- Confirmed: standing still, GetControlRotation changed freely while actor yaw stayed at 53.2. While running
  forward, actor yaw matched the camera. A later reading had yaw -28 with look yaw 62 while moving at about -31 degrees,
  so the body probably faces the movement direction, not the camera. Look direction must be sent separately from actor rotation. Aiming was not tested.

### Known issue
- The snapshot's "player components" section came out empty although the dump lists them. The object comparison
  in snapshot.lua probably does not match. Component data above came from the dump.

## Milestone 3 hosting, attempt 1 (2026-12-25): failed
- The main menu runs in `/Game/Levels/PersistentLevel`, the same world as gameplay.
- CTRL+F10 at the menu called OpenLevel with "listen". `test` then loaded and played, but the
  state stayed `driver=none isStandalone=true` more than 3 minutes later. So the game was not hosting.
- Configured driver: GameNetDriver = SteamSockets.SteamSocketsNetDriver, fallback OnlineSubsystemUtils.IpNetDriver.
  Suspected cause: the Steam driver could not start listening. Not proven.
- Next try: set the driver to IpNetDriver in memory before the reload. Unreal's default port is UDP 7777.

### Hosting, attempt 2: failed
- Same call with the driver switched to IpNetDriver (read back as changed). Still no driver after 20 seconds, and
  nothing was listening on UDP 7777. So the Steam driver is not the only cause, or not the cause.
- Neither log proves the menu level reloaded at all. Attempt 3 logs every level start with its options.
### Hosting, attempt 3: failed, failure point found
- OpenLevel and the console "open ...?listen" behave the same: the level reloads with options `?listen`, an
  IpNetDriver object exists, then about 0.1 seconds later the level reloads again with `?closed`.
- So the reload and the option work. The engine creates the driver but cannot start listening.
- Suspected cause, not proven: Steam's socket system is the default (`OnlineSubsystemSteam.bUseSteamNetworking`,
  on by default per Epic's docs), so the IP driver does not get a normal UDP socket.
- Next try: launch with `-nosteam`. The text "nosteam" is in the exe; whether this build honours it is untested.
### Hosting, attempt 4: works (2026-12-25, 10:54)
- Launched with `-nosteam` and the driver switched to IpNetDriver. CTRL+F10 at the menu gave driver=IpNetDriver,
  isStandalone=false. Checked from outside: the game process owns UDP 7777. World `test` then loaded and played.
- `-nosteam` is the condition that made it work. This supports the Steam socket theory but does not prove the mechanism.
- Cost of this route: both players need `-nosteam` and a direct IP connection. Internet play would need port
  forwarding or a VPN unless Steam's networking is made to work later.
- Firewall: the user clicked Allow by accident. Windows now allows inbound TCP and UDP on any port, on Public networks,
  for the modding copy's Shipping exe. One-PC tests over 127.0.0.1 do not need this rule.

### Functions with real network flags (from GetFunctionFlags)
- BP_PlayerCharacter_C 73 (including Svr_SetActorLocation, Svr_SetActorRotation, Svr_SetMovement, Svr_Montage),
  BP_JigComponent_C 61, BP_PlayerController_C 6, MedicalComponent_C 6, StaminaComponent_C 1, BP_MasterZombie_C 0.
- So the player and inventory were built with networking. The zombie class has no network functions of its own.

## Not confirmed yet
- Whether a second copy can start and join.

## Join test setup (built 2026-12-25)
- Second copy `C:\Modding\SurrounDead\game-client`: 39 files, all hashes match the Steam original. It has its own UE4SS log.
- `-saveddirsuffix=` is present in the exe. The joiner starts with `-saveddirsuffix=SDCoopClient`, which saves in
  `Saved_SDCoopClient` (confirmed). The mod logs the save folder and refuses to join if the name is missing.
- `UEHelpers.GetPlayer` returns the first player controller found, local or not, so `localplayer.lua` checks
  `IsLocalPlayerController` instead.
- The test only connects and reports. It spawns nothing for the joiner. Networking choice is still the user's.

### Join test result: works (2026-12-25, 11:02)
- CTRL+F7 in the joiner at 11:02:51. Host showed clients=1 at 11:02:53. Joiner was connected at 11:02:58 and held 30 seconds.
  Host still showed no disconnect at 11:04:18. No crash folders. Real `Saved\SaveGames` files unchanged since 10:27.
- The host created a BP_PlayerController_C and PlayerState for the joiner, but no character (character=none on both sides).
  The joiner's window stayed on an odd main menu screen.
- Two seconds after connecting, a BP_PlayerCharacter_C appeared in the joiner's copy, although the joiner has no
  character. CORRECTED at 11:10: it is NOT the host's. See the milestone 4 test 1 result.
- Both windows receive the mod's shortcut keys. The host/joiner role check correctly ignored the wrong one.
- One PC runs both copies at once.
- Character creation functions on SD_GameInstance_C: GameMode_SpawnPlayer, Survival_SpawnPlayer, Survival_Respawn.
  Whether they can serve a second player is unknown.

## Milestone 4: giving the joiner a character (built 2026-12-25, not yet run)
- User chose Unreal's built-in networking on 2026-12-25.
- GameMode_SpawnPlayer, Survival_SpawnPlayer, Survival_Respawn and Debug_SpawnPlayer on SD_GameInstance_C all call
  GetPlayerController and touch the HUD. Survival_ and Debug_ also read saves or place the player. They would probably
  act on the host, so `coop.lua` does not use them.
- Our way: SpawnActor with the host pawn's class beside the host, then Possess with the joiner's controller. It stops if
  AutoPossessPlayer is not 0, and checks for 5 seconds that the host kept their own character.
- Joiner side: when AcknowledgedPawn becomes valid, hide the screens that existed before, and set game-only input.
- `[SDPlay] char` lines in both logs give role and position. On the joiner, role 1 means sent from the host, 2 means its own.

### Milestone 4, test 1 (2026-12-25, 11:08 to 11:10): CTRL+F8 not received
- Joining worked again. No CTRL+F8 message in either log, though every path of that key prints one. CTRL+F7 arrived twice
  (11:09:17 and 11:10:10). The host character did not move at all. So the spawn is still untested.
- The extra BP_PlayerCharacter_C on the joiner has role 3 (created locally), sits at 0,0,0 and has no controller.
  It is not the host's character. What creates it is unknown.
- The host's character had not reached the joiner. Possible reason, not proven: the joiner has no character, so Unreal
  may treat it as too far away from the host (who is at about 188631, 131196).
- Host ran on `Saved_SDCoopHost` (confirmed in the log). Real `Saved\SaveGames` unchanged.

### Milestone 4, test 2: two players in one world (2026-12-25, 11:11) - works
- CTRL+F8 at 11:11:26. The joiner got a character and the host kept theirs. AutoPossessPlayer was 0.
- User confirmed on screen: both visible, moving, in the same world.
- Compared the logs for 135 seconds. Whenever a player stood still, both copies had the same position. While moving they
  differed by up to 161 (host) and 250 (joiner) units, but the logs are only once a second and not taken at the same instant.
- Host's character on the joiner has role 1, so this one really is sent from the host.
- User reports differences: world state differs, character state "sort of" differs, and the joiner got no character
  creation. Details not collected yet. We send no world or appearance data ourselves so far.
- The unused role 3 character at 0,0,0 is still on the joiner.
- Not tested: which animations match (crouch, sprint, aim, look direction), and two PCs.

### Milestone 4, jitter in the joiner's own window (reported 2026-12-25)
- User: poses seem to match. When controlling the second player in the second window, their own character model jitters.
- Once-a-second logs: positions agree once the time offset is allowed for, no stalls. Body yaw differs between the copies
  even when standing still (50 of 322 samples, up to 8 degrees). Cause not proven.
- The player Blueprint turns the body itself (SmoothYawRotation, K2_SetActorRotation) and has Svr_SetActorRotation.
- `jitter.lua` (not yet run) measures the joiner's character every frame in both copies: backward steps, jumps, turn flips,
  mesh shifts, frame rate, and calls to Svr_SetActorRotation, Svr_SetActorLocation and Svr_SetMovement.
- CTRL+F6 on the host switches bIgnoreClientMovementErrorChecksAndCorrection and bServerAcceptClientAuthoritativePosition
  on the joiner's character. If the jitter stops, position corrections are the cause.
- Also changed: the joiner gets a character automatically 10 seconds after joining, and only MenuWidget_C is hidden (hiding
  every existing screen had also hidden notifications and enemy health bars).

### Jitter test 1 result (2026-12-25, 11:20 to 11:22)
- The automatic joiner character worked. The user said the jitter was "still not great but maybe a bit better" with CTRL+F6.
- Joiner's own view: about 8 times a second the character snaps back by 2 to 3 frames of travel, with its direction too.
  With the test off, a matching snap forward usually follows 30 to 60 ms later. With it on, the backward snaps stay and the
  forward ones mostly go.
- So the host's corrections repair the slip, they do not cause it. The slip starts in the joiner's own copy.
- The Svr_SetActorRotation, Svr_SetActorLocation and Svr_SetMovement counters stayed at 0 in both copies.
- Host's view of the joiner never steps back with the test off. Its uneven steps are expected: moves arrive in batches.
- Leading suspect, not proven: Unreal's move combining (`p.NetEnableMoveCombining`, present in the exe).
- Test 2: CTRL+F6 now sets it to 0 on the joiner, reads it back, and otherwise sets ClientNetSendMoveDeltaTime to 0. The
  old test, where the host accepted the joiner's position, was removed because it made the host accept the slips.

### Jitter test 2 result (2026-12-25, 11:29 to 11:30): not move combining
- User: "still a little jittery". p.NetEnableMoveCombining did change from 1 to 0 on the joiner (read back), but slips stayed:
  backward steps per 100 frames 7.1 before, 8.7 after. The setting is back at its default and that test was removed.
- With combining off, slips are shorter, often 1 or 2 frames, about as old as the host's latest information would be.
- New suspect, not proven: something puts the host's slightly old position back onto the joiner's character.
- Test 3: `jitter.lua` marks which engine call arrived in the same frame as each slip. CTRL+F6 steps through modes:
  0 normal, 1 host turns off SetReplicateMovement for the joiner's character, 2 the same and the host accepts the
  joiner's own position.

### Jitter test 3 result (2026-12-25, 11:45): never turn off SetReplicateMovement
- User: both new modes "a lot smoother" but the character moved "super fast". Later: the host sees the joiner move smoothly,
  only the joiner's own character model jitters in their own window.
- Modes 1 and 2 used SetReplicateMovement(false). That disconnected the joiner: no more ClientMoveResponsePacked, and the
  joiner's character stayed frozen on the host at 187420, 131750. The joiner moved speed x 0.125 s every frame (50 units a frame at
  speed 400), about 15 times too fast. It was smooth only because nothing was in sync. Not a fix.
- Normal mode, 473 traced frames: 27 slips back (average 2.2 frames) and 25 jumps ahead (average 2.3). 21 of 25 jumps were
  on the frame of a ClientMoveResponsePacked, so the host's reply repairs the slip. Only 3 of 27 slips were.
- None of the watched location, rotation or replication calls was seen for the joiner's character. Cause still unknown.
- Test 4: move combining off on the joiner AND the host accepting the joiner's position, never tried together. Mode 2 adds
  a 60 fps limit. The log now has the real setting values, ratio (distance moved / speed x time, should be near 1) and camera shake.
- If the host ends up trusting the joiner's position: check teleports, knockback and respawns in milestone 6.

### Jitter test 4 result (2026-12-25, 11:53): letting the host accept the joiner's position is not enough
- User: "still not great for either". Settings were read back and did change. The joiner stayed connected, and after stopping
  both copies had the same position (188743, 131694, 2475).
- Joiner's own view, backward steps per 100 frames / distance moved compared with speed: mode 0 6.1 / 0.98,
  mode 1 14.0 / 0.63, mode 2 (60 fps) 0.2 / 0.81.
- At 60 fps many frames move exactly 0.0 at full speed, so whole frames of movement are lost in the joiner's own copy.
  The camera distance also shakes in all modes.
- So sending the position is not the problem. The joiner's own movement loses steps before or while they are sent.
  The exact cause inside Unreal's client movement is still unknown.
- User's idea: have the joiner send where they are. Proposed: move the joiner's character locally like in single player,
  bypassing Unreal's client movement, and send position and direction to the host ourselves. The game has
  Svr_SetActorLocation(NewLocation, bSweep, bTeleport) and Svr_SetActorRotation(NewRotation). Not built or tested.

### Jitter test 5 (built 2026-12-25, not yet run): the host may echo the old body position
- Every slip is about 17 ms long: about 2 frames at 118 fps, exactly 1 frame at 60 fps. That looks like a round trip to the host,
  so "loses steps in its own copy" (test 4) may be wrong.
- Suspect, not proven: the capsule component (CollisionCylinder) replicates its own position, separate from
  Actor:OnRep_ReplicatedMovement. It arrives through SceneComponent:OnRep_Transform, which was not watched before.
- Fix: SetIsReplicated(false) on the joiner's capsule on the host, before Possess. On by default, CTRL+F6 switches it.
  All earlier test settings were removed. The log prints the capsule's bReplicates before and after. `E` marks OnRep_Transform.
- If the capsule was not replicating, or slips continue, build the user's idea next: the joiner moves itself and sends
  its position. Do not set Role to 3 on the joiner, because the player Blueprint checks HasAuthority.

### Jitter test 5 result (2026-12-25, 12:03): FIXED
- User: "Smooth with fix on". Cause: the player's capsule component replicated its own position (bReplicates was true), so the
  host kept sending the joiner's slightly old position back. This replaces the "loses steps in its own copy" idea from test 4.
- Joiner's own view, both at 60 fps, per 100 moving frames:
  fix on 0 back, 0 stuck, 0 jumps, 0 OnRep_Transform calls in the lines checked. Fix off 0.4 back, 10.0 stuck, 5.6 jumps, 84 to 109 calls a second.
  Distance matched speed in both (ratio 1.00). Slips with the fix off fell on OnRep_Transform frames.
- ClientMoveResponsePacked kept arriving and both copies agreed on the final position (189435, 130487, 2444).
- The fix is in coop.lua: SetIsReplicated(false) on the joiner's capsule on the host, before Possess. It needs no trust in the
  joiner's position, so the "joiner sends its own position" version is not needed.
- The joiner's copy still prints bodySendsPosition=true. Only the host's value matters.
- The joiner ran at 60 fps this time, not about 118. Not tested with the fix at higher frame rates.

### Character looks (built 2026-12-25, not yet run)
- `Save_Player_C` holds Sex, SkinColor, HairType, HairColor, BeardType, BeardColor, EyebrowsType, MouthType, AccessoryType1 to 3.
  `SetSexMesh` and the barber screen's look functions checked (HairType, HairColor, SkinColor) all call EasyMultiSave's `GetCustomSave`.
  That probably reads the save of the copy they run in, so calling them on the other player could give the wrong look. Not proven.
- Visible parts on BP_PlayerCharacter_C: static HairMesh, BeardMesh, EyebrowsMesh, Mouth, Accessory1 to 3. Skeletal Head, Torso, Arms,
  Biceps, Hands, Legs, LowerThighs, LowerLegs, Feet. Clothing_* is separate and left for the inventory work.
- Design in look.lua: read mesh and materials from the visible parts, send them to the other copy, apply them there, recheck every second.
  Joiner to host uses PlayerController:ServerExecRPC, host to joiner uses PlayerController:ClientMessage, in short checksummed pieces.
- The joiner makes a character in the joiner copy's own single-player game first. The look is kept in SDCoopLook.txt in that copy's
  saved folder. The host's save is never written to.
- The game's creator screen is not loaded in-game in the dump (only the barber menu is), so it is not opened while connected.
- The second copy's leftover `t.MaxFps=60` (saved by jitter test 4) was removed from Saved_SDCoopClient's UserSettings.ini.

### Character looks: first test result (2026-12-25, 12:11)
- User: "it's working but no clothes on joiner". Both logs said 16 of 16 parts match, but that was misleading: the joiner's clothes covered
  Torso, Legs, LowerLegs and Feet, so those were sent empty and counted as matching. They stayed male under a female head and arms.
  Now covered parts are filled in with the head's sex and skin, and are counted separately.
- ServerExecRPC and ClientMessage both carry our messages. Before our change the joiner had the host's mouth on the host and none in
  the joiner's copy, which supports "each copy uses its own save".
- Jitter fix at 122 fps: 0 slips, 0 freezes, 0 jumps in 778 frames.

### Host-saved characters (built 2026-12-25, not yet run)
- User's request: the host saves characters, and a joiner without one creates it on joining. Replaces the "create before joining" step.
- The joiner has a random id in SDCoopPlayerId.txt. The host keeps SDCoopChar_<id>.txt in its saved folder. One look per joiner, shared by
  all of that host's worlds. Not in the game's own save files. Only the look is kept, not inventory or position.
- The creation screen is the game's CharacterBarberMenu_C on the joiner's own character, with Chr and Controller set before AddToViewport.
  CharacterCreatorMenu exists in the pak but is not used: it is not loaded in the world, and may start a new game.
- The screen's choices may also change the joiner copy's own player save in memory. Only the joiner's test folder can be affected.

### Host-saved characters: first test result (2026-12-25, 12:20)
- The screen opened by itself for a new joiner, and all dropdowns had options. The choices went to the joiner's own character: all visible
  body parts female, skin 1B, Chr_FemaleHair3. The host saved it (633d3a0f), and both copies matched it. The host's `test` save files and look did not change.
- User: the character being edited was behind the panel, "almost like it picked the first character". The normal camera centres the joiner
  under the panel, and the host stood in the clear area. Fix: a local CameraActor in front of the joiner, host hidden in that copy meanwhile.
- Coming back after a restart (saved character, no screen) was not tested yet.

### Main menu button (built 2026-12-25, not yet run)
- User asked for Host and Join buttons instead of hotkeys. menu.lua adds a UMG Button to the first CanvasPanel in MenuWidget_C, top right.
  The host copy shows Host, the joiner copy shows Join. The hotkeys still work. Clicks are read by polling IsPressed and IsHovered.
- MenuWidget_C is not in the class dump (it was taken in a world), so the mod logs its layout once as `[SDMenu]`, for matching the style later.
- Join still always connects to 127.0.0.1:7777. The two-PC test needs a way to enter the host's address.

### Crash when reopening the creation screen (2026-12-25, 12:27)
- F5 is the game's quick save (IA_QuickSave). CTRL+F5 opened our screen and also saved in the joiner copy. The save files were
  written at 12:27:16.617 to .724 and the crash report started at .736. The crash was an access violation inside the game's own code.
  Cause: the joiner saving while connected. Confirmed at 12:31, when F5 alone crashed the old version with no creation screen or camera open.
- CTRL is also crouch: the joiner's Z dropped by 32 at that moment.
- The screen's key is now F6 alone. The jitter test key was removed. Never use F5 for the mod.
- The joiner can still crash themselves with F5, and probably with Quick Save in the pause menu. Setting SD_GameInstance_C `AllowSaving?` to false did NOT stop it (see below).
- Worked in the same test: the Host and Join buttons, and the saved character came back without the screen opening.
- Main menu layout: CanvasPanel_0 > MenuOverlay > MainMenu > VerticalBox "Buttons" with ContinueGame, NewGame, Load, GameModes, Settings, Quit.

### Creation screen works, F5 still crashed (2026-12-25, 12:33 to 12:36)
- User: "ITS WORKING POGGERS". F6 opened the screen, the camera went to the joiner and back, the new look b821caf was saved on the host and
  matched in both copies. Joiner movement: 0 slips, freezes or jumps in 1686 frames at 124 fps. The host's `test` save is unchanged.
- The user pressed F5 by accident at 12:33:54 on the new version and it crashed with the same call stack. All save files were written first.
- New fix: on the joiner, UnmapAllKeysFromAction(IA_QuickSave) on IMC_General plus a mapping rebuild, and the pause menu's Save and QuickSave
  buttons are hidden. Not tested yet. Whether leaving through the pause menu also saves is not known.

### Quick save on the joiner: FIXED (2026-12-25, 12:39)
- User: "F5 did nothing and no crash occurred". IMC_General had 1 quick-save key before and 0 after. No joiner save files or crash reports were written.
- The pause menu's Save and QuickSave buttons were hidden when the menu opened. Leaving through that menu is still untested.
- Crouch, jump, sprint and aim between the two copies are still unchecked.

### Combined co-op menu, address, password and package (built 2026-12-25, not yet run)
- User's flow: CO-OP entry in the main menu list. Host asks for an existing save or a new game, Join asks for the address. Password is optional.
- Host starts the listen server first, which reloads the menu, then runs the game's own click function for Load or NewGame. The names of those
  functions are not known yet: they are looked up at run time and logged as `[SDMenu]`. If none is found, the player is told what to click.
- The role is now chosen in the menu, so any copy can host or join. Hosting and joining refuse to run on the real `Saved` folder.
- Password: the host sends a random number and the joiner answers with a checksum. No character is created until it is right. A joiner with a
  wrong password is told to leave by their own copy, so the host does not force them out. It is a simple lock, not strong security.
- `Build-Package.ps1` makes the drag-and-drop zip in a temporary folder, for a GitHub release. "Play Co-op.cmd" is still needed, because `-nosteam` and the separate save folder
  are start options. Not tested in a Steam folder or on another PC.

### First run of the co-op menu (2026-12-25, 12:46 to 12:49)
- Hosting and joining through the menu worked, no crash. The Load screen did not open by itself: no click function is named after Load.
  menu.lua now reads the function from the button's own OnClicked list (GetBindings). Password and New game have not been tried.

### Milestones 5 and 6, first version (built 2026-12-25, NOTHING HERE HAS BEEN RUN)
User asked for both milestones together. Seen by the user: winter in one copy only.
- world.lua: the host sends time, date, season and its Local Weather State. The joiner writes them to Manual Weather State and switches on the
  weather system's "- Manual Override" values, including snow on the ground. Both states are logged first, to show why they differed.
- zombies.lua: the joiner stops its zombie spawners and removes zombies it is in charge of (role 3). The host's should arrive by the game's
  own replication (bReplicates is true). Whether bodies match is not known, both copies log the nearest one.
- combat.lua: an actor owned by the host ignores damage in the joiner's copy, so the joiner reports hits and the host calls ApplyDamage on the
  nearest living zombie within 300 units. Skipped if the host already counted that hit itself.
- doors.lua: container, warehouse, locked, hangar, keycard, keypad and wooden built doors. Not lab, bunker, subway, police, zombie doors,
  gates and the other built doors: their open state was not looked up.
- look.lua: also sends the host's clothes. The joiner's own are left to the game (MC_AttachClothing).
- Loot: relies on the inventory's own SERVER_ and CLIENT_ calls. items.lua only logs them. Loose items on the ground are not handled.
- items.lua: the host keeps the joiner's items in SDCoopItems_<id>.txt every 10 seconds and gives them back with AddNewItemSomewhere. Wear,
  attachments, loaded ammo and slots are not kept. SERVER_RequestDataFromSave was avoided, it might give the joiner the host's items.
- Risk to check: the host's own save may include the joiner's body.

### Shared world test 1 (2026-12-25, 12:54 to 12:56)
- User: "seasons don't match host is popping in and out unsure if zombies are matching". No crash. The Load screen opened by itself.
- Flicker was our bug: hiding the body under the host's clothes also hid the clothes (they hang on it), so the look flipped every second,
  51 times in the log. Body parts are now hidden alone. Fix not tested.
- Zombies: the host had 4, the joiner had 4 sent by the host and none of its own, and the nearest matched in place each time. 889 zombie spawners were stopped.
  Bodies differed (host Gangster_Male_01, joiner Hobo_Male_01). The host now sends body and first material by place. Not tested.
- Season: time, date, season 0.93 and zero snow were already the same in both copies BEFORE the joiner followed the host. So the
  weather state is not the cause. Suspect, not proven: the drawn values in UltraDynamicWeather_Parameters. The joiner now copies the host's numbers
  and logs each one that differed. Other possible cause: the level has a Weather_Override_Volume.
- Items: a container entry is ContainerPickupsInfo, with the item inside ItemInfo_25. Saving failed on that, corrected, not tested.
- Not tried in this run: hits (none logged), doors, giving items back, saving on the host.

### Shared world test 2 (2026-12-25, 12:58 to 13:00)
- User: "seasons not matching zombie matching looks good though. noticing a weird black flickering on joiner now though". No crash.
- Zombie bodies: WORKS (user confirmed). 3 of 3 zombies were given the host's body. The host look no longer alternates in the log.
- Season cause: the joiner has TWO Ultra_Dynamic_Weather_1 objects, both role 1. The host has one. Our code only set the first, which matched the host.
  The drawn values were Snowy 0.51, Snowing 0.3, Fog 3, Cloud Coverage 6, 1.9 C. The host had 0, 0, 0, 0 and 25.7 C.
- Something wrote those values back after each correction (about 5 a second), so our once-a-second writes are the likely cause of the black flicker.
- Change: all weather and sky objects follow the host, the drawn values are only compared, not written. Not tested.
- Open: why there are two. The joiner may load the map twice, which would also double doors and containers. Loaded maps are now logged.
- The joiner's items were saved on the host for the first time (1 kind). Giving them back is still not tested.

### Winter on the joiner: cause PROVEN (2026-12-25, 13:02 to 13:04)
- User: "nope still snow", with a screenshot: host in summer, joiner in falling snow.
- The map is not loaded twice. The joiner still has /Game/Levels/MainMenu loaded and visible next to LongdownValley. The host has it unloaded.
- The snow belongs to MainMenu's own Ultra_Dynamic_Weather_1 (snowing 3.0, clouds 6.0, snow on the ground growing 0.51 to 0.67). The drawn values match it.
- Manual overrides did not change that weather object at all. Reason unknown, no longer needed if the map is gone.
- Fix: the joiner calls SetShouldBeVisible(false) and SetShouldBeLoaded(false) on that map once another map is showing. Not tested.
- Black flicker: not explained for certain. Suspects are the old writes (removed) and the second sky, which goes with the menu map.

### Menu map removed, ground snow stayed (2026-12-25, 13:05 to 13:06)
- User: "nope", with a screenshot: the falling snow is gone, the ground is still white. The log says the menu map was gone after 1 second.
- The menu's values stay frozen in UltraDynamicWeather_Parameters (Snowy 0.51, Snowing 0.30, Fog 3, Cloud Coverage 6, identical 15 seconds apart),
  while the joiner's own weather object says no snow. So nothing refreshes them now.
- Fix: write the host's values again, only after the menu map is gone. A number that is changed back 3 times is left alone. Not tested.
- User: the joiner "has no bottom hud anymore". In that run BP_Ingame_C, ScopesUI_C and DaysSurvivedWidget_C were never listed. In the run before,
  with the menu map still loaded, all three were. The map was removed in the same second the character appeared. Widgets that already existed
  survived it. Fix: wait until BP_Ingame_C has existed for 2 seconds (at most 15), check again 5 seconds after, and call Client_AddUI if it is
  missing. Not tested.

### Snow gone, HUD back, fog left on the joiner (2026-12-25, 13:08 to 13:10)
- User: "hud is back no snow but there is fog on the joiner and not host". Screenshot agrees: the joiner also has a grey, cloudy sky.
- Time of day matches: both logs say 962 at 13:10:09, same date. The clocks are not the cause of the different light.
- All 34 drawn weather values matched the host, so the fog is not in that table.
- Ultra_Dynamic_Sky_C has "Ultra Dynamic Weather" and Ultra_Dynamic_Weather_C has "UltraDynamicSky". "Set UDS Reference" uses GetActorOfClass,
  so with two maps loaded it can pick the menu's. The sky reads fog, clouds and dust through that link ("Set Variables Controlled by Weather").
- Theory, NOT proven: the joiner's sky was linked to the menu's weather and kept its last fog and clouds.
- Fix: once the menu map is gone, link the real pair, call "Initialize Weather" and "Hard Reset Cache". The host also sends its sky's own values
  (SDSKY). The log shows what each was linked to. Not tested.

### The joiner's death hits the host's player (2026-12-25, 13:11, log UE4SS-shared5)
- Zombies on the host do hurt the joiner: health on the host went 91.0, 73.6, 68.2, 54.0, 48.4, 33.9, 11.2 from 13:11:01 to 13:11:20.
- At 13:11:23 the HOST's character lost its controller, while standing far away and unhurt. The joiner's character kept its own controller.
- BP_PlayerCharacter_C:AfterDeath calls GetPlayerController twice. In a hosted game that normally returns the host's own controller, so the joiner's
  death would be carried out on the host. The timing fits. The joiner's dead flag was not logged, so this is very likely but not proven.
- The joiner's copy never logged a health change (MedicalComponent.Health stayed 100). Not known whether the bar on its screen moved:
  the game has its own Client_UpdateHealthUI and SendHealthToClient.
- AfterDeath also calls StoreStats, so a joiner's death might touch the host's saved stats. Not checked.
- No joiner hits on zombies were logged in this run.
- Not fixed yet. What a joiner's death should do is the user's choice.

### Joiner's death and stamina, built, NOT tested (2026-12-25)
- User's choice: when the joiner dies they drop their items and come back next to the host.
- death.lua (host): checks the joiner's health 10 times a second. At 20 or less it blocks damage (bCanBeDamaged, MedicalComponent "CanTakeDamage?"),
  heals, calls the game's SpawnDeadPlayerLoot, and moves the joiner next to the host. Damage works again after 4 seconds.
- Items are removed from the joiner (SERVER_RequestRemoveItem, by UniqueServerID_37) only once the Container_DeadPlayerLoot holds the same kind and
  count. If no filled box appears in 6 seconds the joiner keeps them. SpawnDeadPlayerLoot reads game settings, and the game has a
  keep-inventory difficulty option, so such a world may give no box.
- A single hit from above 20 to 0 can still reach the game's death code. Then the host is given their character back, the joiner is not revived.
- User: the joiner's stamina bar flickers between its value and 100% when standing still after sprinting. Each copy has its own
  StaminaComponent.CurrentStamina, and BP_PlayerCharacter has Client_UpdateStaminaUI / SendStaminaToClient. Theory: both write to the bar.
- stamina.lua (joiner): after each BP_Ingame UpdateStamina, shows the lower of the two numbers. Both copies log theirs. It only steadies the
  bar, it does not make the two numbers equal.

### Test 6 (2026-12-25, 13:15 to 13:20, log UE4SS-shared6)
- User: fog not gone, neither respawn button worked (spawn point did nothing, random respawned the HOST), zombies did not hit correctly,
  ran into invisible structures at a place on the road.
- PROVEN, stamina: the joiner's own CurrentStamina stays at 100, the host's is the real one. Showing the lower one is right.
- PROVEN, sky link: "the sky used nothing". Relinked, and Fog 3.00 and Cloud Coverage 1.80 were set to 0. All logged fog numbers then equal the
  host's (density 0.00412), and both copies' settings files match. The fog the user still sees has an UNKNOWN source.
- PROVEN, death: health 100 to 25.3 to dead within about 4 seconds in a crowd, so the check at 20 was too weak. The host lost its player again.
  The respawn screen's buttons run Survival_Respawn with GetPlayerController, which fits the host being the one who respawned.
  The host's save files were not written (still 10:27).
- PROVEN, zombie attacks: BP_MasterZombie_C has 0 network functions. The joiner loses health without being told of an attack.
- Likely, not proven, invisible structures: PrefabMaster_C camps (46 BP_PrefabSpawner_Dynamic) are placed at random while playing by each copy.

### Built after test 6, NOT tested
- death.lua: the joiner has 1000 hidden health on the host. At 0 real health they go down, so the game's death screen should never open.
  The host sends the real health (SDHEALTH) and the joiner's bar shows it. Deaths that do not go through health are not covered.
- swings.lua: the host sends attack animations of zombies near the joiner (SDSWING).
- camps.lua: the joiner removes its own camps and builds the host's (SDCAMP). Vehicles are only listed in the logs for now.
  People inside a camp are still each copy's own.
- world.lua: calls the sky's "Full Reconstruction at Runtime" once after relinking.
- skyreport.lua: both copies write SDCoopSky.txt in their save folder after 30 seconds, to compare every sky and fog number.

### Test 7 (2026-12-25, 13:23 to 13:27, log UE4SS-shared7)
- User: "respawn worked but the hit register still feels weird also I kept my bleeding effect when I respawned". Fog was not mentioned.
- Respawn next to the host confirmed by the user. It came from the simple check (went down at 6.5), not from the hidden health.
- PROVEN: the game put the hidden health back to its normal maximum after 26 seconds. Now it is restored whenever that happens.
- PROVEN, my bug: afterDown failed with "invalid key to 'next'" every second. Damage was never switched on again and the items stayed in the
  inventory although a box existed.
- PROVEN, my bug: the joiner's health bar changed only once a second, so a hit showed up to a second late. Swings were up to 0.1 s late.
- PROVEN, camps differ: host 17, joiner 17, only 5 the same. Destroyed camps stay "valid" for about a minute, and the code waited for that.
- 17 vehicles on the host, the joiner had 1 being destroyed. Whether a vehicle near the joiner arrives is not known.
- Sky reports (SDCoopSky.txt of both copies): after the rebuild all fog and cloud numbers are equal. Left: Latitude and Longitude (51.18, -1.83 on the
  host, 0 on the joiner) and two extra post-process layers on the joiner (priority 1 and 500), purpose not known.
- No joiner hits passed through the ApplyDamage hook, but a zombie died near the joiner in both copies. Not known who killed it.

### Built after test 7, NOT tested
- Health bar changes as soon as the host's message arrives, swings are checked every 30 ms and start at the right moment, zombies near the
  joiner are sent up to 60 times a second.
- Bleeding, broken bones, infection and radiation are ended on respawn, in both copies.
- Item drop, damage after respawn and camp building fixed. The host's latitude and longitude are sent.

### Test 8 (2026-12-25, 13:29 to 13:31, log UE4SS-shared8, copied while the games were running)
- User: "the hit register looks right but now I'm not taking damage". So hit timing on the joiner is confirmed.
- PROVEN: 59 attack animations sent, the joiner's health stayed at 100. My bug: a number above 100 comes back as 100 after a hit (the player's
  damage code has an FClamp after its subtraction), and death.lua "restored" it, which erased every hit. Hidden health cannot work in this game.
- Correction to test 7: the game did not remove the hidden health on its own after 26 seconds, it was most likely the first hit.

### Built after test 8, NOT tested
- death.lua: the host keeps the joiner's real health. The game's number rests at 90 and only measures each change, checked every 30 ms.
  One hit of 90 or more (or several within 30 ms) can still reach the game's death code. Every loss is logged as "the joiner lost".

### Test 9 (2026-12-25, 13:33 to 13:35, log UE4SS-shared9, copied while the games were running)
- User: "if the host is dead and joiner does the joiner is soft locked".
- PROVEN, the joiner takes damage again, goes down at 0 and comes back next to a living host. Losses of 2 to 23 per hit were logged.
- PROVEN, item drop: 1 item dropped, 0 still carried. Bleeding was cleared. Damage works again after coming back.
- PROVEN, cause: with the host dead there was no character to come back to ("bring back FAILED"), so the joiner stayed where they fell.
  When the host then respawned (13:35:16), both old characters were removed, the joiner's too, although they were alive with 45.6 health.
  coop.lua gave each joiner only one character per session, so they got no other. This happens whenever the host respawns.

### Built after test 9, NOT tested
- coop.lua: a joiner who lost their character gets a new one next to the host after about 3 seconds.
- death.lua: if the host is dead, a downed joiner waits where they fell and cannot be hurt until the host is back.
- items.lua: the joiner's items are saved right after a drop, so the new character does not get them twice. Otherwise the new character gets the
  items of the last save, which is at most about 10 seconds old.
- world.lua: the HUD is checked for the new character, and the number of HUDs is logged.

### Test 10 (2026-12-25, 13:38 to 13:41, log UE4SS-shared10)
- User: "respawn seems to be working joiner doesn't get there stamina back after death though", status effect notifications of the joiner pop up on the
  host, and the Geiger counter was heard on the host but not on the joiner.
- The log has three deaths of the joiner with the host alive. The host did not respawn in it, so the replacement character is not in this log.
- Stamina: the host's number went back to 100 after each death and the joiner sprinted again at 750. It was only never refilled at the moment of
  death (88 at the first one). That the bar can miss the last number is likely, not proven.
- PROVEN from the class dump: GameFunctionLibrary's CreateNotificationUI, GetGameHUD and GetHUD use GetPlayerController, and RadiationComponent and
  BP_RadiationArea_Sphere use GetPlayerCharacter. Those return the person at that computer, whoever the effect belongs to.
- Not known: whether the Geiger counter was the joiner's or the host's own. No radiation was logged. Now it is.

### Built after test 10, NOT tested
- stamina.lua: refilled in both copies when going down. The host sends the real number (SDSTAM), the bar always shows that.
- personal.lua: icons, messages, the red infection edge and the Geiger sound are removed from the wrong screen, in both copies. The host passes the
  joiner's on (SDEFFECT, SDNOTE, SDGEIGER). A message is only moved when the function that made it belongs to a player.

### Shared world test 11 (2026-12-25, 13:46 to 13:50)
- User: "i think the joiner is getting the menu music in game also noting getting the zombie sounds". Otherwise good enough to go on.
- Works in the logs: respawn, items dropped, waiting while the host is dead, a new character after the host respawns, stamina, messages on the right screen.
- After a replacement character the joiner had 2 HUDs on screen. The host had 19 vehicles, the nearest over 200 m from the joiner, the joiner 0.
- No joiner hit has ever been reported by combat.lua in any log. The game's guns have their own calls to the host (SERVER_DamageEvent, Svr_WeaponShot),
  which are now counted. Whether melee hits arrive is not known.
- Loot calls seen so far: only SERVER_RequestData and CLIENT_ContainerDataResponse.

### Built after test 11, NOT run yet
- menu.lua: HOST and JOIN in a panel under the GameTitle image, the game's own list is untouched. Fields are black on white. The panel hides while
  another page of MenuOverlay is shown. The logo's place is logged as "logo: middle at".
- sounds.lua: hooks PlaySoundAtLocation, SpawnSoundAtLocation and SpawnSoundAttached in both copies. A sound is sent if it is within 70 m of the other
  player, and played only if that copy did not play it itself. Zombie_Cue is followed on each zombie. Menu music: sources playing at the menu are
  remembered and stopped in the world. Music started with PlaySound2D has no source and could not be stopped this way.
- share.lua: the host switches on bReplicates where it is off and shows vehicles up to 400 m. The joiner turns off its own spawners and removes its
  own people, animals, vehicles and loose items, only if made while playing (name number above 2140000000, seen on spawned characters).
- creatures.lua: dead and health have different names for zombies, people (BP_AIComponent) and animals.
- localplayer.lua: while someone drives, their Pawn is the vehicle. pawn() then still returns their last character.
- doors.lua: also barrier, bunker, laboratory, police garage and built doors. Subway and built garage doors came later, see "Remaining doors and exact items".
- leave.lua: the joiner's pause menu gets LEAVE CO-OP instead of MainMenu. The host logs player bodies that belong to nobody.

### Shared world test 12 (2026-12-25, 14:00 to 14:02)
- User: "when I hit leave coop the model for joiner disappears and then a floating model appears". LEAVE CO-OP itself worked, no crash.
- Cause PROVEN in the host log: the connection was gone at once (clients=0), but the controller stayed for 25 seconds, and coop.lua gave it a
  replacement character. Fix: only a controller with a live connection gets one, and a body whose player left while it was made is removed.
- The new menu ran: logo middle 961, ends at 307 of 1081. SHOW and HIDE were clicked. EXISTING SAVE opened the game's Load screen by itself.
- Menu music is /Game/Audio/Music/Menu/MainMenuMusic, a source, and it was stopped. sounds.lua also stopped three menu weather sounds, now only music.
- Vehicles were sent up to 150 m, now 400 m. Animals: 8 on the host, 8 from the host on the joiner. No zombies were near, so zombie voices are untested.

### Remaining doors and exact items (built 2026-12-25, not run yet)
- BP_ZombieDoor_C has only an Audio component: no mesh, state or functions. There is nothing to share.
- BP_SubwayTravelDoor_C has no open value. Event_Door(Open?) is hooked and repeated in the other copy. Event_Teleport is only logged.
- Buildable_GarageDoor_C and 2: Opened?, DoorOpening? (used as "still moving") and OnInteractBuildable(Actor).
- SaveJigComponent and LoadJigComponent use GetCustomSave, the host's own Save_Player. NEVER use them, or SERVER_RequestDataFromSave, for the joiner.
- keep.lua uses "Save One Jig ContainerByIndex" and ReplaceLoadJigComponentByIndex (SaveName, UserIndex, index): one named file per main container.
  Not known: whether loading keeps the order of MainContainersIDs (checked and corrected), and whether worn items appear in the world afterwards
  (logged as "items that exist in the world"). If a count is wrong, the simple list of items.lua is used.

### Security audit of the messages (2026-12-25, fixes built, NOT tested in the game)
- The audit was read-only. Both problems were confirmed in the code, not by an attack in the game. Release 0.1.0 had both problems and was replaced by 0.1.1.
- Problem 1: the password only decided who gets a character. The ServerExecRPC hooks in wire.lua and look.lua did not look at the sender, so a
  connected player without the password could open doors, report hits, and write look files under a player id of their choice.
  Fix: both hooks take the sender from context:get(), and the host drops the message unless Gate.allowed(sender). SDPASS has its own hook in
  gate.lua, so it still arrives before the password is accepted. gate.lua needs only UEHelpers, localplayer and net: no circular require.
- Problem 2: one handler table served both directions, so a joiner could send the host messages like SDBACK (moves the host's character).
  Fix: FROM_JOINER in wire.lua lists what the host accepts. Direction of each message, read from its call sites and their role checks:
  - Joiner to host and back: SDDOOR, SDSUBWAY, SDSNDA, SDSND, SDSNDX. Joiner to host only: SDHIT.
  - Host to joiner only: SDBACK, SDBODY, SDCAMP, SDCUE, SDCUEX, SDCURED, SDEFFECT, SDGEIGER, SDHEALTH, SDITEMS, SDNOTE, SDSKIN, SDSKY, SDSTAM,
    SDSUN, SDSWING, SDTABLE, SDTIME, SDWEATHER.
  - look.lua checks its own directions: SDHELLO, SDLOOK J and SDOK to the host; SDNEW, SDLOOK and SDOK to the joiner.
- The host's log says "[SDWire] ignored <message> ..." once for each message it drops. look.lua drops silently.
- Still open, not changed: a stranger can connect at the engine level; guesses are not limited; the joiner states their own player id, so
  someone with the password could use another player's id if they know it; sound messages from an accepted joiner may name any /Game/ asset
  or other path, which the host then tries to load as a sound.
