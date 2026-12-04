-- Lobby search and join checks (NetworkMatchMakingSTEAM, which also runs the Epic lobby
-- backend in the current game).
--
-- Full lobbies: apart from the "New servers only" filter, vanilla never looks at the player
-- count. The search returns full lobbies (they take Maximum servers slots), is_server_ok lets
-- them through, and joining one fails (Epic or the host refuses it). Here:
--   * the search asks the backend for lobbies with num_players <= OPEN_SLOTS - 1 (the same
--     key the "New servers only" filter uses; left alone when that filter is on),
--   * is_server_ok also rejects lobbies whose member count is already OPEN_SLOTS, in case a
--     host's num_players is out of date,
--   * a join check on a full lobby (invite, Social Hub, server list) shows vanilla's
--     "lobby is full" message instead of trying.
-- All of it steps aside with BigLobby, where lobby sizes differ (LJF.full_checks).

dofile(ModPath .. "lua/settings.lua")
local LJF = LobbyJoinFixes
if LJF.STEP_ASIDE then
	return -- the old Matchmaking Fixes copy is running this session (see settings.lua)
end
local MM = NetworkMatchMakingSTEAM

local FULL = 7 -- our own is_server_ok error code; vanilla uses 1-6
local JOIN_CHECK_WINDOW = 15

local function now()
	return TimerManager and TimerManager.wall and TimerManager:wall():time() or 0
end

-- Is this is_server_ok call (very likely) the pending join check for this lobby? The check
-- runs after an async lobby lookup, so it is matched by lobby id within a short window.
local function take_join_check(self, room_id)
	local pending = self._lobby_join_fixes_join_check
	if not pending or not room_id then
		return false
	end
	if now() - pending.t > JOIN_CHECK_WINDOW then
		self._lobby_join_fixes_join_check = nil
		return false
	end
	if pending.room ~= tostring(room_id) then
		return false
	end
	self._lobby_join_fixes_join_check = nil
	return true
end

if MM and not MM._lobby_join_fixes then
	MM._lobby_join_fixes = true

	local is_server_ok = MM.is_server_ok
	function MM:is_server_ok(friends_only, room, attributes_list, is_invite, ...)
		local ok, code = is_server_ok(self, friends_only, room, attributes_list, is_invite, ...)

		local room_id = room and room.room_id
		if room_id and room.owner_id then
			local state = LJF.state()
			-- Only needed to tie a kick to its host; start over now and then so it can't grow
			-- all session.
			state.room_owners_n = (state.room_owners_n or 0) + 1
			if state.room_owners_n > 5000 then
				state.room_owners = {}
				state.room_owners_n = 1
			end
			state.room_owners[tostring(room_id)] = room.owner_id
		end

		if ok and LJF.full_checks() then
			local numbers = attributes_list and attributes_list.numbers
			local players = numbers and tonumber(numbers[5])
			-- The member count of the lobby we just left can still include us for a while
			-- (Epic keeps us in it for 10-90 s), so it isn't trusted for a rejoin.
			local rejoin = room_id ~= nil and tostring(room_id) == tostring(LJF.state().last_join_room)
			if players and players >= LJF.open_slots() and not rejoin then
				if take_join_check(self, room_id) then
					LJF.log("lobby " .. tostring(room_id) .. " is full (" .. players .. " players), not joining")
					if managers.menu and managers.menu.show_game_is_full then
						managers.menu:show_game_is_full()
					end
				end
				return false, FULL
			end
		end

		return ok, code
	end

	local join_server_with_check = MM.join_server_with_check
	function MM:join_server_with_check(room_id, ...)
		self._lobby_join_fixes_join_check = room_id and { room = tostring(room_id), t = now() } or nil
		return join_server_with_check(self, room_id, ...)
	end

	-- Remembered so a "you are banned" answer to the join can be tied to this lobby.
	local join_server = MM.join_server
	function MM:join_server(room_id, ...)
		local pending = self._lobby_join_fixes_join_check
		if pending and room_id and pending.room == tostring(room_id) then
			self._lobby_join_fixes_join_check = nil -- the check passed, vanilla is joining
		end
		LJF.state().last_join_room = room_id
		return join_server(self, room_id, ...)
	end

	local search_lobby = MM.search_lobby
	function MM:search_lobby(friends_only, no_filters, ...)
		local filters = self._lobby_filters
		local own = filters and filters.num_players
		local add = LJF.full_checks() and not no_filters and filters
			and (not own or not own.value or own.value == -1)

		if not add then
			return search_lobby(self, friends_only, no_filters, ...)
		end

		filters.num_players = {
			key = "num_players",
			value = LJF.open_slots() - 1,
			comparision_type = "equalto_less_than",
		}
		-- Read only during this call (vanilla copies _lobby_filters into the browser), so the
		-- menu's own "New servers only" value is never changed.
		search_lobby(self, friends_only, no_filters, ...)
		filters.num_players = own
	end

	-- One line whenever the result changes: how many full lobbies still came back.
	local last_logged
	local call_callback = MM._call_callback
	function MM:_call_callback(name, info, ...)
		if name == "search_lobby" and type(info) == "table" and type(info.attribute_list) == "table" then
			local full, slots = 0, LJF.open_slots()
			for _, attributes in ipairs(info.attribute_list) do
				local players = attributes.numbers and tonumber(attributes.numbers[5])
				if players and players >= slots then
					full = full + 1
				end
			end
			local summary = #info.attribute_list .. " lobbies returned, " .. full .. " full"
			if summary ~= last_logged then
				last_logged = summary
				LJF.log("lobby search: " .. summary .. (LJF.full_checks() and " (left out of the list)" or ""))
			end
		end
		return call_callback(self, name, info, ...)
	end
end
