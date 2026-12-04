-- Settings, read once per Lua state by every script of the mod. Change them in game under
-- Options > Mod Options > Lobby & Join Fixes (saved to mods/saves/lobby_join_fixes.json).
-- A local_settings.lua next to mod.txt is also read (before the saved menu choices), e.g.
--   LobbyJoinFixes.QUICKPLAY_FETCH = 100

LobbyJoinFixes = LobbyJoinFixes or {}
local LJF = LobbyJoinFixes

local SAVE_DIR = rawget(_G, "SavePath") or "mods/saves/"
LJF._save_file = SAVE_DIR .. "lobby_join_fixes.json"
LJF._bans_file = SAVE_DIR .. "lobby_join_fixes_bans.json"

-- Menu settings: saved key = LJF field.
LJF.MENU_KEYS = {
	"HIDE_FULL_LOBBIES",
	"BETTER_QUICKPLAY",
	"QUICKPLAY_PREFER",
	"AVOID_KICKED_HOSTS",
	"FRIENDS_CACHE",
	"JOIN_REFUSALS",
	"JOIN_REASONS",
	"CLEAN_DISCONNECT",
}
LJF.PREFER_CHOICES = { "heist", "briefing", "any" }

local function read_json(path)
	local f = io.open(path, "r")
	if not f then
		return nil
	end
	local text = f:read("*all")
	f:close()
	local ok, data = pcall(json.decode, text)
	return ok and type(data) == "table" and data or nil
end

local function write_json(path, data)
	local f = io.open(path, "w+")
	if f then
		f:write(json.encode(data))
		f:close()
	end
end

-- This mod was called Matchmaking Fixes up to 1.2.0, in the folder mods/Matchmaking Fixes.
-- Installing it under its new folder leaves the old one in place, and both would hook the same
-- functions. When the old copy is running this session, this one does nothing (STEP_ASIDE); the
-- menu turns the old copy off in BLT's mod list and asks for a restart (lua/menu.lua).
local function find_old_copy()
	local blt = rawget(_G, "BLT")
	local mods = blt and blt.Mods and blt.Mods:Mods()
	for _, mod in pairs(mods or {}) do
		local path = tostring(mod:GetPath() or ""):gsub("\\", "/")
		if path:find("/Matchmaking Fixes/$") or mod:GetName() == "Matchmaking Fixes" then
			return mod
		end
	end
end

if LJF.STEP_ASIDE == nil then
	local ok, old = pcall(find_old_copy)
	LJF.OLD_COPY = ok and old or nil
	LJF.STEP_ASIDE = LJF.OLD_COPY ~= nil and LJF.OLD_COPY:WasEnabledAtStart() and true or false
end

if not LJF._settings_loaded then
	LJF._settings_loaded = true

	-- Saved settings and bans from Matchmaking Fixes carry over once.
	for _, pair in ipairs({
		{ LJF._save_file, SAVE_DIR .. "matchmaking_fixes.json" },
		{ LJF._bans_file, SAVE_DIR .. "matchmaking_fixes_bans.json" },
	}) do
		if not read_json(pair[1]) then
			local old = read_json(pair[2])
			if old then
				write_json(pair[1], old)
			end
		end
	end

	-- Full lobbies: vanilla lists them (they use up the Maximum servers slots) and lets you try
	-- to join, which the host then refuses. Hidden here, and joining one from an invite or the
	-- Social Hub shows the vanilla "lobby is full" message before trying.
	LJF.HIDE_FULL_LOBBIES = true

	-- Quickplay: vanilla asks for only your Maximum servers count (30 by default) of lobbies,
	-- with no difficulty or other filter, then throws most of them away, so it often finds
	-- nothing. It then picks one in no particular order. Here it asks for QUICKPLAY_FETCH
	-- usable lobbies (200 is the lobby search maximum) and ranks them: lobbies not tried yet
	-- this session, then by QUICKPLAY_PREFER, then the ones with more players.
	-- QUICKPLAY_PREFER: "heist" = heists already running first (lobbies waiting in the
	-- briefing are often idle), "briefing" = lobbies that haven't started first, "any" = no
	-- preference.
	LJF.BETTER_QUICKPLAY = true
	LJF.QUICKPLAY_FETCH = 200
	LJF.QUICKPLAY_PREFER = "heist"

	-- Quickplay skips hosts that kicked you (until the game closes) or banned you (saved).
	LJF.AVOID_KICKED_HOSTS = true
	-- Hosts that banned us are remembered across game restarts for this long (a host's ban
	-- list is permanent until they clear it). Kicks are only remembered until the game closes.
	LJF.BAN_MEMORY_DAYS = 30
	LJF.BAN_MEMORY_MAX = 500

	-- Friends: CrimeNet checks every listed lobby's host against your friends list, and vanilla
	-- fetches the whole list for each check. The list is kept for FRIENDS_CACHE_SECONDS instead.
	LJF.FRIENDS_CACHE = true
	LJF.FRIENDS_CACHE_SECONDS = 10

	-- Join failures (lua/joins.lua). JOIN_REFUSALS: when the host refuses the join (game started,
	-- lobby full, banned...), leave and show why; vanilla ignores the refusal and stays stuck in
	-- the lobby. JOIN_REASONS: say why joining a lobby failed instead of only "Failed joining
	-- game", and leave lobbies that list your own account as host at once.
	LJF.JOIN_REFUSALS = true
	LJF.JOIN_REASONS = true

	-- Quick rejoins (lua/disconnect.lua): when the host leaves or you leave, hold the game's
	-- Network:set_disconnected() for half a second so its last queued packet goes out first;
	-- vanilla's way leaves a one-sided Epic connection for 45 s that makes a rejoin fail.
	LJF.CLEAN_DISCONNECT = true

	LJF._mod_path = ModPath

	local f = io.open(ModPath .. "local_settings.lua", "r")
	if f then
		f:close()
		dofile(ModPath .. "local_settings.lua")
	end

	local saved = read_json(LJF._save_file)
	if saved then
		for _, key in ipairs(LJF.MENU_KEYS) do
			if saved[key] ~= nil and type(saved[key]) == type(LJF[key]) then
				LJF[key] = saved[key]
			end
		end
	end
	local valid = false
	for _, choice in ipairs(LJF.PREFER_CHOICES) do
		valid = valid or choice == LJF.QUICKPLAY_PREFER
	end
	if not valid then
		LJF.QUICKPLAY_PREFER = "heist"
	end
