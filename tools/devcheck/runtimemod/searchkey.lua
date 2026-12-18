--- Runtime test of me-network issues #873 and #874: the search key (Ctrl + F, the custom input fork-me-focus-search linked to
--- the game's "focus-search"). The harness has no player, so the windows are opened for a stand-in with a stand-in GUI
--- (remote gregtorio-me-gui stand_in, stand_in_open_entity) and the key is pressed through stand_in_search_key, which hands
--- picker.focus_search an event with `in_gui` and the element under the cursor. Tested: the ME Terminal and the ME Interface
--- Terminal (issue #874: its field `fork_me_it_search` was never found) focus their search field and select its text with the
--- cursor over the world and over the window; a window without a search field (the ME Drive) takes nothing; the key is left
--- to the game when the cursor is over another GUI (the Factoriopedia on top of the window, issue #873) and when the ME window
--- is not the player's opened GUI; and the rule itself (picker.takes_search_key) over all its inputs. The real Factoriopedia
--- is tested in game.
--- Loaded by control.lua: require("searchkey")(H) returns { setup, tick, running }.

local GUI = "gregtorio-me-gui"
local BX, BY = -300, 260          -- (inside the cleared test area: TEST_RADIUS of control.lua)
local START = 140

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	function T.setup(s)
		local fails = {}
		local what = "search key"
		power(s, fails, what, BX, BY)
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, {}, "16k")
		local term = me_place(s, fails, what, "me-terminal", BX + 10.5, BY - 0.5)
		H.cable_row(s, fails, BX + 11, BX + 14, BY - 1)
		me_place(s, fails, what, "me-interface-terminal", BX + 15.5, BY - 0.5)
		H.me_connect(fails, what, { ctrl, drive, term })
		return fails
	end

	function T.tick()
		local st = storage.searchkey873
		if st or game.tick < START then return end
		st = { problems = {}, done = true }
		storage.searchkey873 = st
		local problems = st.problems
		local function expect(ok, text) if not ok then problems[#problems + 1] = text end end
		local g = function(fn, ...) return remote.call(GUI, fn, ...) end
		local s = game.surfaces[1]
		local blocks = {
			{ name = "me-terminal", x = 10.5, field = "fork_me_search" },
			{ name = "me-interface-terminal", x = 15.5, field = "fork_me_it_search" },
			{ name = "me-drive", x = 8.5 },                                   -- (no search field)
		}

		--- the rule: true only for our window in front with the cursor over the world or over our window
		for _, ours in ipairs{ true, false } do
			for _, in_gui in ipairs{ true, false } do
				for _, over in ipairs{ true, false } do
					local want = ours and (not in_gui or over)
					local got = g("takes_search_key", ours, in_gui, over)
					expect(got == want, "takes_search_key(" .. tostring(ours) .. ", " .. tostring(in_gui) .. ", "
						.. tostring(over) .. ") = " .. tostring(got))
				end
			end
		end

		local pinv = game.create_inventory(10)
		g("stand_in", "searchkey", { main = pinv, index = 9873, gui = true })
		for _, b in ipairs(blocks) do
			local e = s.find_entity(b.name, { BX + b.x, BY - 0.5 })
			local what = b.name .. ": "
			local ok, view = pcall(g, "stand_in_open_entity", "searchkey", e)
			if not e then
				expect(false, what .. "not built")
			elseif not (ok and view) then
				expect(false, what .. "the window did not open: " .. tostring(view))
			else
				local function key(spec) return g("stand_in_search_key", "searchkey", spec) end
				local function taken(r) return r.taken == true and r.field == b.field and r.all == true end
				local function left(r) return r.taken == false and r.field == nil end
				local r = key{ in_gui = false }
				if b.field then
					expect(taken(r), what .. "cursor over the world: " .. serpent.line(r))
					r = key{ in_gui = true, over = "window" }
					expect(taken(r), what .. "cursor over the window: " .. serpent.line(r))
				else
					expect(left(r), what .. "no search field, nothing focused: " .. serpent.line(r))
				end
				r = key{ in_gui = true, over = "other" }
				expect(left(r), what .. "cursor over another GUI (the Factoriopedia on top): " .. serpent.line(r))
				r = key{ in_gui = true }
				expect(left(r), what .. "cursor over a GUI that is no element: " .. serpent.line(r))
				r = key{ in_gui = false, opened_other = true }
				expect(left(r), what .. "the ME window is not the opened GUI: " .. serpent.line(r))
				g("stand_in_close_window", "searchkey")
			end
		end
		--- no window at all
		local r = g("stand_in_search_key", "searchkey", { in_gui = false })
		expect(r.taken == false, "no ME window: " .. serpent.line(r))
		g("stand_in_forget", "searchkey")
		pinv.destroy()
		me_report("SEARCHKEY", "The search key in the ME windows", problems,
			"the ME Terminal and the ME Interface Terminal focus their search, another GUI in front keeps the key")
	end

	function T.running(check) check(storage.searchkey873 and storage.searchkey873.done, "the search key") end

	return T
end
