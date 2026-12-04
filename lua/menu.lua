-- Options > Mod Options > Lobby & Join Fixes.

dofile(ModPath .. "lua/settings.lua")
local LJF = LobbyJoinFixes

-- The old Matchmaking Fixes copy is running this session (settings.lua): turn it off in BLT's mod
-- list (saved like a click in the BLT mods menu) and tell the player once to restart.
if LJF.STEP_ASIDE then
	Hooks:Add("MenuManagerInitialize", "LobbyJoinFixes_old_copy", function(menu_manager)
		local old = LJF.OLD_COPY
		local ok, err = pcall(function()
			old:SetEnabled(false)
			MenuCallbackHandler:perform_blt_save()
		end)
		LJF.log("the old Matchmaking Fixes copy (" .. tostring(old:GetPath()) .. ") ran this session, so this one stayed off; "
			.. (ok and "turned it off in the BLT mod list, takes effect after a restart" or ("couldn't turn it off: " .. tostring(err))))
		LJF._old_copy_disabled = ok
	end)

	Hooks:Add("MenuManagerOnOpenMenu", "LobbyJoinFixes_old_copy_notice", function(menu_manager, menu, position)
		if Global.lobby_join_fixes_notice_shown or (menu ~= "menu_main" and menu ~= "lobby") or not managers.system_menu then
			return
		end
		Global.lobby_join_fixes_notice_shown = true
		local text = "Lobby & Join Fixes replaces Matchmaking Fixes, and the old copy is still installed, so it ran this time instead.\n\n"
		if LJF._old_copy_disabled then
			text = text .. "It is now turned off in the BLT mod list. Restart the game to switch over. You can also delete the mods/Matchmaking Fixes folder."
		else
			text = text .. "Turn off or delete Matchmaking Fixes (mods/Matchmaking Fixes) and restart the game."
		end
		managers.system_menu:show({
			title = "Lobby & Join Fixes",
			text = text,
			button_list = { { text = managers.localization:text("dialog_ok") } },
		})
	end)

	return
end

local TOGGLES = {
	ljf_hide_full = "HIDE_FULL_LOBBIES",
	ljf_better_quickplay = "BETTER_QUICKPLAY",
	ljf_avoid_kicked = "AVOID_KICKED_HOSTS",
	ljf_friends_cache = "FRIENDS_CACHE",
	ljf_join_refusals = "JOIN_REFUSALS",
	ljf_join_reasons = "JOIN_REASONS",
	ljf_clean_disconnect = "CLEAN_DISCONNECT",
}

local function prefer_index()
	for i, choice in ipairs(LJF.PREFER_CHOICES) do
		if choice == LJF.QUICKPLAY_PREFER then
			return i
		end
	end
	return 1
end

Hooks:Add("LocalizationManagerPostInit", "LobbyJoinFixesLocalization", function(loc)
	local fmt = string.format
	loc:add_localized_strings({
		ljf_menu_title = "Lobby & Join Fixes",
		ljf_menu_desc = "Lobby search, quickplay, join and friend list fixes.",
		ljf_hide_full_title = "Hide full lobbies",
		ljf_hide_full_desc = "Full lobbies are left out of CrimeNet and the server list. Joining one from an invite or the Social Hub shows \"lobby is full\" instead of trying. Steps aside with BigLobby, where lobby sizes differ.",
		ljf_better_quickplay_title = "Better quickplay",
		ljf_better_quickplay_desc = fmt("Quickplay searches up to %d lobbies that match your quickplay settings (vanilla: your Maximum servers count, of any kind), skips full ones and ranks the rest. Off = vanilla quickplay.", LJF.QUICKPLAY_FETCH),
		ljf_quickplay_prefer_title = "Quickplay prefers",
		ljf_quickplay_prefer_desc = "Which lobbies quickplay tries first, after the ones you haven't tried yet: heists already running (lobbies waiting in the briefing are often idle), lobbies still in the briefing, or no preference. Then more players first.",
		ljf_prefer_heist = "In heist",
		ljf_prefer_briefing = "Briefing",
		ljf_prefer_any = "Any",
		ljf_avoid_kicked_title = "Skip hosts who kicked or banned you",
		ljf_avoid_kicked_desc = fmt("Quickplay won't pick them again (needs Better quickplay on). Kicks are remembered until you close the game, bans for %d days (the host's ban list keeps you out anyway).", LJF.BAN_MEMORY_DAYS),
		ljf_forget_bans_title = "Forget kicks and bans",
		ljf_forget_bans_desc = "Clears the hosts quickplay skips.",
		ljf_friends_cache_title = "Keep the friends list",
		ljf_friends_cache_desc = fmt("CrimeNet checks every lobby's host against your friends list. Vanilla fetches the whole list for each check; this keeps it for %d seconds instead.", LJF.FRIENDS_CACHE_SECONDS),
		ljf_join_refusals_title = "Leave when the host refuses",
		ljf_join_refusals_desc = "When a host refuses your join (game started, lobby full, banned...), vanilla shows nothing and stays stuck in that lobby until the connection times out (17-33 s), and every other join fails meanwhile. This leaves right away and shows why.",
		ljf_join_reasons_title = "Say why a join failed",
		ljf_join_reasons_desc = "Shows the real reason (lobby full, lobby gone, not allowed in, still in your previous lobby, or the error code) instead of only \"Failed joining game\". Lobbies that list your own account as host (an Epic glitch) are left at once.",
		ljf_clean_disconnect_title = "Fix quick rejoins",
		ljf_clean_disconnect_desc = "Rejoining someone right after they left (host left, Recreate Lobby) often fails with \"Failed joining game\": the game cuts the connection while it still has a packet queued for them, and that packet leaves a dead connection that Epic keeps for 45 s. This cuts it half a second later instead.",
		ljf_forgot_title = "Lobby & Join Fixes",
		ljf_forgot_text = "Kicks and bans forgotten.",
	})
end)

Hooks:Add("MenuManagerInitialize", "LobbyJoinFixesMenu", function(menu_manager)
	MenuCallbackHandler.ljf_callback_toggle = function(self, item)
		local key = TOGGLES[item:name()]
		if key then
			LJF[key] = item:value() == "on"
			LJF:save_settings()
		end
	end

	MenuCallbackHandler.ljf_callback_prefer = function(self, item)
		local choice = LJF.PREFER_CHOICES[tonumber(item:value()) or 1]
		if choice then
			LJF.QUICKPLAY_PREFER = choice
			LJF:save_settings()
		end
	end

	MenuCallbackHandler.ljf_callback_forget_bans = function(self, item)
		LJF:forget_bans()
		if managers.system_menu then
			managers.system_menu:show({
				title = managers.localization:text("ljf_forgot_title"),
				text = managers.localization:text("ljf_forgot_text"),
				button_list = { { text = managers.localization:text("dialog_ok") } },
			})
		end
	end

	local values = {
		HIDE_FULL_LOBBIES = LJF.HIDE_FULL_LOBBIES,
		BETTER_QUICKPLAY = LJF.BETTER_QUICKPLAY,
		QUICKPLAY_PREFER_INDEX = prefer_index(),
		AVOID_KICKED_HOSTS = LJF.AVOID_KICKED_HOSTS,
		FRIENDS_CACHE = LJF.FRIENDS_CACHE,
		JOIN_REFUSALS = LJF.JOIN_REFUSALS,
		JOIN_REASONS = LJF.JOIN_REASONS,
		CLEAN_DISCONNECT = LJF.CLEAN_DISCONNECT,
	}
	MenuHelper:LoadFromJsonFile(LJF._mod_path .. "menu.json", LJF, values)
end)
