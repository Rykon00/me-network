--- Runtime test of me-network issue #848: the item group tabs of the ME Terminal. A network holds iron plates, transport belts
--- and water, and a pattern provider with two processing patterns into a chest makes iron gear wheels and transport belts.
--- Through a stand-in player with a GUI (the window's own code):
--- * the Storage tab: the group row has a tab for each group of what is stored (the groups of iron plate, transport belt and
---   water, as the prototypes say), in the game's order; the tab of iron plate's group shows only what is in it, and the
---   choice is the player's (prefs.group);
---   which of them share a group is read from the prototypes (Space Exploration: iron plate and water are both "resources");
--- * a search that finds nothing in the chosen group shows All (the belts), and the group comes back with the search cleared;
--- * the Crafting tab: the chosen group shows the craftable items of that group only (the gear wheel, not the belt), All both,
---   and a group with nothing craftable shows All too (Space Exploration: "resources");
--- * the Jobs tab has no group row.
--- Loaded by control.lua like sortprefs.lua.

local NET, TERM, GUI, AC, PT = "gregtorio-me-network", "gregtorio-me-terminal", "gregtorio-me-gui", "gregtorio-me-autocraft",
	"gregtorio-me-pattern-terminal"
local BX, BY = 100, 300                  -- (inside the cleared test area, TEST_RADIUS of control.lua; clear of the other tests)
local CHECK = 140
local WHO = "groupterm848"

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	function T.setup(s)
		local fails = {}
		local what = "terminal group tabs"
		power(s, fails, what, BX, BY)
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, {}, "16k")
		local fdrive = H.me_drive(s, fails, what, BX + 8.5, BY + 0.5, {}, "1k", true)
		local term = me_place(s, fails, what, "me-terminal", BX + 12.5, BY - 2.5)
		local prov = me_place(s, fails, what, "me-pattern-provider", BX + 14.5, BY + 0.5)
		me_place(s, fails, what, "iron-chest", BX + 14.5, BY + 1.5)
		H.me_connect(fails, what, { ctrl, drive, fdrive, term, prov })
		storage.groupterm848_scene = { ctrl = ctrl, term = term, prov = prov }
		return fails
	end

	function T.tick()
		if game.tick ~= CHECK then return end
		local st = { problems = {}, done = true }
		storage.groupterm848 = st
		local problems = st.problems
		local function finish(note) me_report("GROUPTERM", "ME Terminal item group tabs (issue #848)", problems, note) end
		local sc = storage.groupterm848_scene
		local ctrl, term, prov = sc and sc.ctrl, sc and sc.term, sc and sc.prov
		if not (ctrl and ctrl.valid and term and term.valid and prov and prov.valid) then
			problems[#problems + 1] = "the test blocks were not built"
			return finish()
		end
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		remote.call(NET, "insert", ctrl, "iron-plate", 30)
		remote.call(NET, "insert", ctrl, "transport-belt", 20)
		remote.call(NET, "insert_fluid", ctrl, "water", 1000)
		for _, out in ipairs({ "iron-gear-wheel", "transport-belt" }) do
			local tmp = game.create_inventory(2)
			tmp.insert{ name = "me-blank-pattern", count = 1 }
			remote.call(PT, "encode_def", tmp, nil, { kind = "processing", inputs = { { key = "iron-plate", amount = 1 } },
				outputs = { { key = out, amount = 1 } } })
			expect(remote.call(AC, "insert_pattern", prov, (tmp.find_item_stack("me-encoded-pattern"))) ~= nil, "pattern " .. out)
			tmp.destroy()
		end
		local plate_group = prototypes.item["iron-plate"].group.name
		local belt_group = prototypes.item["transport-belt"].group.name
		local water_group = prototypes.fluid["water"].group.name
		local gear_group = prototypes.item["iron-gear-wheel"].group.name
		local inv = game.create_inventory(10)
		remote.call(GUI, "stand_in", WHO, { main = inv, index = 9848, gui = true })
		local function sprites(element, prefix)
			local out = {}
			for _, btn in ipairs(remote.call(GUI, "stand_in_numbers", WHO, element)) do
				out[#out + 1] = (btn.sprite or ""):gsub("^" .. prefix, "")
			end
			return table.concat(out, " ")
		end
		local function grid() return sprites("fork_me_grid", "[a-z]+/") end
		local function groups() return sprites("fork_me_groups", "item%-group/") end
		local ok, err = pcall(remote.call, GUI, "stand_in_open_entity", WHO, term)
		expect(ok, "the terminal window did not open: " .. tostring(err))
		if not ok then return finish() end
		remote.call(GUI, "stand_in_select_tab", WHO, "fork_me_tabs", 1)

		--- the names of `list` ({ name, its group } pairs) in the group `group`, in their order
		local function in_group(list, group)
			local out = {}
			for _, e in ipairs(list) do
				if e[2] == group then out[#out + 1] = e[1] end
			end
			return table.concat(out, " ")
		end
		local plate_tab = in_group({ { "iron-plate", plate_group }, { "transport-belt", belt_group }, { "water", water_group } }, plate_group)

		--- the Storage tab
		local want = {}
		for _, g in ipairs({ plate_group, belt_group, water_group }) do want[g] = true end
		local order = {}
		for g in pairs(want) do order[#order + 1] = g end
		table.sort(order, function(a, b)
			local oa, ob = prototypes.item_group[a].order, prototypes.item_group[b].order
			return oa ~= ob and oa < ob or (oa == ob and a < b)
		end)
		expect(groups() == table.concat(order, " "), "the group tabs: " .. groups() .. ", expected " .. table.concat(order, " "))
		expect(grid() == "iron-plate transport-belt water", "All at first: " .. grid())
		expect(remote.call(GUI, "stand_in_act", WHO, "term_group", plate_group), "no tab of " .. plate_group)
		expect(grid() == plate_tab, "the tab of " .. plate_group .. ": " .. grid() .. ", expected " .. plate_tab)
		expect(remote.call(TERM, "prefs", 9848).group == plate_group, "the choice is not the player's")
		--- a search that finds nothing in the group: All; cleared: the group again
		remote.call(GUI, "stand_in_type", WHO, "term_search", "belt")
		expect(grid() == "transport-belt", "a search for belt in the tab of " .. plate_group .. ": " .. grid())
		--- issue #944: nothing matches; that is not an empty network
		remote.call(GUI, "stand_in_type", WHO, "term_search", "zzzz")
		local none = remote.call(GUI, "stand_in_caption", WHO, "fork_me_status")
		expect(type(none) == "table" and none[1] == "fork-me-terminal.no-match", "the text of a search without a match: " .. serpent.line(none))
		remote.call(GUI, "stand_in_type", WHO, "term_search", "")
		expect(grid() == plate_tab, "the search cleared: " .. grid() .. ", expected " .. plate_tab)

		--- the Crafting tab: the craftable items of the chosen group, all of them when it has none
		remote.call(GUI, "stand_in_select_tab", WHO, "fork_me_tabs", 2)
		local function set(text)
			local out = {}
			for w in text:gmatch("%S+") do out[#out + 1] = w end
			table.sort(out)
			return table.concat(out, " ")
		end
		local wanted = in_group({ { "iron-gear-wheel", gear_group }, { "transport-belt", belt_group } }, plate_group)
		if wanted == "" then wanted = "iron-gear-wheel transport-belt" end
		local craft = sprites("fork_me_craft_grid", "[a-z]+/")
		expect(set(craft) == set(wanted), "the Crafting tab in the tab of " .. plate_group .. ": " .. craft .. ", expected " .. wanted)
		remote.call(GUI, "stand_in_act", WHO, "term_group", "all")
		craft = sprites("fork_me_craft_grid", "[a-z]+/")
		expect(craft:find("iron-gear-wheel", 1, true) and craft:find("transport-belt", 1, true), "the Crafting tab, All: " .. craft)
		expect(remote.call(TERM, "prefs", 9848).group == nil, "All is not nil in the preference")

		--- the Jobs tab: no group row
		remote.call(GUI, "stand_in_select_tab", WHO, "fork_me_tabs", 3)
		expect(groups() == "", "the Jobs tab shows group tabs: " .. groups())
		remote.call(GUI, "stand_in_close_window", WHO, false)
		remote.call(GUI, "stand_in_forget", WHO)
		inv.destroy()
		finish("tabs of the stored groups in the game's order, a tab filters Storage and Crafting, a search without a match shows All")
	end

	function T.running(check) check(storage.groupterm848 and storage.groupterm848.done, "ME Terminal item group tabs") end
	return T
end