end

function LJF:save_settings()
	local data = {}
	for _, key in ipairs(self.MENU_KEYS) do
		data[key] = self[key]
	end
	write_json(self._save_file, data)
end

-- Session state lives in Global: a level or lobby load rebuilds the Lua state, Global survives.
function LJF.state()
	local s = Global.lobby_join_fixes
	if not s then
		s = {}
		Global.lobby_join_fixes = s
	end
	s.avoid_rooms = s.avoid_rooms or {}
	s.avoid_owners = s.avoid_owners or {}
	s.room_owners = s.room_owners or {}
	s.tried = s.tried or {}
	return s
end

function LJF.log(msg)
	log("[Lobby & Join Fixes] " .. tostring(msg))
end

function LJF.open_slots()
	local mm = rawget(_G, "NetworkMatchMakingSTEAM")
	return mm and mm.OPEN_SLOTS or (tweak_data and tweak_data.max_players) or 4
end

-- Full-lobby checks assume every lobby has the same 4 slots as ours. With BigLobby (or any
-- mod that changes the slot count) each host picks its own lobby size, so they step aside.
function LJF.fixed_slots()
	return LJF.open_slots() == 4 and rawget(_G, "BigLobbyGlobals") == nil
end

-- "Hide full lobbies" (CrimeNet, server list, join checks). Quickplay skips full lobbies
-- whenever LJF.fixed_slots() holds.
function LJF.full_checks()
	return LJF.HIDE_FULL_LOBBIES and LJF.fixed_slots()
end

local function now_seconds()
	return os.time()
end

-- Saved bans: { [host id] = time banned }. Read once per game, kept in Global.
function LJF:bans()
	local s = self.state()
	if not s.bans then
		s.bans = {}
		local data = read_json(self._bans_file)
		local cutoff = now_seconds() - self.BAN_MEMORY_DAYS * 86400
		if data then
			for id, t in pairs(data) do
				if type(t) == "number" and t >= cutoff then
					s.bans[tostring(id)] = t
				end
			end
		end
	end
	return s.bans
end

function LJF:save_bans()
	local bans = self:bans()
	local list = {}
	for id, t in pairs(bans) do
		table.insert(list, { id = id, t = t })
	end
	if #list > self.BAN_MEMORY_MAX then
		table.sort(list, function(a, b)
			return a.t > b.t
		end)
		for i = #list, self.BAN_MEMORY_MAX + 1, -1 do
			bans[list[i].id] = nil
		end
	end
	write_json(self._bans_file, bans)
end

function LJF:forget_bans()
	local s = self.state()
	local n = 0
	for _ in pairs(self:bans()) do
		n = n + 1
	end
	s.bans = {}
	s.avoid_rooms = {}
	s.avoid_owners = {}
	write_json(self._bans_file, {})
	self.log("forgot " .. n .. " saved bans and this session's kicks")
	return n
end

-- Remembers a lobby (and its host) to skip in quickplay. banned = also saved to disk.
function LJF:avoid(room_id, owner_id, why, banned)
	if not self.AVOID_KICKED_HOSTS then
		return
	end
	local s = self.state()
	owner_id = owner_id or (room_id and s.room_owners[tostring(room_id)])
	if room_id then
		s.avoid_rooms[tostring(room_id)] = true
	end
	if owner_id then
		s.avoid_owners[tostring(owner_id)] = true
		if banned then
			self:bans()[tostring(owner_id)] = now_seconds()
			self:save_bans()
		end
	end
	self.log("quickplay will skip host " .. tostring(owner_id or "?") .. " / lobby " .. tostring(room_id or "?")
		.. " (" .. tostring(why) .. (banned and owner_id and ", saved" or "") .. ")")
end

function LJF:is_avoided(room_id, owner_id)
	if not self.AVOID_KICKED_HOSTS then
		return false
	end
	local s = self.state()
	if room_id and s.avoid_rooms[tostring(room_id)] then
		return true
	end
	if owner_id and (s.avoid_owners[tostring(owner_id)] or self:bans()[tostring(owner_id)]) then
		return true
	end
	return false
end
