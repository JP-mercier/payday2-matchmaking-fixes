-- Join failures that vanilla handles badly. Local only: nothing extra is sent to anyone.
--
-- Refusals (JOIN_REFUSALS): hosts refuse a join (game started, lobby full, banned, level too
-- low...) with join_request_reply. ClientNetworkSession:on_join_request_reply only handles OK,
-- FAILED_CONNECT, AUTH_FAILED and ALREADY_JOINED. For any other code it still takes the join
-- callback and stops the 20 s join timeout, but never calls the callback or drops the host: no
-- dialog, Cancel does nothing (it needs the callback), and we stay in the host's lobby until the
-- link times out (17-33 s), so every other join fails with EOS_Lobby_PresenceLobbyExists. Here
-- the host is dropped and the reason goes to the join callback, as on_auth_request_received
-- already does: the matching vanilla dialog shows (for BANNED, kicks.lua then remembers the host)
-- and the lobby is left.
--
-- Reasons (JOIN_REASONS): NetworkMatchMakingSTEAM:join_server shows "Failed joining game" for
-- every result of Steam:join_lobby but "success". Here the vanilla "lobby is full" / "lobby no
-- longer exists" dialogs are used where they fit, with our own text for "not allowed in" and
-- "still in your previous lobby", and the error code added to the generic one otherwise.
-- "Still in your previous lobby" (Epic keeps the last lobby for 10-90 s) also leaves that lobby
-- once more. A lobby that lists our own Epic account as its host (an Epic glitch; the game
-- would handshake with itself and always time out after 20 s) is left at once.

dofile(ModPath .. "lua/settings.lua")
local LJF = LobbyJoinFixes
if LJF.STEP_ASIDE then
	return -- the old Matchmaking Fixes copy is running this session (see settings.lua)
end

-- Network Crash Guards up to 1.10 had both fixes. If such a copy is loaded, it does them
-- (refusals only while its handle_join_denials switch is on; the reasons had no switch).
local function old_crash_guards(refusals)
	local ncg = rawget(_G, "NetworkCrashGuards")
	if ncg == nil or ncg.handle_join_denials == nil then
		return false
	end
	return not refusals or ncg.handle_join_denials == true
end

---------------------------------------------------------------------------------------------
-- Refusals

if RequiredScript == "lib/network/base/clientnetworksession" and ClientNetworkSession
	and not ClientNetworkSession._lobby_join_fixes_joins then
	ClientNetworkSession._lobby_join_fixes_joins = true

	local VANILLA_HANDLED = { OK = true, FAILED_CONNECT = true, AUTH_FAILED = true, ALREADY_JOINED = true }

	local function reply_name(reply)
		local codes = HostNetworkSession and HostNetworkSession.JOIN_REPLY or {}
		for name, code in pairs(codes) do
			if code == reply then
				return name
			end
		end
	end

	local function finish_refused_join(session, reply, cb, server_peer)
		local name = reply_name(reply)
		if VANILLA_HANDLED[name] then
			return
		end
		LJF.log(string.format("join refused by host %s (%s): %s (reply %s); left the lobby instead of waiting for the link to time out",
			tostring(server_peer:name()), tostring(server_peer:account_id()), tostring(name or "unknown code"), tostring(reply)))
		session:remove_peer(server_peer, 1)
		cb(name or "FAILED_CONNECT")
	end

	local on_join_request_reply = ClientNetworkSession.on_join_request_reply
	function ClientNetworkSession:on_join_request_reply(reply, ...)
		local cb = self._cb_find_game
		local server_peer = self._server_peer
		local results = { on_join_request_reply(self, reply, ...) }

		-- Vanilla took the callback (it does for every reply) but kept the host peer.
		if LJF.JOIN_REFUSALS and cb and server_peer and self._cb_find_game == nil and self._server_peer == server_peer
			and not old_crash_guards(true) then
			local ok, err = pcall(finish_refused_join, self, reply, cb, server_peer)
			if not ok then
				LJF.log("join refusal handling failed: " .. tostring(err))
			end
		end

		return unpack(results)
	end
end

---------------------------------------------------------------------------------------------
-- Reasons

