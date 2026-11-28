-- Friend checks.
--
-- CrimeNet asks "is this host my friend?" for every lobby it lists, on every refresh (and the
-- server list items ask again). Vanilla NetworkAccountSTEAM:is_player_friend fetches the whole
-- friends list from the platform layer (Steam:friends() -> Distribution:friends()) for each of
-- those checks. With a long friends list that is a lot of work every few seconds, and it is
-- the likely source of the slowdowns and rate limiting people with many friends report.
-- Here the list is fetched at most once every FRIENDS_CACHE_SECONDS and looked up by id.

dofile(ModPath .. "lua/settings.lua")
local MMF = MatchmakingFixes
local NA = NetworkAccountSTEAM

local clock = os and os.clock or function()
	return 0
end

local function now()
	if TimerManager and TimerManager.wall then
		return TimerManager:wall():time()
	end
	return clock()
end

local cache = {
	t = nil,
	by_id = nil,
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
		MMF.log(string.format("friends: %d friends, list fetched %d times in %ds (%.1f ms each); %d friend checks used the kept list",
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
	if cache.by_id and cache.t and t - cache.t < MMF.FRIENDS_CACHE_SECONDS and t >= cache.t then
		cache.hits = cache.hits + 1
		report(t)
		return cache.by_id
	end

	local c0 = clock()
	local list = Steam:friends() or {}
	cache.fetch_ms = (clock() - c0) * 1000

	local by_id, count = {}, 0
	for _, friend in ipairs(list) do
		local id = friend:id()
		if id ~= nil then
			by_id[id] = friend
			count = count + 1
		end
	end

	cache.by_id = by_id
	cache.count = count
	cache.t = t
	cache.fetches = cache.fetches + 1
	if not cache.first_logged then
		cache.first_logged = true
		MMF.log(string.format("friends: %d friends, list fetched in %.1f ms; kept for %ds", count, cache.fetch_ms, MMF.FRIENDS_CACHE_SECONDS))
	end
	report(t)
	return by_id
end

if NA and not NA._matchmaking_fixes then
	NA._matchmaking_fixes = true

	local is_player_friend = NA.is_player_friend
	function NA:is_player_friend(player_id, ...)
		if not MMF.FRIENDS_CACHE then
			return is_player_friend(self, player_id, ...)
		end
		local by_id = friends_by_id()
		if by_id and player_id ~= nil and by_id[player_id] then
			return true
		end
		-- Same fallback as vanilla (Social Hub friends and the like).
		return NA.super.is_player_friend(self, player_id, ...)
	end

	local get_friend_user = NA.get_friend_user
	function NA:get_friend_user(player_id, ...)
		if not MMF.FRIENDS_CACHE then
			return get_friend_user(self, player_id, ...)
		end
		local by_id = friends_by_id()
		return by_id and player_id ~= nil and by_id[player_id] or nil
	end
end
