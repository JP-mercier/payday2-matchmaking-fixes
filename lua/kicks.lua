-- Hosts that kicked or banned us, so quickplay doesn't send us straight back (vanilla
-- quickplay happily picks the same lobby again). Kicks last until the game closes; bans are
-- saved (LJF:avoid with banned = true). Two ways it shows up:
--   * in a session: the host sends kick_peer for our own peer id,
--   * when joining: the host answers BANNED, and vanilla shows the banned message.

dofile(ModPath .. "lua/settings.lua")
local LJF = LobbyJoinFixes
if LJF.STEP_ASIDE then
	return -- the old Matchmaking Fixes copy is running this session (see settings.lua)
end

local function current_lobby()
	local mm = managers.network and managers.network.matchmake
	local handler = mm and mm.lobby_handler
	if not handler then
		return nil, nil
	end
	local ok_id, room_id = pcall(handler.id, handler)
	local ok_data, data = pcall(handler.get_lobby_data, handler)
	return ok_id and room_id or nil, ok_data and type(data) == "table" and data.owner_id or nil
end

if RequiredScript == "lib/network/base/handlers/connectionnetworkhandler" and ConnectionNetworkHandler
	and ConnectionNetworkHandler.kick_peer and not ConnectionNetworkHandler._lobby_join_fixes then
	ConnectionNetworkHandler._lobby_join_fixes = true
	local kick_peer = ConnectionNetworkHandler.kick_peer

	function ConnectionNetworkHandler:kick_peer(peer_id, message_id, sender, ...)
		local session = managers.network and managers.network:session()
		local local_peer = session and session:local_peer()
		-- 0 = kicked, 6 = banned. Others are not the host's choice: 1 = connection lost,
		-- 2/3 = authentication failed (BaseNetworkSession:on_peer_kicked).
		local by_host = message_id == 0 or message_id == 6
		if by_host and local_peer and local_peer:id() == peer_id and self._verify_sender then
			local from = self._verify_sender(sender)
			if from and from:id() == 1 then
				local room_id, owner_id = current_lobby()
				LJF:avoid(room_id, owner_id, message_id == 6 and "banned us" or "kicked us", message_id == 6)
			end
		end
		return kick_peer(self, peer_id, message_id, sender, ...)
	end
end

if RequiredScript == "lib/managers/menumanagerdialogs" and MenuManager
	and MenuManager.show_peer_banned_dialog and not MenuManager._lobby_join_fixes then
	MenuManager._lobby_join_fixes = true
	local show_peer_banned_dialog = MenuManager.show_peer_banned_dialog

	function MenuManager:show_peer_banned_dialog(...)
		local room_id = LJF.state().last_join_room
		if room_id then
			LJF:avoid(room_id, nil, "banned us, refused our join", true)
		end
		return show_peer_banned_dialog(self, ...)
	end
end