if RequiredScript == "lib/network/matchmaking/networkmatchmakingsteam" and NetworkMatchMakingSTEAM
	and not NetworkMatchMakingSTEAM._lobby_join_fixes_joins then
	NetworkMatchMakingSTEAM._lobby_join_fixes_joins = true

	-- Runs fn with tbl[key] = value, then restores the field (nil if it came from the class).
	-- Not wrapped in pcall: a Lua error crashes the game anyway, and this keeps the original stack
	-- in crash.txt (the game's Lua has no xpcall).
	local function with_field(tbl, key, value, fn, ...)
		local own = rawget(tbl, key)
		tbl[key] = value
		local results = { fn(...) }
		tbl[key] = own
		return unpack(results)
	end

	local function show_dialog(text)
		managers.system_menu:show({
			title = managers.localization:text("dialog_error_title"),
			text = text,
			button_list = { { text = managers.localization:text("dialog_ok"), cancel_button = true } },
		})
	end

	-- The engine's leave_lobby does nothing on a lobby whose callbacks were never set up (seen in
	-- the EOS SDK log: no "LeavingLobby" after such a leave, and PresenceLobbyExists until the game
	-- restarted). Vanilla always calls setup_callbacks right after a successful join, before any
	-- leave, so do the same first, with callbacks that do nothing.
	local function noop() end
	local function really_leave(handler)
		pcall(handler.setup_callbacks, handler, noop, noop, noop)
		local ok, err = pcall(handler.leave_lobby, handler)
		return ok, err
	end

	-- Last lobby joined through join_server. Global survives the Lua reload between menu and heist.
	local function last_lobby()
		local s = LJF.state()
		return s.last_joined_lobby
	end

	local function leave_previous_lobby()
		local last = last_lobby()
		if not last or not last.handler then
			return "no previous lobby known"
		end
		local ok, err = really_leave(last.handler)
		return ok and ("left lobby " .. tostring(last.room_id) .. " again") or ("leaving lobby " .. tostring(last.room_id) .. " failed: " .. tostring(err))
	end

	local function dialog_for(result)
		result = tostring(result)
		if result:find("TooManyPlayers", 1, true) then
			return "lobby is full", function(menu)
				menu:show_game_is_full()
			end
		elseif result:find("NotFound", 1, true) then
			return "lobby no longer exists", function(menu)
				menu:show_game_no_longer_exists()
			end
		elseif result:find("NoPermission", 1, true) then
			-- Seen when rejoining a lobby whose host had just kicked us.
			return "not allowed in", function()
				show_dialog("This lobby won't let you in. Usually the host kicked you from it, or it's private or invite-only. Other lobbies are fine.")
			end
		elseif result:find("PresenceLobbyExists", 1, true) then
			return "still in previous lobby", function()
				LJF.log("still in previous lobby: " .. leave_previous_lobby())
				show_dialog("You're still in your previous lobby: Epic hasn't released it yet (usually 10-90 s). Try again in a moment.")
			end
		end
		return "error code added", function()
			show_dialog(managers.localization:text("dialog_err_failed_joining_lobby") .. "\n\n(" .. result .. ")")
		end
	end

	-- A lobby whose host id is our own Epic id: the handshake would go to ourselves.
	local function self_host_id(handler)
		local dm = rawget(_G, "DistributionMatchmaking")
		if not dm then
			return nil
		end
		local ok, _, host_id = pcall(handler.get_server_details, handler)
		local own_ok, own_id = pcall(dm.user_id, dm)
		if ok and own_ok and host_id ~= nil and own_id ~= nil and tostring(own_id) ~= "" and tostring(host_id) == tostring(own_id) then
			return host_id
		end
	end

	local function abort_self_hosted(room_id, handler, host_id)
		local data_ok, data = pcall(handler.get_lobby_data, handler)
		data = data_ok and type(data) == "table" and data or {}
		local ok, err = really_leave(handler)
		LJF.log(string.format("lobby %s lists our own id %s as host (owner %s / %s, owner_matchmaking_userid %s): %s",
			tostring(room_id), tostring(host_id), tostring(data.owner_name), tostring(data.owner_id),
			tostring(data.owner_matchmaking_userid), ok and "left it at once" or ("leave failed: " .. tostring(err))))
		managers.system_menu:close("join_server")
		show_dialog("This lobby lists your own account as its host (an Epic lobby glitch), so joining it can't work. Left it right away; pick another lobby.")
	end

	local function handle_result(inner, room_id, result, ...)
		local handler = (...)
		if result == "success" then
			LJF.state().last_joined_lobby = { room_id = room_id, handler = handler }
			local host_id = handler and self_host_id(handler)
			if host_id then
				return abort_self_hosted(room_id, handler, host_id)
			end
			return inner(result, ...)
		end

		local menu = managers.menu
		if not menu then
			return inner(result, ...)
		end

		local label, show = dialog_for(result)
		local vanilla_show = menu.show_failed_joining_dialog
		local function show_reason()
			LJF.log(string.format("lobby join failed (%s): showed \"%s\" instead of \"Failed joining game\"", tostring(result), label))
			local ok, err = pcall(show, menu)
			if not ok then
				LJF.log("join failure dialog failed: " .. tostring(err))
				vanilla_show(menu)
			end
		end
		return with_field(menu, "show_failed_joining_dialog", show_reason, inner, result, ...)
	end

	local join_server = NetworkMatchMakingSTEAM.join_server
	function NetworkMatchMakingSTEAM:join_server(room_id, ...)
		local steam = rawget(_G, "Steam")
		if not LJF.JOIN_REASONS or old_crash_guards() or type(steam) ~= "table" or type(steam.join_lobby) ~= "function" then
			return join_server(self, room_id, ...)
		end

		-- Wrap the lobby callback of this join only.
		local join_lobby = steam.join_lobby
		local function wrapped(st, lobby_room_id, cb, ...)
			if type(cb) == "function" then
				local inner = cb
				cb = function(...)
					return handle_result(inner, room_id, ...)
				end
			end
			return join_lobby(st, lobby_room_id, cb, ...)
		end
		return with_field(steam, "join_lobby", wrapped, join_server, self, room_id, ...)
	end
end
