--- Runtime test of me-network issues #873 and #874: the search key (Ctrl + F, the custom input fork-me-focus-search linked to
--- the game's "focus-search"). The harness has no player, so the windows are opened for a stand-in with a stand-in GUI
--- (remote gregtorio-me-gui stand_in, stand_in_open_entity) and the key is pressed through stand_in_search_key, which hands
--- picker.focus_search an event with `in_gui` and the element under the cursor. Tested: the ME Terminal and the ME Interface
--- Terminal (issue #874: its field `fork_me_it_search` was never found) focus their search field and select its text with the
--- cursor over the world and over the window; a window without a search field (the ME Drive) takes nothing; the key is left
--- to the game when the cursor is over another GUI (the Factoriopedia on top of the window, issue #873) and when the ME window
--- is not the player's opened GUI; and the rule itself (picker.takes_search_key) over all its inputs. The real Factoriopedia
--- is tested in game.
--- Issues #953 and #954 (the same windows, stand_in_pedia): the Factoriopedia key over an item and a fluid opens the
--- page of what it shows and its mouse click takes nothing, a plain click afterwards does; the window is released meanwhile
--- (on the screen, not the opened GUI) and is the opened GUI again after Escape, "E", the mouse over another slot, a click or the
--- search key over the world; released, the search key is the Factoriopedia's, and the Escape after it closes only its search.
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

		local pinv, hand = game.create_inventory(10), game.create_inventory(1)
		g("stand_in", "searchkey", { main = pinv, cursor = hand[1], index = 9873, gui = true })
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
				r = key{ in_gui = false, opened_other = true }
				expect(left(r), what .. "the ME window is not the opened GUI: " .. serpent.line(r))
				r = key{ in_gui = true }
				expect(left(r), what .. "cursor over a GUI that is no element: " .. serpent.line(r))
				g("stand_in_close_window", "searchkey")
			end
		end
		--- the Factoriopedia in front of the ME Terminal
		--- (the drive is filled here, not in setup: what setup does shifts the job steps of the other tests, which count ticks)
		local drive = s.find_entity("me-drive", { BX + 8.5, BY - 0.5 })
		if drive then
			local cell = game.create_inventory(1)
			cell[1].set_stack{ name = "me-16k-fluid-storage-cell", count = 1 }
			remote.call("gregtorio-me-network", "insert_cell", drive, cell[1], 5)
			cell.destroy()
			for _, name in ipairs{ "iron-plate", "copper-plate" } do
				expect(remote.call("gregtorio-me-network", "store_in_drive", drive, name, 500) == 500, name .. " into the drive")
			end
			remote.call("gregtorio-me-network", "store_fluid_in_drive", drive, "water", 1000)
		end
		local term = s.find_entity("me-terminal", { BX + 10.5, BY - 0.5 })
		if term and pcall(g, "stand_in_open_entity", "searchkey", term) then
			local function pedia(what, spec) return g("stand_in_pedia", "searchkey", what, spec) end
			local function key(spec) return g("stand_in_search_key", "searchkey", spec) end
			local function slot(k, more)
				local t = { act = "term_take", field = "key", value = k }
				for a, b in pairs(more or {}) do t[a] = b end
				return t
			end
			local function stock() return remote.call("gregtorio-me-network", "count", term, "iron-plate") end
			local function front(r) return r.open and r.released and not r.opened end
			local function back(r) return r.open and r.opened and not r.released end
			local line = serpent.line
			local iron, copper = slot("iron-plate"), slot("copper-plate")
			local before = stock()
			local r = pedia("key", iron)
			expect(r.found and r.result == "item/iron-plate" and r.pages[1] == "item/iron-plate" and front(r), "the key over an item: " .. line(r))
			r = pedia("click", slot("iron-plate", { alt = true }))
			expect(stock() == before and pinv.is_empty() and hand.is_empty() and front(r), "the key's own click takes nothing: " .. line(r))
			g("stand_in_refresh", "searchkey")
			expect(front(pedia("hover", iron)), "a refresh, and the mouse still over the slot: the window stays released")
			local k = key{ in_gui = true }
			expect(k.taken == false and k.field == nil and front(pedia()), "the search key is the Factoriopedia's: " .. line(k))
			expect(front(pedia("escape")), "Escape after the search key closes the Factoriopedia's search only")
			expect(back(pedia("escape")), "the next Escape: the window is the opened GUI again")
			pedia("key", copper)
			expect(back(pedia("confirm")), "E closed the Factoriopedia: the window is the opened GUI again")
			pedia("key", copper)
			expect(back(pedia("hover", iron)), "the mouse over another slot: the window is the opened GUI again")
			r = pedia("key", slot("fluid/water"))
			expect(r.found and r.result == "fluid/water" and r.pages[#r.pages] == "fluid/water" and front(r), "the key over a fluid: " .. line(r))
			k = key{ in_gui = false }
			expect(k.taken == true and k.field == "fork_me_search" and back(pedia()), "the search key over the world: " .. line(k))
			local pages = #pedia().pages
			r = pedia("key", { selected = "item" })
			expect(r.result == "game" and #r.pages == pages and front(r), "the game's own page (the inventory pane): " .. line(r))
			before = stock()
			r = pedia("click", iron)
			expect(back(r) and hand[1].valid_for_read and stock() == before - hand[1].count, "a plain click takes a stack and gives the window back: " .. line(r) .. " " .. stock() .. "/" .. before)
			r = pedia("key", { selected = "item-group" })
			expect(r.result == nil and back(r), "nothing with a page under the mouse: " .. line(r))
			--- opened by the tool bar's button: the first search key releases the window, the next one is the Factoriopedia's
			k = key{ in_gui = true }
			expect(k.taken == false and front(pedia()), "the search key over a GUI of the game: " .. line(k))
			k = key{ in_gui = true, over = "window" }
			expect(k.taken == true and back(pedia()), "the search key over the window again: " .. line(k))
			--- "E" with the Factoriopedia closed by its X: the game opens the character's window, both close
			pedia("key", iron)
			r = pedia("opened")
			expect(not r.open and not r.released, "the character's window: " .. line(r))
			g("stand_in_close_window", "searchkey")
		else
			expect(false, "the ME Terminal did not open for the Factoriopedia test")
		end
		--- no window at all
		local r = g("stand_in_search_key", "searchkey", { in_gui = false })
		expect(r.taken == false, "no ME window: " .. serpent.line(r))
		g("stand_in_forget", "searchkey")
		pinv.destroy()
		hand.destroy()
		me_report("SEARCHKEY", "The search key in the ME windows", problems,
			"the ME Terminal and the ME Interface Terminal focus their search, another GUI in front keeps the key, the Factoriopedia key opens a slot's page")
	end

	function T.running(check) check(storage.searchkey873 and storage.searchkey873.done, "the search key") end

	return T
end
