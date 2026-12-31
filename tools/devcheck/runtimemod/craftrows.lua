--- Runtime test of me-network issue #751: the rows of the ME Terminal's Crafting tab grid (the craftable items). It had 4
--- rows on every screen; it has up to 8 now, by the player's screen (remote gregtorio-me-terminal craft_rows, the height in
--- GUI pixels = screen height over UI scale):
--- * 1080p at 100 % and at 125 %: 8 rows; 1440p: 8 (never more);
--- * 720 GUI pixels (1280 x 720 at 100 %, 1080p at 150 %): 4 rows, 5 in a game without qualities (issue #770: 6 before, with too
---   little kept for the rest of the window; issue #896: the Craft button's row below the quality);
--- * a very small screen (600 pixels, 1080p at 200 %): the 4 rows it had, never fewer.
--- And the window itself: an ME Terminal opened for a stand-in player with a 1080p screen has the grid's scroll pane at
--- 8 * 40 + 8 pixels, with a 720p screen at that number of rows; the storage tab's grid keeps its 9 rows.
---
--- Issue #931: the list and the plan's pane share one height. A network of its own has processing patterns whose plans need 104
--- different items, once in stock (BIG) and once missing (LACK), one that needs two items (SMALL), and more than 40 craftable
--- items. On screens of 1080 and 720 pixels at 100 % and 150 % UI scale, in the ME Terminal and in the wireless one (an ME
--- Wireless Access Point):
--- * the list keeps at least 4 rows whatever is picked, also in a window opened again with the big plan picked, and does not
---   change with the pick; its minimal height is what it has with fewer than 4 rows (a search with few hits leaves no gap);
--- * the CPU line and the plan's slots are in the scroll pane, the pick, the amount, the CPU choice, the Craft button and the plan
---   line are not; the pane has a limited height, and list + pane + everything else stay within the screen, counted with the group
---   tabs (one row of them on the small screens);
--- * the reasons why patterns cannot be used are in the info line's tooltip, not in the line;
--- * the missing ingredients come first; the pane goes to its top for another pick and stays where it is at a refresh.
--- The harness lays out no GUI: what the window measures is checked in a client (FIXED, the measured rest of the window).
--- Loaded by control.lua: require("craftrows")(H) returns { setup, tick, running }.

local GUI, TERM = "gregtorio-me-gui", "gregtorio-me-terminal"
local NET = "gregtorio-me-network"
local START = 160
local BX, BY = 80, 240                   -- (inside the cleared test area, TEST_RADIUS of control.lua; clear of the other tests)
local FIXED = 420                        -- (with qualities; 36 less without)
local PER = 26                           -- (ingredients per part: at most 32 rows in a pattern; 4 parts make 104)

local TYPES = { item = true, ammo = true, capsule = true, module = true, tool = true, ["rail-planner"] = true }

return function(H)
	local me_report = H.me_report
	local T = {}

	--- the items of the test: 208 raw ones, and craftables for the list (none of them storable only with data)
	local function names()
		local raw, out = {}, {}
		for name, i in pairs(prototypes.item) do
			if TYPES[i.type] and not i.hidden and not i.parameter and i.stack_size > 1 and i.get_spoil_ticks() == 0
				and not name:find("^me%-") then
				if #raw < 8 * PER then raw[#raw + 1] = name elseif #out < 62 then out[#out + 1] = name end
			end
		end
		return raw, out
	end

	--- a researched recipe of items only (Gregtorio has none named after vanilla's gear wheel)
	local function item_recipe()
		for name, r in pairs(game.forces.player.recipes) do
			local ok = r.enabled and not r.hidden and not r.prototype.parameter and #r.ingredients > 0 and #r.products == 1
				and r.products[1].type == "item"
			for _, i in ipairs(r.ingredients) do ok = ok and i.type == "item" end
			if ok then return name end
		end
	end

	function T.setup(s)
		local fails = {}
		local what = "crafting tab heights"
		H.power(s, fails, what, BX, BY)
		local raw, out = names()
		if #raw < 8 * PER or #out < 53 then return { what .. ": too few items for the test: " .. #raw .. ", " .. #out } end
		local ctrl = H.me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local d1 = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, {}, "16k")
		local d2 = H.me_drive(s, fails, what, BX + 8.5, BY + 0.5, {}, "16k")
		local term = H.me_place(s, fails, what, "me-terminal", BX + 10.5, BY - 0.5)
		local ap = H.me_place(s, fails, what, "me-wireless-access-point", BX + 10.5, BY + 0.5)
		local cpu = H.me_place(s, fails, what, "me-256k-crafting-storage", BX + 12.5, BY - 1.5)
		local connect = { ctrl, d1, d2, term, ap, cpu }
		local function pattern(key, first, n)
			local def = { kind = "processing", inputs = {}, outputs = { { key = key, amount = 1 } } }
			for i = first, first + n - 1 do def.inputs[#def.inputs + 1] = { key = raw[i], amount = 1 } end
			return def
		end
		local function of(key, parts)
			local def = { kind = "processing", inputs = {}, outputs = { { key = key, amount = 1 } } }
			for i, part in ipairs(parts) do def.inputs[i] = { key = part, amount = 1 } end
			return def
		end
		local defs, big, lack = {}, {}, {}
		for i = 1, 4 do
			big[i], lack[i] = out[i], out[i + 4]
			defs[#defs + 1] = pattern(big[i], (i - 1) * PER + 1, PER)
			defs[#defs + 1] = pattern(lack[i], (i + 3) * PER + 1, PER)
		end
		lack[5] = raw[1]                                       -- (one ingredient of the missing plan is in stock)
		defs[#defs + 1] = of(out[9], big)
		defs[#defs + 1] = of(out[10], lack)
		defs[#defs + 1] = pattern(out[11], 1, 2)
		defs[#defs + 1] = { kind = "crafting", recipe = item_recipe() }     -- (next to a chest: a pattern the network cannot use)
		for i = 12, #out do defs[#defs + 1] = pattern(out[i], 1, 1) end
		for n = 0, math.ceil(#defs / 9) - 1 do
			local p = H.me_place(s, fails, what, "me-pattern-provider", BX + 0.5 + 2 * n, BY + 4.5)
			H.me_place(s, fails, what, "iron-chest", BX + 0.5 + 2 * n, BY + 5.5)
			connect[#connect + 1] = p
			if p then H.give_patterns(p, { table.unpack(defs, n * 9 + 1, math.min(#defs, n * 9 + 9)) }, fails) end
		end
		H.me_connect(fails, what, connect)
		storage.craftrows931_scene = { ctrl = ctrl, term = term, ap = ap, raw = raw, big = out[9], lack = out[10], small = out[11] }
		return fails
	end

	--- issue #931: the Crafting tab of the terminal and the wireless one on the screens, with the big plans
	local function plans(expect)
		local sc = storage.craftrows931_scene
		if not (sc and sc.ctrl and sc.ctrl.valid and sc.term and sc.term.valid and sc.ap and sc.ap.valid) then
			return expect(false, "the network of the big plans was not built")
		end
		for i = 1, 4 * PER do
			local n = remote.call(NET, "insert", sc.ctrl, sc.raw[i], 10)
			expect(n == 10, "the network takes 10 " .. sc.raw[i] .. ": " .. tostring(n))
		end
		local g = function(fn, ...) return remote.call(GUI, fn, ...) end
		local fixed = FIXED - (script.feature_flags.quality and 0 or 36)
		local inv = game.create_inventory(10)
		local index = 9430
		for _, screen in ipairs({ { 1080, 1 }, { 1080, 1.5 }, { 720, 1 }, { 1080, 1.25 }, { 1440, 1 } }) do
			for _, entity in ipairs({ sc.term, sc.ap }) do
				index = index + 1
				local who = "craftrows931-" .. index
				local at = screen[1] .. "@" .. screen[2] .. " " .. entity.name .. ": "
				local space = screen[1] / screen[2]
				g("stand_in", who, { main = inv, index = index, gui = true, screen = { height = screen[1], scale = screen[2] } })
				local function pick(key)
					expect(g("stand_in_slot_click", who, "term_pick", "key", key), at .. key .. " is in the list")
					return g("stand_in_crafting", who)
				end
				local function check(c, what)
					local w = at .. what .. ": "
					expect(c.items >= 40, w .. "the list has more than 4 rows: " .. c.items)
					expect(c.list_max >= 4 * 40 and c.list_min == 4 * 40, w .. "the list keeps 4 rows: " .. tostring(c.list_min) .. " to "
						.. tostring(c.list_max))
					expect(c.pane_type == "scroll-pane" and c.pane_shown and c.pane_max >= 48 and c.pane_max <= 320,
						w .. "the plan is in a scroll pane of a limited height: " .. tostring(c.pane_type) .. " " .. tostring(c.pane_max))
					expect(c.inside.fork_me_plan_cpus and c.inside.fork_me_plan_grid and c.outside.fork_me_pick and c.outside.fork_me_amount
						and c.outside.fork_me_cpu_pick and c.outside.fork_me_craft and c.outside.fork_me_plan,
						w .. "only the CPU line and the slots scroll: " .. serpent.line(c.inside))
					expect(c.first == "fork_me_plan_grid", w .. "the slots come before the CPU line (issue #942): " .. tostring(c.first))
					local top = c.groups and math.ceil(c.groups.n / c.groups.columns) * c.groups.size + 4 or 0
					expect(c.groups, w .. "the group tabs are shown")
					if c.groups and space < 800 and c.groups.n <= 16 then
						expect(c.groups.columns >= c.groups.n, w .. "one row of group tabs: " .. serpent.line(c.groups))
					end
					if entity == sc.ap and space >= 800 then top = top + 34 end
					local sum = fixed + top + c.list_max + c.pane_max
					expect(sum <= space, w .. "the window fits " .. space .. " pixels: " .. sum)
				end
				local ok, err
				if entity == sc.term then ok, err = pcall(g, "stand_in_open_entity", who, entity) else ok, err = pcall(g, "stand_in_open_named", who, "terminal", entity) end
				expect(ok, at .. "the window opens: " .. tostring(err))
				if ok and g("stand_in_select_tab", who, "fork_me_tabs", 2) then
					local none = g("stand_in_crafting", who)
					expect(not none.pane_shown, at .. "no plan pane without a pick")
					expect(type(none.info_tip) == "table" and none.info_tip[2] and none.info_tip[2][1]:find("^fork%-me%-craft%.ignored%-"),
						at .. "the info line's tooltip says why a pattern cannot be used: " .. serpent.line(none.info_tip))
					--- issue #943: a window centred for less than a plan moves up with it (`ends`), a refresh leaves it where it is
					local function ends(c, what)
						local place = g("stand_in_place", who)
						local top = c.groups and math.ceil(c.groups.n / c.groups.columns) * c.groups.size + 4 or 0
						if entity == sc.ap and space >= 800 then top = top + 34 end
						local list = math.min(c.list_max, math.ceil(c.items / 10) * 40 + 8)
						local bottom = place.y / screen[2] + fixed + top + list + c.pane_max
						expect(place.x == 100 and place.y >= 0 and bottom <= space + 1, at .. what .. " ends on the screen: " .. place.y
							.. " to " .. bottom)
					end
					g("stand_in_place", who, 500)
					local small = pick(sc.small)
					check(small, "a small plan")
					expect(#small.slots == 2, at .. "the small plan has two slots: " .. #small.slots)
					local big = pick(sc.big)
					check(big, "a plan of 104 items in stock")
					ends(big, "the window with the big plan")
					g("stand_in_place", who, 300)
					g("stand_in_crafting", who)
					expect(g("stand_in_place", who).y == 300, at .. "a refresh does not move a window the player moved")
					expect(#big.slots == 4 * PER and big.slots[1] == "slot_button", at .. "the big plan's slots: " .. #big.slots .. " "
						.. tostring(big.slots[1]))
					expect(big.list_max == small.list_max, at .. "the list does not change with the pick: " .. small.list_max .. ", " .. big.list_max)
					expect(big.to_top == small.to_top + 1, at .. "another pick is shown from its top")
					--- the stock of an ingredient changed, a refresh: the pane stays where the player scrolled it
					remote.call(NET, "insert", sc.ctrl, sc.raw[1], 1)
					expect(g("stand_in_crafting", who).to_top == big.to_top, at .. "a refresh does not scroll")
					local lack = pick(sc.lack)
					check(lack, "a plan with 104 items missing")
					expect(#lack.slots == 4 * PER + 1 and lack.slots[1] == "red_slot_button" and lack.slots[4 * PER] == "red_slot_button"
						and lack.slots[4 * PER + 1] == "slot_button", at .. "the missing ones come first: " .. #lack.slots)
					--- closed and opened again with the big plan picked
					pick(sc.big)
					g("stand_in_close_window", who, false)
					if entity == sc.ap then g("stand_in_open_named", who, "terminal", entity) else g("stand_in_open_entity", who, entity) end
					local again = g("stand_in_crafting", who)
					check(again, "opened again")
					expect(#again.slots == 4 * PER, at .. "opened again with the same pick: " .. #again.slots)
					--- a search with one hit
					g("stand_in_type", who, "term_search", sc.small)
					local one = g("stand_in_crafting", who)
					expect(one.items > 0 and one.items <= 30 and one.list_min == math.ceil(one.items / 10) * 40,
						at .. "a search with " .. one.items .. " hits leaves no gap: " .. tostring(one.list_min))
					g("stand_in_close_window", who, false)
				end
				g("stand_in_forget", who)
			end
		end
		inv.destroy()
	end

	function T.tick()
		local st = storage.craftrows751
		if st or game.tick < START then return end
		st = { problems = {}, done = true }
		storage.craftrows751 = st
		local problems = st.problems
		local function expect(ok, text) if not ok then problems[#problems + 1] = text end end
		local function finish(note) me_report("CRAFTROWS", "rows of the craftable grid (issue #751)", problems, note) end
		if not remote.interfaces[TERM].craft_rows then return finish("nothing to check: a version before #751") end
		local function rows(height, scale) return remote.call(TERM, "craft_rows", height, scale) end
		--- (issue #896: with qualities the CPU and the Craft button have a row of their own: one row less on 720 GUI pixels)
		local small = script.feature_flags.quality and 4 or 5
		local cases = { { 1080, 1, 8 }, { 1080, 1.25, 8 }, { 1440, 1, 8 }, { 720, 1, small }, { 1080, 1.5, small }, { 600, 1, 4 }, { 1080, 2, 4 } }
		local got = {}
		for _, c in ipairs(cases) do
			local r = rows(c[1], c[2])
			got[#got + 1] = c[1] .. "@" .. c[2] .. "=" .. tostring(r)
			expect(r == c[3], "a screen of " .. c[1] .. " pixels at scale " .. c[2] .. ": " .. tostring(r) .. " rows, expected " .. c[3])
		end

		--- issue #931: the budget alone, for all numbers of group tab rows, the wireless button and the longest plan line
		for _, c in ipairs({ { 1080, 1 }, { 1080, 1.25 }, { 1080, 1.5 }, { 720, 1 }, { 1440, 1 }, { 2160, 2 } }) do
			local space = c[1] / c[2]
			for _, extra in ipairs(space < 800 and { 0, 29, 41, 55 } or { 0, 55, 106, 140 }) do
				for lines = 1, 4 do
					local l = remote.call(TERM, "craft_layout", c[1], c[2], extra, lines)
					local fixed = FIXED - (script.feature_flags.quality and 0 or 36)
					local sum = fixed + extra + l.list + l.plan + (math.min(lines, l.lines) - 1) * 20
					expect(sum <= space and l.rows >= 4 and l.plan >= 48 and l.lines >= 1, "the layout on " .. c[1] .. "@" .. c[2] .. " with "
						.. extra .. " pixels more and " .. lines .. " lines: " .. sum .. ", " .. serpent.line(l))
				end
			end
		end
		plans(expect)

		--- the window: a terminal of the test map opened for a stand-in with a screen
		local term
		for _, s in pairs(game.surfaces) do
			term = s.find_entities_filtered{ name = "me-terminal", limit = 1 }[1]
			if term then break end
		end
		if term then
			local g = function(fn, ...) return remote.call(GUI, fn, ...) end
			local inv = game.create_inventory(10)
			for _, c in ipairs({ { "hd", 1080, 8 }, { "small", 720, small } }) do
				local name = "craftrows-" .. c[1]
				g("stand_in", name, { main = inv, index = c[2] == 1080 and 9421 or 9422, gui = true, screen = { height = c[2], scale = 1 } })
				local ok, err = pcall(g, "stand_in_open_entity", name, term)
				expect(ok, "the terminal's window for a stand-in: " .. tostring(err))
				if ok then
					local h = g("stand_in_scroll_height", name, "fork_me_craft_grid")
					expect(h == c[3] * 40 + 8, "the craftable grid on a " .. c[2] .. " pixel screen: " .. tostring(h) .. " pixels, expected "
						.. (c[3] * 40 + 8))
					local sh = g("stand_in_scroll_height", name, "fork_me_grid")
					expect(sh == 9 * 40 + 8, "the storage grid keeps 9 rows: " .. tostring(sh))
					g("stand_in_close_window", name, false)
				end
				g("stand_in_forget", name)
			end
			inv.destroy()
		else
			expect(false, "no ME Terminal on the test map")
		end
		finish(table.concat(got, ", ") .. "; issue #931: plans of " .. 4 * PER .. " items, list and plan within the screen")
	end

	function T.running(check) check(storage.craftrows751 and storage.craftrows751.done, "rows of the craftable grid") end

	return T
end
