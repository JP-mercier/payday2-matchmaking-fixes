-- Options > Mod Options > Matchmaking Fixes.

dofile(ModPath .. "lua/settings.lua")
local MMF = MatchmakingFixes

local TOGGLES = {
	mmf_hide_full = "HIDE_FULL_LOBBIES",
	mmf_better_quickplay = "BETTER_QUICKPLAY",
	mmf_avoid_kicked = "AVOID_KICKED_HOSTS",
	mmf_friends_cache = "FRIENDS_CACHE",
	mmf_join_refusals = "JOIN_REFUSALS",
	mmf_join_reasons = "JOIN_REASONS",
}

local function prefer_index()
	for i, choice in ipairs(MMF.PREFER_CHOICES) do
		if choice == MMF.QUICKPLAY_PREFER then
			return i
		end
	end
	return 1
end

Hooks:Add("LocalizationManagerPostInit", "MatchmakingFixesLocalization", function(loc)
	local fmt = string.format
	loc:add_localized_strings({
		mmf_menu_title = "Matchmaking Fixes",
		mmf_menu_desc = "Lobby search, quickplay, join and friend list fixes.",
		mmf_hide_full_title = "Hide full lobbies",
		mmf_hide_full_desc = "Full lobbies are left out of CrimeNet and the server list. Joining one from an invite or the Social Hub shows \"lobby is full\" instead of trying. Steps aside with BigLobby, where lobby sizes differ.",
		mmf_better_quickplay_title = "Better quickplay",
		mmf_better_quickplay_desc = fmt("Quickplay searches up to %d lobbies that match your quickplay settings (vanilla: your Maximum servers count, of any kind), skips full ones and ranks the rest. Off = vanilla quickplay.", MMF.QUICKPLAY_FETCH),
		mmf_quickplay_prefer_title = "Quickplay prefers",
		mmf_quickplay_prefer_desc = "Which lobbies quickplay tries first, after the ones you haven't tried yet: heists already running (lobbies waiting in the briefing are often idle), lobbies still in the briefing, or no preference. Then more players first.",
		mmf_prefer_heist = "In heist",
		mmf_prefer_briefing = "Briefing",
		mmf_prefer_any = "Any",
		mmf_avoid_kicked_title = "Skip hosts who kicked or banned you",
		mmf_avoid_kicked_desc = fmt("Quickplay won't pick them again (needs Better quickplay on). Kicks are remembered until you close the game, bans for %d days (the host's ban list keeps you out anyway).", MMF.BAN_MEMORY_DAYS),
		mmf_forget_bans_title = "Forget kicks and bans",
		mmf_forget_bans_desc = "Clears the hosts quickplay skips.",
		mmf_friends_cache_title = "Keep the friends list",
		mmf_friends_cache_desc = fmt("CrimeNet checks every lobby's host against your friends list. Vanilla fetches the whole list for each check; this keeps it for %d seconds instead.", MMF.FRIENDS_CACHE_SECONDS),
		mmf_join_refusals_title = "Leave when the host refuses",
		mmf_join_refusals_desc = "When a host refuses your join (game started, lobby full, banned...), vanilla shows nothing and stays stuck in that lobby until the connection times out (17-33 s), and every other join fails meanwhile. This leaves right away and shows why.",
		mmf_join_reasons_title = "Say why a join failed",
		mmf_join_reasons_desc = "Shows the real reason (lobby full, lobby gone, not allowed in, still in your previous lobby, or the error code) instead of only \"Failed joining game\". Lobbies that list your own account as host (an Epic glitch) are left at once.",
		mmf_forgot_title = "Matchmaking Fixes",
		mmf_forgot_text = "Kicks and bans forgotten.",
	})
end)

Hooks:Add("MenuManagerInitialize", "MatchmakingFixesMenu", function(menu_manager)
	MenuCallbackHandler.mmf_callback_toggle = function(self, item)
		local key = TOGGLES[item:name()]
		if key then
			MMF[key] = item:value() == "on"
			MMF:save_settings()
		end
	end

	MenuCallbackHandler.mmf_callback_prefer = function(self, item)
		local choice = MMF.PREFER_CHOICES[tonumber(item:value()) or 1]
		if choice then
			MMF.QUICKPLAY_PREFER = choice
			MMF:save_settings()
		end
	end

	MenuCallbackHandler.mmf_callback_forget_bans = function(self, item)
		MMF:forget_bans()
		if managers.system_menu then
			managers.system_menu:show({
				title = managers.localization:text("mmf_forgot_title"),
				text = managers.localization:text("mmf_forgot_text"),
				button_list = { { text = managers.localization:text("dialog_ok") } },
			})
		end
	end

	local values = {
		HIDE_FULL_LOBBIES = MMF.HIDE_FULL_LOBBIES,
		BETTER_QUICKPLAY = MMF.BETTER_QUICKPLAY,
		QUICKPLAY_PREFER_INDEX = prefer_index(),
		AVOID_KICKED_HOSTS = MMF.AVOID_KICKED_HOSTS,
		FRIENDS_CACHE = MMF.FRIENDS_CACHE,
		JOIN_REFUSALS = MMF.JOIN_REFUSALS,
		JOIN_REASONS = MMF.JOIN_REASONS,
	}
	MenuHelper:LoadFromJsonFile(MMF._mod_path .. "menu.json", MMF, values)
end)
