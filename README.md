# Lobby & Join Fixes

Formerly Matchmaking Fixes (up to 1.2.0).

SuperBLT mod for PAYDAY 2. Fixes in the lobby search, quickplay, joining and friend checks. Everything is local: nothing extra is sent to other players, and other players need nothing.

## Requirements

- [SuperBLT](https://superblt.znix.xyz/)

## Installation

Extract the zip into `PAYDAY 2/mods/`, so the folder is `PAYDAY 2/mods/Lobby & Join Fixes/`.

Updating from Matchmaking Fixes: delete the `mods/Matchmaking Fixes` folder. If it is still there, the old copy runs for one more session while this one stays off, then it is turned off in the BLT mod list and a message asks you to restart. Saved settings and bans carry over (`matchmaking_fixes*.json` are copied to `lobby_join_fixes*.json` once).

## What it fixes

### Full lobbies

Apart from the **New servers only** filter, vanilla never looks at the player count. Full lobbies come back from the search (and use up your **Maximum servers** slots), CrimeNet shows them, and joining one fails (Epic or the host refuses it).

- The search asks the lobby backend for lobbies with `num_players` at most 3 (one below `OPEN_SLOTS`). This is the same key the **New servers only** filter uses; when that filter is on, it is left alone.
- `is_server_ok` also rejects a lobby whose member count is already full, in case a host's `num_players` is out of date.
- Joining a full lobby from an invite, the Social Hub or the server list shows the vanilla "lobby is full" message instead of trying. Not for the lobby you just left: Epic can still count you in it for a while, so a rejoin is always tried.
- With BigLobby loaded (or any `OPEN_SLOTS` other than 4), all of this steps aside: each BigLobby host picks its own lobby size, so "full" can't be told from the member count.

### Quickplay

Vanilla `CrimeNetManager:join_quick_play_game`:

- searches without your CrimeNet filters or its own settings (only the filters vanilla always sets: game version, mods, One Down) but keeps your **Maximum servers** count (30 by default), so it gets 30 lobbies of any difficulty and state, then throws away most of them (wrong difficulty, stealth/loud, mutators, host level). It often finds nothing.
- picks the first match in table order, which is no order at all. It never looks at the lobby state or player count, and can pick a full lobby.
- keeps its "already tried" list inside the saved quickplay settings table, so every pick is appended to your profile and saved, forever.
- sends you straight back to a host who just kicked you.
- shares the search callback with CrimeNet's own refresh (every 5 s), which can take it over while quickplay waits; the click then does nothing.

Here quickplay runs a filtered search that asks only for lobbies it can use: standard game mode (no Crime Spree or Holdout), your quickplay difficulty, hosts at or above your quickplay minimum level, and not full, up to 200 lobbies (the lobby search maximum). Your CrimeNet filters (difficulty, state, contract, tactic, job level, game mode...) are put aside for that one search and restored right after; the ones vanilla always applies stay. CrimeNet's refresh waits until the result is in. It then applies the same checks as vanilla, skips hosts that kicked you this session or banned you, and ranks what is left:

1. lobbies not tried yet this session (then the oldest attempt first),
2. heists already running before lobbies waiting in the briefing (`QUICKPLAY_PREFER`, because lobbies sitting in the briefing are often idle),
3. more players first,
4. random among equals.

The log line lists why lobbies were skipped (difficulty, stealth/loud, host level, full...). Quickplay's own level range setting matters a lot: with a range of 0, only hosts of exactly your level qualify.

The old tried-list entries are removed from the saved settings the first time quickplay runs.

This only applies to quickplay, so it needs **Better quickplay** on. A kick counts when the host sends `kick_peer` for you with reason 0 (kicked) or 6 (banned), or answers a join with BANNED. Removals for a lost connection or a failed authentication don't count. Kicks are remembered until the game closes. Bans are saved to `mods/saves/lobby_join_fixes_bans.json` for 30 days, since a host's ban list keeps you out of their lobbies anyway.

### Join refusals

Hosts refuse a join (game started, lobby full, banned, level too low...) with `join_request_reply`. Vanilla `ClientNetworkSession:on_join_request_reply` only handles OK, FAILED_CONNECT, AUTH_FAILED and ALREADY_JOINED. For any other answer it clears the join callback and the 20 s join timeout but never drops the host: no message shows, Cancel does nothing, and you stay in the host's lobby until the link times out (17-33 s). Every other join fails meanwhile with `EOS_Lobby_PresenceLobbyExists`.

Here the host is dropped and the answer goes to the join callback, as vanilla already does for the same codes in `on_auth_request_received`: the matching vanilla message shows and the lobby is left. This is also what lets a BANNED answer reach the ban memory above.

### Failed joins

Vanilla `NetworkMatchMakingSTEAM:join_server` shows "Failed joining game" for every result of `Steam:join_lobby` except success. Here:

| Result | Shown |
|---|---|
| `EOS_Lobby_TooManyPlayers` | vanilla "lobby is full" |
| `EOS_NotFound` | vanilla "lobby no longer exists" |
| `EOS_Lobby_NoPermission` | "This lobby won't let you in" (usually you were kicked from it) |
| `EOS_Lobby_PresenceLobbyExists` | "You're still in your previous lobby" (Epic keeps the last lobby for 10-90 s); the previous lobby is also left once more |
| anything else | "Failed joining game" plus the error code |

A lobby that lists your own Epic account as its host (an Epic glitch, often right after a game update) makes the game handshake with itself and always time out after 20 s, then blocks other joins. It is left at once with a message instead.

Leaving a lobby right after joining it does nothing unless its callbacks were set up first (no `LeavingLobby` in the EOS SDK log, `PresenceLobbyExists` until a restart). Vanilla calls `setup_callbacks` right after a successful join, so the mod does the same, with empty callbacks, before leaving.

### Quick rejoins

Rejoining someone right after they left (the host left or used a lobby-recreate mod, or a teammate left and you follow them) often failed with "Failed joining game" after 20 s, and worked if you waited about a minute.

When the host leaves, vanilla `ClientNetworkSession:_soft_remove_peer` calls `Network:set_disconnected()` right away, and when you leave a lobby, `BaseNetworkSession:prepare_to_close` does the same. That engine call closes the Epic P2P connections at once, while the engine still has a packet queued for that player, and the packet goes out a few ms later. Epic's P2P layer treats a send on a closed connection as a new connection request: a one-sided connection opens that the other game never uses, and Epic keeps it until its 45 s timeout. A join to the same player in that window sends its packets into it and times out.

I traced this with a logging proxy for Epic's P2P functions plus marker lines from Lua in the same log: `set_peer_left` → `remove_peer` → `_soft_remove_peer` → `Network:set_disconnected` (connection closed) → a 9-byte send 3 ms later → a connection that never delivered anything until Epic dropped it 45 s later.

Here both functions run as usual, except that their `Network:set_disconnected()` call is held for 0.5 s, so the queued packet goes out on the still-open connection first. Every other `Network` call inside them goes through unchanged (the `Network` global is swapped for a pass-through stand-in only while they run). If the network stops in the meantime, `stop_network` disconnects everything itself and the held call is dropped. Result in my tests: rejoining after the host recreated the lobby took 1 s instead of failing after 20 s, and none of 6 closes left a dead connection behind.

### Friend checks

CrimeNet asks "is this host my friend?" for every lobby it lists, every refresh (about every 5 s), and the server list items ask again. Vanilla `NetworkAccountSTEAM:is_player_friend` fetches your whole friends list (`Steam:friends()`, which goes to the platform layer) for each of those checks. The list is now fetched at most once every 10 s and looked up by id (ids are strings; if one ever isn't, the kept list is searched with `==` like vanilla). Measured with 380 friends: one fetch takes about 4 ms, so with 40 lobbies listed, vanilla spends about 160 ms on friend checks per CrimeNet refresh, every 5 seconds. Once a minute, the BLT log shows how many friend checks reused the list.

## Settings

In game under **Options > Mod Options > Lobby & Join Fixes** (saved to `mods/saves/lobby_join_fixes.json`):

- **Hide full lobbies** (on). Steps aside with BigLobby.
- **Better quickplay** (on). Off = vanilla quickplay.
- **Quickplay prefers**: In heist (default: heists already running), Briefing (lobbies that haven't started), or Any.
- **Skip hosts who kicked or banned you** (on; quickplay only), and a **Forget kicks and bans** button.
- **Keep the friends list** (on)
- **Leave when the host refuses** (on)
- **Say why a join failed** (on), which includes leaving self-hosted lobbies
- **Fix quick rejoins** (on)

`lua/settings.lua` also has `QUICKPLAY_FETCH` (200), `FRIENDS_CACHE_SECONDS` (10), `BAN_MEMORY_DAYS` (30) and `BAN_MEMORY_MAX` (500); a `local_settings.lua` next to `mod.txt` can change them without editing the file.

## Log

Lines start with `[Lobby & Join Fixes]` in the BLT log (`mods/logs/`):

- `lobby search: 30 lobbies returned, 0 full (left out of the list)`: printed when the numbers change. "Full" counts full lobbies the backend still sent.
- `quickplay: 38 lobbies returned, 34 match (host level 89-100, sm_wish); skipped: 3 full, 1 not joinable; joining <host> (in heist, 3/4 players)`
- `quickplay will skip host <id> / lobby <id> (banned us, saved)`
- `join refused by host <name> (<id>): GAME_STARTED (reply 3); left the lobby instead of waiting for the link to time out`
- `lobby join failed (EOS_Lobby_TooManyPlayers): showed "lobby is full" instead of "Failed joining game"`
- `the host left: closing the connections in 0.5 s instead of at once, so the last packets go out first`, then `closed the connections (the host left, 0.5 s later)`
- `friends: 380 friends, list fetched in 4.0 ms; kept for 10s`, then once a minute: `friends: 380 friends, list fetched 6 times in 60s (last fetch 4.0 ms); 540 friend checks used the kept list`

## Compatibility

- Wraps `NetworkMatchMakingSTEAM:search_lobby`, `is_server_ok`, `join_server_with_check`, `join_server` and `_call_callback`, `ConnectionNetworkHandler:kick_peer`, `ClientNetworkSession:on_join_request_reply` and `MenuManager:show_peer_banned_dialog`, `ClientNetworkSession:_soft_remove_peer`, `BaseNetworkSession:prepare_to_close` and `NetworkManager:stop_network` (pre-hook), and calls the originals, so other mods that wrap them still run.
- Replaces `NetworkAccountSTEAM:is_player_friend` and `get_friend_user` while **Keep the friends list** is on (a mod that wrapped them earlier is skipped then).
- During `join_server` it swaps `Steam.join_lobby` for the duration of the call. When the join result comes back, it swaps `show_failed_joining_dialog` on `managers.menu` for the duration of vanilla's result callback. Both are restored right after.
- Replaces `CrimeNetManager:join_quick_play_game` (with `BETTER_QUICKPLAY` on). A mod that also replaces quickplay wins or loses depending on load order.
- Network Crash Guards 1.10 and older had the join refusal and failed join fixes. If such a copy is installed, it handles them and this mod steps aside; Network Crash Guards 2.0.0 no longer has them.
- Works alongside BeardLib's custom map filter and VanillaHUD Plus's server list.
- With BigLobby, the full-lobby checks step aside (lobby sizes differ per host); the rest works as usual.
- Quickplay's search runs through `search_lobby` with `LobbyJoinFixes._quickplay_search` (`MatchmakingFixes._quickplay_search` before 1.3.0) set to true for the duration of the call. A mod that changes lobby searches (for example to filter heists) can check it and leave quickplay's search alone.

## Limitations

- The lobby backend is not visible from Lua. The `num_players` search filter uses a comparison the game already uses for other keys (`equalto_less_than`), and `is_server_ok` catches anything that slips through.
- The friends list cache removes the repeated fetches Lua makes. If the backend also rate-limits something on its own side (for example the friends-only search), that part is out of reach for a Lua mod.

## License

MIT, see [LICENSE](LICENSE).
