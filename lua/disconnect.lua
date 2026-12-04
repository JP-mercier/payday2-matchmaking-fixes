-- Quick rejoins (CLEAN_DISCONNECT). Local only: nothing extra is sent to anyone.
--
-- When the host leaves, vanilla ClientNetworkSession:_soft_remove_peer calls
-- Network:set_disconnected() at once, and when you leave a lobby BaseNetworkSession:prepare_to_close
-- does the same. That engine call closes the Epic P2P connections right away, while the engine still
-- has a packet queued for that player; it goes out a few ms later. Epic's P2P layer treats a send on
-- a closed connection as a new connection request: a one-sided connection opens that the other game
-- never uses, and Epic keeps it until its 45 s timeout. A join to the same player in that window
-- (the host recreated the lobby, or you rejoin someone right after leaving) sends its packets into
-- it and fails after 20 s with "Failed joining game".
--
-- Traced 2026-12-04 10:43:32 with marker lines in the EOS log: set_peer_left -> remove_peer ->
-- _soft_remove_peer -> Network:set_disconnected (Epic connection closed) -> peer destroy ->
-- leftover packet 3 ms after the close.
--
-- Here both functions run as usual, except that their Network:set_disconnected() call is held for
-- DISCONNECT_DELAY seconds, so the queued packet goes out on the still-open connection first. If
-- the network stops in the meantime (stop_network calls set_disconnected itself), the held call is
-- dropped.

dofile(ModPath .. "lua/settings.lua")
local LJF = LobbyJoinFixes
if LJF.STEP_ASIDE then
	return -- the old Matchmaking Fixes copy is running this session (see settings.lua)
end

local DISCONNECT_DELAY = 0.5
local STALE = 10 -- a held call this far off (clock jump) runs at once

local function held()
	-- A level load rebuilds the Lua state; Global keeps the held call.
	return Global.lobby_join_fixes_disconnect
end

local function set_held(entry)
	Global.lobby_join_fixes_disconnect = entry
end

local function network_running()
	return managers.network and managers.network._started and true or false
end

-- Runs fn(...) with the Network global swapped for a stand-in that passes every call through
-- except set_disconnected, which is only recorded. Returns whether it was called, then fn's results.
local function without_disconnect(fn, ...)
	local real = Network
	local called = false
	Network = setmetatable({}, {
		__index = function(_, key)
			if key == "set_disconnected" then
				return function()
					called = true
				end
			end
			local v = real[key]
			if type(v) == "function" then
				return function(_, ...)
					return v(real, ...)
				end
			end
			return v
		end,
	})
	local r = { pcall(fn, ...) }
	Network = real
	if not r[1] then
		error(r[2], 0)
	end
	return called, unpack(r, 2, table.maxn(r))
end

local function hold(why)
	set_held({ due = Application:time() + DISCONNECT_DELAY, why = why })
	LJF.log(string.format("%s: closing the connections in %.1f s instead of at once, so the last packets go out first", why, DISCONNECT_DELAY))
end

local function update()
	local entry = held()
	if not entry then
		return
	end
	if not network_running() then
		set_held(nil) -- stop_network already disconnected everything
		return
	end
	local now = Application:time()
	if now >= entry.due or entry.due - now > STALE then
		set_held(nil)
		local ok, err = pcall(function()
			Network:set_disconnected()
		end)
		LJF.log(string.format("closed the connections (%s, %.1f s later)%s", tostring(entry.why), DISCONNECT_DELAY,
			ok and "" or (": " .. tostring(err))))
	end
end

-- The host left (or was lost): vanilla disconnects at once in the client's soft removal.
if RequiredScript == "lib/network/base/clientnetworksession" and ClientNetworkSession
	and not rawget(ClientNetworkSession, "_lobby_join_fixes_disconnect_client") then
	-- rawget: the class inherits BaseNetworkSession's fields, flags included
	rawset(ClientNetworkSession, "_lobby_join_fixes_disconnect_client", true)

	local soft_remove_original = ClientNetworkSession._soft_remove_peer

	function ClientNetworkSession:_soft_remove_peer(peer, ...)
		if not LJF.CLEAN_DISCONNECT or not network_running() then
			return soft_remove_original(self, peer, ...)
		end
		if without_disconnect(soft_remove_original, self, peer, ...) then
			hold("the host left")
		end
	end
end

if RequiredScript == "lib/network/base/basenetworksession" and BaseNetworkSession
	and not rawget(BaseNetworkSession, "_lobby_join_fixes_disconnect_base") then
	rawset(BaseNetworkSession, "_lobby_join_fixes_disconnect_base", true)

	-- You leave: prepare_to_close disconnects at once; stop_network follows a frame or more later.
	local prepare_original = BaseNetworkSession.prepare_to_close

	function BaseNetworkSession:prepare_to_close(...)
		if not LJF.CLEAN_DISCONNECT or not network_running() then
			return prepare_original(self, ...)
		end
		local r = { without_disconnect(prepare_original, self, ...) }
		if r[1] then
			hold("leaving the lobby")
		end
		return unpack(r, 2, table.maxn(r))
	end

	Hooks:Add("MenuUpdate", "LobbyJoinFixes_disconnect_MenuUpdate", update)
	Hooks:Add("GameSetupUpdate", "LobbyJoinFixes_disconnect_GameSetupUpdate", update)
end

if RequiredScript == "lib/network/base/networkmanager" and NetworkManager
	and not rawget(NetworkManager, "_lobby_join_fixes_disconnect") then
	rawset(NetworkManager, "_lobby_join_fixes_disconnect", true)

	-- stop_network calls set_disconnected itself, after closing each connection the vanilla way.
	Hooks:PreHook(NetworkManager, "stop_network", "LobbyJoinFixes_disconnect_stop_network", function(self)
		if held() then
			set_held(nil)
			LJF.log("network stopping: it closes the connections itself, the held close was dropped")
		end
	end)
end
