# MapRadar

ESO addon: a radar or screen overlay of map pins. It converts map positions to metres with one scale coefficient per map: `ZoneData.lua` ships the values, and `WorldScaleCalibrator.lua` measures them while the player moves.

- **Branch:** `refactor_scale_calc` (release 2.0.0). `main` is still 1.3.6.
- **Drafts and plans:** `D:\DEV\draft\MapRadar\`
  - 0002: calibration run plan
  - 0003: data sharing and message format v1
  - 0004: release checklist with full design notes
  - 0005: ESOUI changelog for 2.0.0
  - 0006: performance results for 2.0.0 against 1.3.6, as material for the release notes. The benchmark is in `0006-bench\`.
  - 0007: the interface between the addon and the map data app (`D:\DEV\eso-map-data-app`): every saved variables table, the mail format, the export, and the app's to-do. Update it with any change to them.
- **Calibration comparisons and the map DB:** the `/esoscale` skill.

## Release 2.0.0 checklist

This is the short status list. Details for each item are in `D:\DEV\draft\MapRadar\0004-release-2.0.0-checklist.md`. When an item is done, tick it here **and** there. Items 1, 1a, 2, 2a, 3, 8, 11 and 12 are coded, items 6, 7 and 10 are done, and items 4 and 9 are partly done. No code is left before release: what's left is the in-game tests, the README and changelog review, and the release itself. The user decides when to start each item.

**State at `7c92697`:**
- Every player measures every map except those in `Autoscaled.lua`.
- Results go to `worldScaleDataSimulated`, with quality info in `worldScaleDataInfo`. Maps with no value also get a real calibration.
- Points that disagree are cleared, and rooms with only 2 points calibrate.
- "Share map data" (`accountData.shareCalibrationData`, `/mr share`) is consent to send. With it, MapRadar mails unsent results to `@awamani` from the inbox list, a moment after the mailbox opens, once a mail is full (64 maps, fewer when some carry a drift) or once they've waited a week. A failure waits a day (items 1 and 2a).
- Each measurement is compared with the game's own scale; a difference over 0.5% is kept in `worldScaleDataApiDrift` and mailed with the value (item 12).
- Developer mode (`/mr devmode`, collector only) saves map data mails to `receivedMapData`, names new maps in `unknownMapNames`, and deletes mails already on disk. `/mr flush <time>` clears what the app has imported (item 2).
- `BitPacking.lua` has the packing writer and reader (format v1, draft 0003).
- Every game name new since 1.3.6 is checked against live esoui 12.1.6 (API 101051). `git archive` builds the release zip.
- Nothing since 2026-10-26 has been tested in game. All of it has tests in the Lua VM.

1. **Packing plus one mail per mailbox opening, with a chat message**: coded 2026-10-28 in `DataSharing.lua`, not yet tested in game
   - [x] Checksum in `BitPacking.lua`. Encoder and decoder from one field table (format v1, 0003).
   - [x] Which maps to send: simulated value, else the real calibration. Skip maps in `Autoscaled.lua` and maps already sent with the same ×10¹⁰ value.
   - [x] Up to 64 maps per mail, fewer when some carry a drift (65 before item 12, 69 before item 11 added the map type). Send once per mailbox opening, only with consent, to the collector account for this megaserver.
   - [x] Chat line on success, recording sent maps with `MarkMapsSent`. A failure or no answer (about 10 s) shows no chat line and waits a day (2a).
   - [x] Tests in the Lua VM.
   - [ ] In-game test of `SendMail` with the inbox open (needs a second account: you can't mail yourself). With a mail due, "Send Mail" from the friends list must send nothing and keep the recipient (`/mr debug`: "the inbox isn't on screen"); the inbox then sends, in keyboard and gamepad mode.
   - [x] **Found 2026-10-31 in the live esoui source:** the game treats our `SendMail` like the player's own mail. It shows "Mail sent to @awamani" with a sound, and on a failure an error alert with a sound, so a failure isn't silent (at most once a day; left as it is). On success, the send screen clears To, Subject, Body and queued attachments, and "Send Mail" from the friends list or guild roster opens the mailbox on the compose screen with the recipient filled. **Fixed 2026-10-31:** the send waits 1 s after opening and goes only if the inbox list is showing (keyboard scene `mailInbox`, gamepad `GAMEPAD_MAIL_INBOX_FRAGMENT` in `mailGamepad`); otherwise the next opening tries. Tests in the Lua VM, not yet tested in game.
   - Collector: `@awamani` on both EU and NA (decided 2026-10-28), keyed by `GetWorldName()`.
1a. **Ask players once (popup)**: coded 2026-10-28 in `DataSharing.lua`, not yet tested in game
   - [x] A dialog 2 s after a loading screen, only at a safe moment (not in combat, a trial, a dungeon, Cyrodiil or a battleground). Buttons "Agree to share" and "No thanks".
   - [x] The answer goes to `shareCalibrationData`, and `shareAsked = true`. **Asked once, never again for now.** Escape counts as asked, with sharing off.
   - [x] Skip it if sharing is already on. Developer mode is asked too, for now (decided 2026-10-28).
   - [x] `/mr resetask` (for testing) clears `shareAsked`, turns sharing off and reloads the UI, so the popup comes back.
   - [x] Refresh the settings checkbox when the window opens.
   - [ ] In-game test, including gamepad mode.
2. **Developer mode (collector account)**: coded 2026-10-29 in `DataSharing.lua`, not yet tested in game
   - [x] `/mr devmode`, account-wide. On mailbox open (and inbox updates while it's open), read "MapRadar map data" mails not yet saved, one at a time.
   - [x] Save them as `accountData.receivedMapData[mailId] = {sender, body (packed), saved}`. Chat line "saved N map data mails". Saved mails are deleted after a reload (2a).
   - [x] Tests in the Lua VM. The mail API calls were checked against the esoui source.
   - [x] Names of new maps (coded 2026-10-31, tests in the Lua VM): each saved mail is decoded, and maps with no zone value get their `GetMapNameById` name in `unknownMapNames`, which the app's import already reads. Names now stay until zone data covers the map, so mail names survive reloads.
   - [x] Clearing imported mails (coded 2026-10-31, tests in the Lua VM): the app only reads saved variables, so `/mr flush <time>` drops `receivedMapData` entries saved up to that time, never ones saved this session (not on disk yet). `/mr flush` alone shows the count, the newest saved time on disk and the usage.
   - [ ] In-game test: a second account mails the collector, then check `receivedMapData` after two reloads. With `/mr debug`, no "doesn't decode" line. Then `/mr flush` and `/mr flush <time>`.
   - [ ] Blazor import (later): checksum, decode format v1, results per contributor, map, engine and API version. New maps named from `unknownMapNames`. Keyed on the mail ID, so a mail saved again is harmless. After an import, show `/mr flush <newest saved time read>` to copy into chat.
2a. **Mailbox limits**: found 2026-10-30, deletion and the wait after a failed send coded 2026-10-30 in `DataSharing.lua`, not yet tested in game. An inbox holds about 72 mails (UESP, check in game), and mail to a full inbox fails instead of waiting. With many sharing players the collector's inbox fills almost at once and stays full, while saved variables stay small (about 0.8 KB per full mail).
   - [x] Developer mode deletes saved mails, but only those already in `receivedMapData` when the game loaded, so already on disk. Cycle: open the mailbox, reload, open it again. One request at a time with the reads, plain text only, chat line "deleted N map data mails saved earlier". Tests in the Lua VM.
   - [x] Send fewer, fuller mails (decided 2026-10-31): a full mail (64 maps without drifts) at once, from the first engine and API version that has one; otherwise the oldest version's maps once results have waited 7 days (`accountData.shareWaitingSince`, account-wide, restarted after a send that leaves maps, cleared when none are left). Chat line ", N more later". Coded 2026-10-31, tests in the Lua VM, not yet tested in game. README and the 0005 changelog updated.
   - [x] `/mr sharenow` for beta testers (added 2026-10-31, not in the README): the next mailbox opening sends what's unsent, with no wait for a full mail, the week, or the day after a failed send. Everything else still applies (consent, collector, the inbox list on screen), and the normal rule comes back after the send. It says why when nothing can go. Tests in the Lua VM, not yet tested in game.
   - [x] Back off after a failed send, a full inbox included: any failure or no answer waits a day with no chat line, and the reason goes to `/mr debug`. Only a send that went through shows a line (decided 2026-10-30). `accountData.shareRetryAfter`, account-wide, cleared on success. Coded 2026-10-30, tests in the Lua VM, not yet tested in game.
   - [x] Decide whether to use a separate collector account, so `@awamani`'s own mail is never blocked. **Decided 2026-10-31: keep `@awamani` for now.** The second account is the test sender.
   - [ ] In game: `/script d(MAIL_MAX_BODY_CHARACTERS, MAX_MAILS_PER_CATEGORY)` (body limit: 64 maps at 700; probably the inbox limit). Check the 72-mail limit, and with `/mr debug` on, the reason a sender gets from a full inbox. After the item 2 test, open the mailbox again and check the saved mails are deleted. A sender with fewer than 65 results gets "Not sending: N map results waiting for a full mail of 64, or until …" (for the item 1 test, use `/mr sharenow` before opening the mailbox).
3. **Quality info with every result**: coded 2026-10-28, not yet tested in game
   - [x] `ENGINE_VERSION` constant (1 = as released, 0 = unknown). Increase it when a saved value could come out differently.
   - [x] Addon version constant (`ADDON_VERSION` in `DataSharing.lua`, added with item 1).
   - [x] `worldScaleDataInfo[mapId] = {engine, api, points, coverage, how}` from every calculation trigger. The coefficient tables stay plain numbers. Remove an info entry wherever its simulated value is removed.
   - [x] One mail per engine and API version.
   - Open: after a future engine increase, keep older results (suggested) or clear them so maps are measured again.
4. **Performance**: radar loops optimized 2026-10-31 (item 10), not yet tested in game
   - [x] Measured in a Lua VM benchmark (scratchpad `bench-draw-loop.lua`: the real radar files, 160 world map pins, 2,000 HarvestMap nodes, every API call counted) and cut. Loops pause while the radar is off screen (menus, dialogues, either world map). Pins move with `SetAnchorOffsets`, and edge stacking re-runs only for pins on the edge. Pin callbacks fire only while the analyzer counts them, and shown pins are re-checked only after a settings change. API calls per second: turning 28,554 → 14,400, walking 3,676 → 2,668, menu or map open 248 → 46. Lua time standing still is down 90%. Final pin positions are identical.
   - [ ] Measure `MapRadar_SaveMapCoordinates` in game: it's now the "Calibrator ms/s" row in `/mr analyzer`. Consider skipping approximations on zone data maps.
5. **In-game test of everything**
   - [ ] Reload with no errors; the share setting and `/mr share`; collection with the calibrator window closed; `/mr pending` (2 points), `/mr recalibrate`, `/mr report`, `/mr analyzer`.
   - [ ] From item 10:
     - The radar follows walking, turning and group members as before, and pauses in menus and on both world maps.
     - Open the world map, browse another zone and close it: the radar shows the right pins. The game may leave the browsed map current, which was never checked.
     - Quest pointers (`showPointers`) and their length.
     - HarvestMap pins in the player's own colors.
     - The MapPins chest button icon, and the speedometer.
6. **Brewery check**: done 2026-10-28, no guard needed
   - [x] Olyve's Brewery shows map 7 Stonefalls with `true` inside and outside. No guard: grouping drops or clears interior points, and the entrance maps (1, 7, 143) are in `Autoscaled.lua`, so nobody collects there.
7. **Zone data sync**: done 2026-10-29, re-exported from the app
   - [x] The export skips category 0 groups. Battlegrounds 4v4v4 is now PVP, and Nowhere Vault and Globals are Neutral, so 821, 1284, 1285, 1426, 1427, 1510, 2790 and 2867 are in `ZoneData.lua`, and so are 27, 439 and 1782 from Globals.
   - [x] 1898 Gloomreach moved to The Reach and exported (0.0019121649).
   - [x] 2002 Ne Salas Cache Annex (named in game 2026-10-30) had an Autoscale value but no `Maps` row. Added to A Mortal's Touch and exported (0.0032855101). 1920 has the same name and is within 0.3%, so it's probably another stage of the same vault.
   - `ZoneData.lua` now holds every DB map with a value (2100), every DB value has a `Maps` row, and `Autoscaled.lua` matches DB version 3 (182 maps).
8. **Leftovers**
   - [x] At load, remove stored records with no points or whose map already has a simulated value (`RemoveUnusableStoredMaps`): coded 2026-10-29, not yet tested in game.
9. **Release**
   - [x] Check the live API version against 101051: the live esoui source (12.1.6, `86832f7b`, 2026-10-19) documents API 101051 (checked 2026-10-31). Every game function, event and constant new since 1.3.6 is in that doc or the live UI source; `DeleteMail` now takes one argument, as there.
   - [x] `Profiler.lua` and `InvokeAnalyzer.lua` ship (decided 2026-10-30). The profiler only times while `/mr analyzer` is on, and turning the analyzer on resets its counters: coded 2026-10-30, not yet tested in game.
   - [ ] README and ESOUI changelog: drafted 2026-10-30 (`README.md`, and the changelog in draft 0005), not yet reviewed.
   - [ ] Pull request to `main`, tag `v2.0.0`, package with `git archive --prefix=MapRadar/ -o MapRadar-2.0.0.zip v2.0.0`. `.gitattributes` leaves out `CLAUDE.md`, `.vscode`, `.gitignore` and itself (checked 2026-10-31: the zip has every file the manifest loads).

10. **Code review against the live esoui source (12.1.6)**: done 2026-10-31, fixes tested in the Lua VM, not yet tested in game. Details in 0004.
   - [x] Fixed:
     - Gamepad world map (`gamepad_worldMap`) not detected by the radar, the calibrator or `/mr recalibrate`.
     - The calibrator collected stand-in (`isSymbolicLocation`) positions.
     - In gamepad mode the share popup could count as "No thanks" without being shown.
     - `DeleteMail` arguments (earlier) and the MapPins chest icon path.
     - HarvestMap settings buttons past a gap weren't refreshed, and HarvestMap colors came from the defaults.
     - Pointer length got stuck below 64, and the calibrator counter list stayed on screen.
     - Speedometer timing.
   - Left as they are (harmless): the settings close button set up twice, 35 pin types missing from `PinTypeNames.lua` (debug names only), animation timelines not reused, global XML template names, and developer-window allocations.

11. **Map types**: coded 2026-10-31, tests in the Lua VM. Checked in game 2026-11-01: two solo dungeons, a zone (Hew's Bane) and a city (Rimmen), automatic typing included. Details in 0004.
   - [x] `MapTypes.lua`: `MapRadarMapTypes.TYPE` numbered as the app's `MapType.cs` (Unknown 0, Zone 1, Subzone 2, Delve 3, PublicDungeon 4, Dungeon 5, Trial 6, DungeonSolo 7). The rules read the player's state, so a map is typed only while the player is on it.
   - [x] The calibrator's 1 s loop types every map once per map change and after each loading screen, into `accountData.mapTypes[mapId]`. Unknown never replaces a saved type.
   - [x] The loading screen's type goes first (2026-11-01): addons do get `EVENT_PREPARE_FOR_JUMP` and its `zoneDisplayType`. Kept per zone for the session, so it's unknown after a reload inside an instance. Moon Hunter Keep (Solo) had no entrance POI, and only the loading screen named it.
   - [x] Format v1 has a 4-bit `mapType` per map (0 = unknown), so 65 maps per mail (64 since item 12). Still v1: no v1 mail was ever sent. 0003, README and the 0005 changelog updated.
   - [x] `/mr where` (developer mode, not in the README): type, reason and every signal, and saves the type. Also prints the map's parent zone, and since 2026-11-01 saves the name and parent when zone data has no value for the map (tests in the Lua VM).
   - [x] Parent zone (2026-11-01): every map in `unknownMapNames`, the collector's mail maps included, gets `unknownMapParents[mapId] = {zoneId, parentZoneId, parentName}`. Its zone comes from `GetMapInfoById`, and `GetParentZoneId` is followed up to a zone that is its own parent. Static, so nothing is sent for it. Kept and dropped with the name. A map's name and parent are saved with its value in `SaveMapScaleCoefficient` (all three save paths), not at the next load, so one reload writes all three for the import.
   - [ ] In game: `/mr where` in a delve, a public dungeon, a group dungeon, a trial, a house and a battleground. Also enter a delve through its door, to see whether a door transition gives a loading screen type too.
   - [ ] The app: import `mapTypes` into `Maps.MapType`, decode `mapType` from mails, and put new maps in the group named by `unknownMapParents` instead of "Ungrouped". To-do list in 0007 section 8. **First:** the app's decoder still has the format without `mapType` and would decode real mails wrong.
   - [ ] URL share (later): the parent zone and the name must reach the app too, since a web endpoint can't look them up. **Decided 2026-11-01:** developer mode will save the name, zone and parent of every map ID once per game update, and the app imports that table. Format v1 stays as it is. Not built (0007 section 9).

12. **Comparison with the game's own scale**: coded 2026-11-04, tests in the Lua VM, not yet tested in game. Background and measurements in draft 0008; details in 0004.
   - [x] `ApiMapScale.lua`: the current map's scale from `GetNormalizedWorldPosition` and `GetRawNormalizedWorldPosition`, with the rules found in game on Markarth and Blackreach (raw position only, steps up to 10 km that must agree, nil at piece edges or off the map position). Only for comparing: the radar never uses it.
   - [x] The calibrator samples it while it measures a map: on arrival, then every 200 m from earlier spots this session, at most 8 per map, a retry after 10 s when the game can't tell. Samples are kept with the stored points (`worldScaleDataUnresolved[mapId].apiScales`), so they survive reloads.
   - [x] At every save (live, at load, `/mr pending`), the value is compared with the samples' median. Over 0.5% (decided 2026-11-04) goes to `worldScaleDataApiDrift[mapId] = {value, scale, min, max, samples, drift, engine, api}`, removed with the value and when a later measurement agrees.
   - [x] Format v1: a 1-bit API drift per map, then the game's scale ×10¹⁰ in 29 bits only when it's 1. Mails are filled by bits: 64 maps, 44 if all drift. Still v1: no v1 mail was ever sent. New test vector. 0003, 0007, README and the 0005 changelog updated.
   - [ ] In game: with `/mr debug`, "[Calibrator] Map N agrees with the game's scale" or "differs" when a map's value is saved. Try a normal map and Blackreach: Greymoor Caverns.
   - [ ] The app: decode the drift field (0007 section 8, step 1) and a drift report (step 6).
   - [ ] Rebuild the beta zip: `MapRadar-2.0.0-beta1.zip` has the old format.

**Later:** group dungeon checks, format v2, and a URL or export option for other megaservers.
