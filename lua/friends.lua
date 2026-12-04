-- Friend checks.
--
-- CrimeNet asks "is this host my friend?" for every lobby it lists, on every refresh (and the
-- server list items ask again). Vanilla NetworkAccountSTEAM:is_player_friend fetches the whole
-- friends list from the platform layer (Steam:friends() -> Distribution:friends()) for each of
-- those checks. With a long friends list that is a lot of work every few seconds.
-- Here the list is fetched at most once every FRIENDS_CACHE_SECONDS and looked up by id.
-- Ids are strings, so the lookup matches vanilla's ==; if one ever isn't, the kept list is
-- searched with == like vanilla does.

dofile(ModPath .. "lua/settings.lua")
local LJF = LobbyJoinFixes
if LJF.STEP_ASIDE then
	return -- the old Matchmaking Fixes copy is running this session (see settings.lua)
end
local NA = NetworkAccountSTEAM

local clock = os.clock

local function now()
	if TimerManager and TimerManager.wall then
		return TimerManager:wall():time()
	end
	return clock()
end

local cache = {
	t = nil,
	by_id = nil,
	list = nil,
	string_ids = true,
	count = 0,
	fetch_ms = 0,
	hits = 0,
	fetches = 0,
	report_t = nil,
}

local function report(t)
	if not cache.report_t then
		cache.report_t = t
		return
	end
	if t - cache.report_t < 60 then
		return
	end
	if cache.hits > 0 then
		LJF.log(string.format("friends: %d friends, list fetched %d times in %ds (last fetch %.1f ms); %d friend checks used the kept list",
			cache.count, cache.fetches, math.floor(t - cache.report_t), cache.fetch_ms, cache.hits))
	end
	cache.report_t = t
	cache.hits = 0
	cache.fetches = 0
end

-- Returns { [id] = friend } or nil when not logged on.
local function friends_by_id()
	if not (Steam and Steam.logged_on and Steam:logged_on()) then
		return nil
	end

	local t = now()
	if cache.by_id and cache.t and t - cache.t < LJF.FRIENDS_CACHE_SECONDS and t >= cache.t then
		cache.hits = cache.hits + 1
		report(t)
		return cache.by_id
	end

	local c0 = clock()
	local list = Steam:friends() or {}
	cache.fetch_ms = (clock() - c0) * 1000

	local by_id, count, string_ids = {}, 0, true
	for _, friend in ipairs(list) do
		local id = friend:id()
		if id ~= nil then
			by_id[id] = friend
			count = count + 1
			string_ids = string_ids and type(id) == "string"
		end
	end

	cache.list = list
	cache.string_ids = string_ids
	cache.by_id = by_id
	cache.count = count
	cache.t = t
	cache.fetches = cache.fetches + 1
	if not cache.first_logged then
		cache.first_logged = true
		LJF.log(string.format("friends: %d friends, list fetched in %.1f ms; kept for %ds", count, cache.fetch_ms, LJF.FRIENDS_CACHE_SECONDS))
	end
	report(t)
	return by_id
end

-- The friend with this id from the kept list, or nil.
local function find_friend(player_id)
	local by_id = friends_by_id()
	if not by_id or player_id == nil then
		return nil
	end
	if by_id[player_id] or (cache.string_ids and type(player_id) == "string") then
		return by_id[player_id]
	end
	for _, friend in ipairs(cache.list) do
		if friend:id() == player_id then
			return friend
		end
	end
end

if NA and not NA._lobby_join_fixes then
	NA._lobby_join_fixes = true

	local is_player_friend = NA.is_player_friend
	function NA:is_player_friend(player_id, ...)
		if not LJF.FRIENDS_CACHE then
			return is_player_friend(self, player_id, ...)
		end
		if find_friend(player_id) then
			return true
		end
		-- Same fallback as vanilla (Social Hub friends and the like).
		return NA.super.is_player_friend(self, player_id, ...)
	end

	local get_friend_user = NA.get_friend_user
	function NA:get_friend_user(player_id, ...)
		if not LJF.FRIENDS_CACHE then
			return get_friend_user(self, player_id, ...)
		end
		return find_friend(player_id)
	end
end
