-- Settings, read once per Lua state by every script of the mod. Change them in game under
-- Options > Mod Options > Matchmaking Fixes (saved to mods/saves/matchmaking_fixes.json).
-- A local_settings.lua next to mod.txt is also read (before the saved menu choices), e.g.
--   MatchmakingFixes.QUICKPLAY_FETCH = 100

MatchmakingFixes = MatchmakingFixes or {}
local MMF = MatchmakingFixes

local SAVE_DIR = rawget(_G, "SavePath") or "mods/saves/"
MMF._save_file = SAVE_DIR .. "matchmaking_fixes.json"
MMF._bans_file = SAVE_DIR .. "matchmaking_fixes_bans.json"

-- Menu settings: saved key = MMF field.
MMF.MENU_KEYS = {
	"HIDE_FULL_LOBBIES",
	"BETTER_QUICKPLAY",
	"QUICKPLAY_PREFER",
	"AVOID_KICKED_HOSTS",
	"FRIENDS_CACHE",
	"JOIN_REFUSALS",
	"JOIN_REASONS",
}
MMF.PREFER_CHOICES = { "heist", "briefing", "any" }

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

if not MMF._settings_loaded then
	MMF._settings_loaded = true

	-- Full lobbies: vanilla lists them (they use up the Maximum servers slots) and lets you try
	-- to join, which the host then refuses. Hidden here, and joining one from an invite or the
	-- Social Hub shows the vanilla "lobby is full" message before trying.
	MMF.HIDE_FULL_LOBBIES = true

	-- Quickplay: vanilla asks for only your Maximum servers count (30 by default) of lobbies,
	-- with no difficulty or other filter, then throws most of them away, so it often finds
	-- nothing. It then picks one in no particular order. Here it asks for QUICKPLAY_FETCH
	-- usable lobbies (200 is the lobby search maximum) and ranks them: lobbies not tried yet
	-- this session, then by QUICKPLAY_PREFER, then the ones with more players.
	-- QUICKPLAY_PREFER: "heist" = heists already running first (lobbies waiting in the
	-- briefing are often idle), "briefing" = lobbies that haven't started first, "any" = no
	-- preference.
	MMF.BETTER_QUICKPLAY = true
	MMF.QUICKPLAY_FETCH = 200
	MMF.QUICKPLAY_PREFER = "heist"

	-- Quickplay skips hosts that kicked you (until the game closes) or banned you (saved).
	MMF.AVOID_KICKED_HOSTS = true
	-- Hosts that banned us are remembered across game restarts for this long (a host's ban
	-- list is permanent until they clear it). Kicks are only remembered until the game closes.
	MMF.BAN_MEMORY_DAYS = 30
	MMF.BAN_MEMORY_MAX = 500

	-- Friends: CrimeNet checks every listed lobby's host against your friends list, and vanilla
	-- fetches the whole list for each check. The list is kept for FRIENDS_CACHE_SECONDS instead.
	MMF.FRIENDS_CACHE = true
	MMF.FRIENDS_CACHE_SECONDS = 10

	-- Join failures (lua/joins.lua). JOIN_REFUSALS: when the host refuses the join (game started,
	-- lobby full, banned...), leave and show why; vanilla ignores the refusal and stays stuck in
	-- the lobby. JOIN_REASONS: say why joining a lobby failed instead of only "Failed joining
	-- game", and leave lobbies that list your own account as host at once.
	MMF.JOIN_REFUSALS = true
	MMF.JOIN_REASONS = true

	MMF._mod_path = ModPath

	local f = io.open(ModPath .. "local_settings.lua", "r")
	if f then
		f:close()
		dofile(ModPath .. "local_settings.lua")
	end

	local saved = read_json(MMF._save_file)
	if saved then
		for _, key in ipairs(MMF.MENU_KEYS) do
			if saved[key] ~= nil and type(saved[key]) == type(MMF[key]) then
				MMF[key] = saved[key]
			end
		end
	end
	local valid = false
	for _, choice in ipairs(MMF.PREFER_CHOICES) do
		valid = valid or choice == MMF.QUICKPLAY_PREFER
	end
	if not valid then
		MMF.QUICKPLAY_PREFER = "heist"
	end
end

function MMF:save_settings()
	local data = {}
	for _, key in ipairs(self.MENU_KEYS) do
		data[key] = self[key]
	end
	write_json(self._save_file, data)
end

-- Session state lives in Global: a level or lobby load rebuilds the Lua state, Global survives.
function MMF.state()
	local s = Global.matchmaking_fixes
	if not s then
		s = {}
		Global.matchmaking_fixes = s
	end
	s.avoid_rooms = s.avoid_rooms or {}
	s.avoid_owners = s.avoid_owners or {}
	s.room_owners = s.room_owners or {}
	s.tried = s.tried or {}
	return s
end

function MMF.log(msg)
	log("[Matchmaking Fixes] " .. tostring(msg))
end

function MMF.open_slots()
	local mm = rawget(_G, "NetworkMatchMakingSTEAM")
	return mm and mm.OPEN_SLOTS or (tweak_data and tweak_data.max_players) or 4
end

-- Full-lobby checks assume every lobby has the same 4 slots as ours. With BigLobby (or any
-- mod that changes the slot count) each host picks its own lobby size, so they step aside.
function MMF.fixed_slots()
	return MMF.open_slots() == 4 and rawget(_G, "BigLobbyGlobals") == nil
end

-- "Hide full lobbies" (CrimeNet, server list, join checks). Quickplay skips full lobbies
-- whenever MMF.fixed_slots() holds.
function MMF.full_checks()
	return MMF.HIDE_FULL_LOBBIES and MMF.fixed_slots()
end

local function now_seconds()
	return os.time()
end

-- Saved bans: { [host id] = time banned }. Read once per game, kept in Global.
function MMF:bans()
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

function MMF:save_bans()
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

function MMF:forget_bans()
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
function MMF:avoid(room_id, owner_id, why, banned)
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

function MMF:is_avoided(room_id, owner_id)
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
