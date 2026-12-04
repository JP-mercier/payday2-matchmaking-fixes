-- Quickplay (CrimeNetManager:join_quick_play_game), rewritten.
--
-- Vanilla problems:
--   * it searches without your CrimeNet filters or its own settings (only the game version
--     and mod filters apply) but keeps the Maximum servers count (30 by default), so it gets
--     30 lobbies of any difficulty and state, then throws most away (wrong difficulty,
--     stealth/loud, mutators, host level...). It often finds nothing.
--   * CrimeNet's own refresh (every 5 s) can replace its search callback while it waits, and
--     the click then does nothing.
--   * it picks the first match in table order (no order at all), never looking at the lobby
--     state or player count, and can pick a full lobby.
--   * its "already tried" list is the saved quickplay settings table itself: every pick is
--     appended to it and saved with your profile, forever.
--   * it sends you straight back to a host who just kicked you.
-- Here: same filters as vanilla, QUICKPLAY_FETCH lobbies, full ones and hosts that kicked us
-- skipped, then ranked: not tried yet this session > heist already running (QUICKPLAY_PREFER;
-- lobbies sitting in the briefing are often idle) > more players > random. The old tried-list
-- entries are removed from the saved settings.

dofile(ModPath .. "lua/settings.lua")
local LJF = LobbyJoinFixes
if LJF.STEP_ASIDE then
	return -- the old Matchmaking Fixes copy is running this session (see settings.lua)
end
local CNM = CrimeNetManager

local function clean_saved_history(quickplay)
	-- The vanilla tried-list lives in the array part; the settings use named keys.
	local n = #quickplay
	if n > 0 then
		for i = n, 1, -1 do
			table.remove(quickplay, i)
		end
		LJF.log("removed " .. n .. " old quickplay entries from the saved settings")
	end
end

local function show_not_found(stealth_hint)
	local prefix = stealth_hint and "menu_cn_quickplay_not_found_stealth" or "menu_cn_quickplay_not_found"
	managers.system_menu:show({
		title = managers.localization:text(prefix .. "_title"),
		text = managers.localization:text(prefix .. "_body"),
		button_list = {
			{ text = managers.localization:text("dialog_ok") },
		},
	})
end

