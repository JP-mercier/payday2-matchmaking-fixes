# Matchmaking Fixes

SuperBLT mod for PAYDAY 2. Fixes in the lobby search, quickplay and friend checks. Everything is local: nothing extra is sent to other players, and other players need nothing.

## Requirements

- [SuperBLT](https://superblt.znix.xyz/)

## Installation

Extract the zip into `PAYDAY 2/mods/`, so the folder is `PAYDAY 2/mods/Matchmaking Fixes/`.

## What it fixes

### Full lobbies

Vanilla never looks at the player count. Full lobbies come back from the search (and use up your **Maximum servers** slots), CrimeNet shows them, and joining one only fails when the host answers.

- The search asks the lobby backend for lobbies with `num_players` at most 3 (one below `OPEN_SLOTS`, so it follows BigLobby-style mods). This is the same key the **New servers only** filter uses; when that filter is on, it is left alone.
- `is_server_ok` also rejects a lobby whose member count is already full, in case a host's `num_players` is out of date.
- Joining a full lobby from an invite, the Social Hub or the server list shows the vanilla "lobby is full" message instead of trying.

### Quickplay

Vanilla `CrimeNetManager:join_quick_play_game`:

- searches with no filters at all but keeps your **Maximum servers** count (30 by default), so it gets 30 lobbies of any difficulty and state, then throws away most of them (wrong difficulty, stealth/loud, mutators, host level). It often finds nothing.
- picks the first match in table order, which is no order at all. It never looks at the lobby state or player count, and can pick a full lobby.
- keeps its "already tried" list inside the saved quickplay settings table, so every pick is appended to your profile and saved, forever.
- sends you straight back to a host who just kicked you.

Here quickplay runs a filtered search that asks only for lobbies it can use: standard game mode (no Crime Spree or Holdout), your quickplay difficulty, hosts at or above your quickplay minimum level, and not full, up to 200 lobbies (the lobby search maximum). Your CrimeNet filters are put aside for that one search and restored right after. It then applies the same checks as vanilla, skips hosts that kicked you this session or banned you, and ranks what is left:

1. lobbies not tried yet this session (then the oldest attempt first),
2. heists already running before lobbies waiting in the briefing (`QUICKPLAY_PREFER`, because lobbies sitting in the briefing are often idle),
3. more players first,
4. random among equals.

The log line lists why lobbies were skipped (difficulty, stealth/loud, host level, full...). Quickplay's own level range setting matters a lot: with a range of 0, only hosts of exactly your level qualify.

The old tried-list entries are removed from the saved settings the first time quickplay runs.

A kick counts when the host sends `kick_peer` for you with reason 0 (kicked) or 6 (banned), or answers a join with BANNED. Removals for a lost connection or a failed authentication don't count. Kicks are remembered until the game closes. Bans are saved to `mods/saves/matchmaking_fixes_bans.json` for 30 days, since a host's ban list keeps you out of their lobbies anyway.

### Friend checks

CrimeNet asks "is this host my friend?" for every lobby it lists, every refresh (about every 5 s), and the server list items ask again. Vanilla `NetworkAccountSTEAM:is_player_friend` fetches your whole friends list (`Steam:friends()`, which goes to the platform layer) for each of those checks. The list is now fetched at most once every 10 s and looked up by id. Measured with 380 friends: one fetch takes about 4 ms, so with 40 lobbies listed, vanilla spends about 160 ms on friend checks per CrimeNet refresh, every 5 seconds. With a long friends list, this is likely part of the slowdowns players with many friends report. Once a minute, the BLT log shows how many friend checks reused the list.

## Settings

In game under **Options > Mod Options > Matchmaking Fixes** (saved to `mods/saves/matchmaking_fixes.json`):

- **Hide full lobbies** (on)
- **Better quickplay** (on). Off = vanilla quickplay.
- **Quickplay prefers**: In heist (default: heists already running), Briefing (lobbies that haven't started), or Any.
- **Skip hosts who kicked or banned you** (on), and a **Forget kicks and bans** button.
- **Keep the friends list** (on)

`lua/settings.lua` also has `QUICKPLAY_FETCH` (200) and `FRIENDS_CACHE_SECONDS` (10); a `local_settings.lua` next to `mod.txt` can change them without editing the file.

## Log

Lines start with `[Matchmaking Fixes]` in the BLT log (`mods/logs/`):

- `lobby search: 30 lobbies returned, 0 full (hidden)`: printed when the numbers change.
- `quickplay: 38 lobbies returned, 34 match (host level 89-100, sm_wish); skipped: 3 full, 1 not joinable; joining <host> (in heist, 3/4 players)`
- `quickplay will skip host <id> / lobby <id> (banned us, saved)`
- `friends: 380 friends, list fetched in 4.0 ms; kept for 10s`, then once a minute: `friends: 380 friends, list fetched 6 times in 60s (4.0 ms each); 540 friend checks used the kept list`

## Compatibility

- Wraps `NetworkMatchMakingSTEAM:search_lobby`, `is_server_ok`, `join_server_with_check`, `join_server` and `_call_callback`, `NetworkAccountSTEAM:is_player_friend` and `get_friend_user`, `ConnectionNetworkHandler:kick_peer` and `MenuManager:show_peer_banned_dialog`, and calls the originals. Other mods that wrap them still run.
- Replaces `CrimeNetManager:join_quick_play_game` (with `BETTER_QUICKPLAY` on). A mod that also replaces quickplay wins or loses depending on load order.
- Works alongside BeardLib's custom map filter and VanillaHUD Plus's server list.
- Quickplay's search runs through `search_lobby` with `MatchmakingFixes._quickplay_search` set to true for the duration of the call. A mod that changes lobby searches (for example to filter heists) can check it and leave quickplay's search alone.

## Limitations

- The lobby backend is not visible from Lua. The `num_players` search filter uses a comparison the game already uses for other keys (`equalto_less_than`), and `is_server_ok` catches anything that slips through.
- The friends list cache removes the repeated fetches Lua makes. If the backend also rate-limits something on its own side (for example the friends-only search), that part is out of reach for a Lua mod.

## License

MIT, see [LICENSE](LICENSE).