if CNM and CNM.join_quick_play_game and not CNM._lobby_join_fixes then
	CNM._lobby_join_fixes = true
	local join_quick_play_game = CNM.join_quick_play_game

	function CNM:join_quick_play_game(...)
		if not LJF.BETTER_QUICKPLAY or IS_CONSOLE then
			return join_quick_play_game(self, ...)
		end

		local mm = managers.network.matchmake

		local function f(info)
			mm:search_lobby_done()
			self._refresh_server_t = Application:time() + (self._REFRESH_SERVERS_TIME or 5)

			self._global.quickplay = self._global.quickplay or {}
			clean_saved_history(self._global.quickplay)

			local room_list = info.room_list or {}
			local attribute_list = info.attribute_list or {}
			local state = LJF.state()
			local slots = LJF.open_slots()

			local player_level = managers.experience:current_level()
			local level_diff_min = self._global.quickplay.level_diff_min or tweak_data.quickplay.default_level_diff[1]
			local level_diff_max = self._global.quickplay.level_diff_max or tweak_data.quickplay.default_level_diff[2]
			local min_level = math.max(player_level - level_diff_min, 0)
			local max_level = math.min(player_level + level_diff_max, 100)
			local was_stealth_enabled = managers.user:get_setting("quickplay_stealth")
			local stealth_enabled = was_stealth_enabled
			local loud_enabled = managers.user:get_setting("quickplay_loud")
			local mutators_only_games = managers.user:get_setting("quickplay_mutators")

			if stealth_enabled and not managers.blackmarket:player_owns_silenced_weapon() then
				stealth_enabled = false
			end

			local difficulty = self._global.quickplay.difficulty
			local candidates = {}
			local skipped = {}
			local function skip_for(why)
				skipped[why] = (skipped[why] or 0) + 1
				return true
			end

			for i, room in ipairs(room_list) do
				local attributes = attribute_list[i]
				local numbers = attributes and attributes.numbers
				local skip = not numbers and skip_for("no data")

				if not skip then
					local level_id = tweak_data.levels:get_level_name_from_index(numbers[1] % 1000)

					-- Vanilla filters, unchanged (each skip is counted for the log).
					if not stealth_enabled and not loud_enabled then
						skip = skip_for("stealth/loud")
					elseif not stealth_enabled or not loud_enabled then
						local is_stealth = tweak_data.quickplay.stealth_levels[level_id] or numbers[10] == 2 or false
						if is_stealth ~= stealth_enabled then
							skip = skip_for(stealth_enabled and "not stealth" or "stealth")
						end
					end
					if not skip and difficulty then
						local server_difficulty = tweak_data:index_to_difficulty(numbers[2])
						if not server_difficulty or difficulty ~= server_difficulty then
							skip = skip_for("difficulty")
						end
					end
					if not skip and managers.ban_list:banned(room.owner_id) then
						skip = skip_for("banned by you")
					end
					if not skip then
						if mutators_only_games and not attributes.mutators then
							skip = skip_for("no mutators")
						elseif not mutators_only_games and attributes.mutators then
							skip = skip_for("mutators")
						end
					end
					if not skip and attributes.crime_spree and attributes.crime_spree >= 0 then
						skip = skip_for("crime spree")
					end
				end

				local players = numbers and tonumber(numbers[5]) or 0
				if not skip and LJF.fixed_slots() and players >= slots then
					skip = skip_for("full")
				end
				if not skip and LJF:is_avoided(room.room_id, room.owner_id) then
					skip = skip_for("host kicked you")
				end
				if not skip and not mm:is_server_ok(false, room, attributes) then
					-- Started without drop-in, private, min level, modded, locked heist...
					skip = skip_for("not joinable")
				end

				if not skip then
					local owner_level = room.owner_level and tonumber(room.owner_level)
					if not owner_level or owner_level < min_level or owner_level > max_level then
						skip_for("host level")
					else
						table.insert(candidates, {
							room_id = room.room_id,
							owner_id = room.owner_id,
							name = tostring(room.owner_name),
							in_lobby = numbers[4] == 1,
							players = players,
							tried = state.tried[tostring(room.room_id)] or 0,
							roll = math.random(),
						})
					end
				end
			end

			local prefer = LJF.QUICKPLAY_PREFER
			local function state_rank(c)
				if prefer == "heist" then
					return c.in_lobby and 1 or 0
				elseif prefer == "briefing" then
					return c.in_lobby and 0 or 1
				end
				return 0
			end

			table.sort(candidates, function(a, b)
				if a.tried ~= b.tried then
					return a.tried < b.tried -- 0 = never tried; otherwise oldest attempt first
				end
				local ra, rb = state_rank(a), state_rank(b)
				if ra ~= rb then
					return ra < rb
				end
				if a.players ~= b.players then
					return a.players > b.players
				end
				return a.roll < b.roll
			end)

			local pick = candidates[1]
			local reasons = {}
			for why, n in pairs(skipped) do
				table.insert(reasons, { why = why, n = n })
			end
			table.sort(reasons, function(a, b)
				return a.n > b.n
			end)
			for i, r in ipairs(reasons) do
				reasons[i] = r.n .. " " .. r.why
			end
			LJF.log(string.format("quickplay: %d lobbies returned, %d match (host level %d-%d%s); skipped: %s%s",
				#room_list, #candidates, min_level, max_level, difficulty and (", " .. tostring(difficulty)) or "",
				#reasons > 0 and table.concat(reasons, ", ") or "none",
				pick and string.format("; joining %s (%s, %d/%d players%s)", pick.name, pick.in_lobby and "briefing" or "in heist", pick.players, slots, pick.tried > 0 and ", tried before" or "") or ""))

			if pick then
				state.tried_seq = (state.tried_seq or 0) + 1
				state.tried[tostring(pick.room_id)] = state.tried_seq
				mm:join_server(pick.room_id, true, true)
			else
				show_not_found(was_stealth_enabled and not loud_enabled and not managers.blackmarket:player_owns_silenced_weapon())
			end
		end

		mm:register_callback("search_lobby", f)

		-- Vanilla searches with no filters (search_lobby(nil, true)). Instead, run a filtered
		-- search with only what quickplay itself requires, so the backend sends usable lobbies:
		-- standard game mode (no Crime Spree / Holdout), the quickplay difficulty, host level at
		-- least the quickplay minimum, and not full. Your CrimeNet filters (difficulty, state,
		-- contract, tactic, job level, game mode...) are swapped out for the duration of the
		-- call and put back right after; the filters vanilla always applies (game version,
		-- mods, One Down, distance) stay.
		local gs = Global.game_settings
		local quickplay = self._global.quickplay or {}
		local difficulty = quickplay.difficulty
		local diff_index = difficulty and tweak_data:difficulty_to_index(difficulty)
		local diff_min = quickplay.level_diff_min or tweak_data.quickplay.default_level_diff[1]
		local min_host_level = math.max(managers.experience:current_level() - diff_min, 0)

		local filters = {}
		if diff_index and diff_index > 0 then
			filters.difficulty = { key = "difficulty", value = diff_index, comparision_type = "equal" }
		end
		if min_host_level > 0 then
			filters.owner_level = { key = "owner_level", value = min_host_level, comparision_type = "equalto_or_greater_than" }
		end
		if LJF.fixed_slots() then
			filters.num_players = { key = "num_players", value = LJF.open_slots() - 1, comparision_type = "equalto_less_than" }
		end

		local saved = {
			count = mm._lobby_return_count,
			filters = mm._lobby_filters,
			mode = gs.gamemode_filter,
			appropriate = gs.search_appropriate_jobs,
		}
		mm._lobby_return_count = math.max(saved.count or 30, LJF.QUICKPLAY_FETCH)
		mm._lobby_filters = filters
		gs.gamemode_filter = GamemodeStandard and GamemodeStandard.id or gs.gamemode_filter
		gs.search_appropriate_jobs = false
		LJF._quickplay_search = true -- other mods' search hooks (Stealth Heist Filter) stay out
		-- Hold CrimeNet's 5 s refresh until the result is in (f puts it back), so it can't
		-- take over the search callback.
		self._refresh_server_t = Application:time() + 15

		mm:search_lobby(nil, false)

		LJF._quickplay_search = nil
		mm._lobby_return_count = saved.count
		mm._lobby_filters = saved.filters
		gs.gamemode_filter = saved.mode
		gs.search_appropriate_jobs = saved.appropriate
	end
end
