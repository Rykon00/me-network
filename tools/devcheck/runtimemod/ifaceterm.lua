--- Runtime test of me-network issue #336: the ME Interface Terminal. One network with three pattern providers (one next to a
--- molecular assembler, one next to a chest and full, one alone), four ME Interfaces (one with config rows) and the terminal;
--- a provider of no network. Its list: every provider and interface of the network, providers first by the machine next to them,
--- the machine filter and its choices, "only with free slots", the search over the patterns' products (by prototype name and by
--- a translated name), the interfaces' config rows and the providers' names, the pages, one entry's data and a page built into a
--- stand-in of the window; a pattern taken out and put back by the window's click, shift + click into the first free slot, a
--- provider of another network refused; renaming (trimmed, cleared, kept by a blueprint's tag and a clone, not by a settings
--- paste); issue #858: the item filter (by name in every quality and temperature, exact, an interface's row, with the search
--- and the other filters, the picker's choice, its slot, shift + click) and the highlight of the matching slots in the colour
--- of their status; the neighbour names follow a removed chest; the terminal's screen and its power through the controller.
--- Loaded by control.lua: require("ifaceterm")(H) returns { setup, tick, running }.

local NET, AC, IT, GUI = "gregtorio-me-network", "gregtorio-me-autocraft", "gregtorio-me-interface-terminal", "gregtorio-me-gui"
local PT, IO = "gregtorio-me-pattern-terminal", "gregtorio-me-io"
local BX, BY = 200, -370          -- (inside the cleared test area: TEST_RADIUS of control.lua)
local START = 150

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	function T.setup(s)
		local fails = {}
		local what = "interface terminal"
		power(s, fails, what, BX, BY)
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, {}, "16k")
		local term = me_place(s, fails, what, "me-terminal", BX + 10.5, BY - 0.5)
		H.cable_row(s, fails, BX + 11, BX + 24, BY - 1)
		me_place(s, fails, what, "me-interface-terminal", BX + 25.5, BY - 0.5)
		for _, x in ipairs({ 11.5, 13.5, 15.5 }) do me_place(s, fails, what, "me-pattern-provider", BX + x, BY + 0.5) end
		me_place(s, fails, what, "me-molecular-assembler", BX + 11.5, BY + 1.5)
		me_place(s, fails, what, "iron-chest", BX + 13.5, BY + 1.5)
		for _, x in ipairs({ 17.5, 19.5, 21.5, 23.5 }) do me_place(s, fails, what, "me-network-interface", BX + x, BY + 0.5) end
		me_place(s, fails, what, "me-pattern-provider", BX + 11.5, BY + 8.5)              -- of no network
		H.me_connect(fails, what, { ctrl, drive, term })
		return fails
	end

	function T.tick()
		local st = storage.ifaceterm336
		if st or game.tick < START then return end
		st = { problems = {}, done = true }
		storage.ifaceterm336 = st
		local problems = st.problems
		local function expect(ok, text) if not ok then problems[#problems + 1] = text end end
		local s = game.surfaces[1]
		local function find(name, x, y) return s.find_entity(name, { BX + x, BY + y }) end
		local it = find("me-interface-terminal", 25.5, -0.5)
		local p1, p2, p3 = find("me-pattern-provider", 11.5, 0.5), find("me-pattern-provider", 13.5, 0.5), find("me-pattern-provider", 15.5, 0.5)
		local lone = find("me-pattern-provider", 11.5, 8.5)
		local i1 = find("me-network-interface", 17.5, 0.5)
		local chest = find("iron-chest", 13.5, 1.5)
		if not (it and p1 and p2 and p3 and lone and i1 and chest) then
			return me_report("IFACETERM", "ME Interface Terminal", { "entities missing" })
		end
		local why0 = remote.call(IT, "problem", it)
		if why0 then return me_report("IFACETERM", "ME Interface Terminal", { "its network does not work: " .. why0 }) end

		--- patterns (processing: they need no recipe of the game) and an interface's config rows
		local n = 0
		local function pattern(e, output)
			n = n + 1
			local tmp = game.create_inventory(2)
			tmp.insert{ name = "me-blank-pattern", count = 1 }
			remote.call(PT, "encode_def", tmp, nil, { kind = "processing", inputs = { { key = "stone", amount = n } },
				outputs = { { key = output, amount = 1 } } })
			local got, why = remote.call(AC, "insert_pattern", e, (tmp.find_item_stack("me-encoded-pattern")))   -- (one value: the stack)
			tmp.destroy()
			return got, why
		end
		expect(pattern(p1, "iron-gear-wheel") == 1 and pattern(p1, "copper-cable") == 2, "patterns of the first provider")
		for i = 1, 9 do expect(pattern(p2, i == 1 and "pipe" or "stone-brick") == i, "pattern " .. i .. " of the second provider") end
		remote.call(IO, "set_interface_slot", i1, 1, "iron-plate", "normal", 50)
		for _, e in ipairs({ p1, p2, p3 }) do remote.call(AC, "provider_info", e) end       -- (a scan: what is next to them)

		local function list(opts, names) return remote.call(IT, "list", it, opts or {}, names) or { entries = {} } end
		local function units(l)
			local out = {}
			for _, e in ipairs(l.entries) do out[#out + 1] = e.unit end
			return table.concat(out, ",")
		end
		local u = function(...)
			local out = {}
			for _, e in ipairs({ ... }) do out[#out + 1] = e.unit_number end
			return table.concat(out, ",")
		end
		local ifs = {}
		for _, x in ipairs({ 17.5, 19.5, 21.5, 23.5 }) do ifs[#ifs + 1] = find("me-network-interface", x, 0.5) end
		table.sort(ifs, function(a, b) return a.unit_number < b.unit_number end)

		--- every provider and interface of the network: providers first by the machine next to them (none, the chest, the
		--- assembler), then the interfaces; not the provider of no network
		local all = list()
		expect(all.providers == 3 and all.interfaces == 4 and #all.entries == 7, "the network's blocks: " .. all.providers .. " providers, "
			.. all.interfaces .. " interfaces, " .. #all.entries .. " entries")
		expect(units(all) == u(p3, p2, p1, ifs[1], ifs[2], ifs[3], ifs[4]), "the order: " .. units(all))
		expect(serpent.line(all.machines) == serpent.line({ "iron-chest", "me-molecular-assembler" }), "the machines: " .. serpent.line(all.machines))
		local e2 = all.entries[2]
		expect(e2 and e2.size == 9 and e2.filled == 9 and serpent.line(e2.near) == serpent.line({ "iron-chest" }), "the full provider: "
			.. serpent.line(e2))

		--- the filters
		expect(units(list{ filter = "iron-chest" }) == u(p2), "by the chest: " .. units(list{ filter = "iron-chest" }))
		expect(units(list{ filter = "me-molecular-assembler" }) == u(p1), "by the assembler")
		expect(units(list{ filter = "@interfaces" }) == u(ifs[1], ifs[2], ifs[3], ifs[4]), "the interfaces alone: " .. units(list{ filter = "@interfaces" }))
		expect(units(list{ free = true }) == u(p3, p1), "only with free slots: " .. units(list{ free = true }))

		--- the search: a product by its prototype name, by a translated name, an interface's config row, a provider's name
		expect(units(list{ search = "pipe" }) == u(p2), "search pipe: " .. units(list{ search = "pipe" }))
		expect(units(list{ search = "gear" }) == u(p1), "search gear: " .. units(list{ search = "gear" }))
		expect(units(list({ search = "Zahnrad" }, { ["item/iron-gear-wheel"] = "zahnrad" })) == u(p1), "a translated name")
		expect(units(list{ search = "iron plate" }) == u(i1), "an interface's row: " .. units(list{ search = "iron plate" }))
		expect(#list{ search = "nothing-makes-this" }.entries == 0, "a search that matches nothing")

		--- renaming: trimmed, shown, searched, sorted first among the providers without a machine; empty clears it
		expect(remote.call(IT, "rename", it, p3.unit_number, "  Smelter row  ") == true, "rename")
		expect(remote.call(AC, "get_label", p3) == "Smelter row", "the label: " .. tostring(remote.call(AC, "get_label", p3)))
		expect(units(list{ search = "smelter" }) == u(p3), "search by the name")
		local named = list().entries[1]
		expect(named and named.label == "Smelter row", "the name in the list")
		local settings = remote.call(AC, "provider_settings", p3)
		expect(settings.label == "Smelter row", "the blueprint settings hold the name")
		remote.call(AC, "built", lone, { fork_me_provider = { priority = 0, patterns = {}, label = "From a blueprint" } })
		expect(remote.call(AC, "get_label", lone) == "From a blueprint", "a blueprint's tag: " .. tostring(remote.call(AC, "get_label", lone)))
		remote.call(AC, "built", lone, nil, p3)
		expect(remote.call(AC, "get_label", lone) == "Smelter row", "a clone: " .. tostring(remote.call(AC, "get_label", lone)))
		remote.call(AC, "paste", p3, p1)
		expect(remote.call(AC, "get_label", p1) == nil, "a settings paste does not copy the name")
		expect(remote.call(IT, "rename", it, lone.unit_number, "x") == false, "a provider of no network cannot be renamed here")

		--- one entry's data and a page into a stand-in of the window
		local v = remote.call(IT, "entry_view", it, {}, 3)
		expect(v and v.kind == "provider" and v.unit == p1.unit_number and #v.slots == 9 and v.slots[1] and v.slots[3] == false
			and v.slots[1].outputs and v.slots[1].outputs[1].key == "iron-gear-wheel", "the assembler's provider: " .. serpent.line(v and v.slots and v.slots[1]))
		local vi = remote.call(IT, "entry_view", it, { filter = "@interfaces" }, 1)
		expect(vi and vi.kind == "interface" and vi.rows[1] and vi.rows[1].key == "iron-plate" and vi.rows[1].amount == 50,
			"the interface's rows: " .. serpent.line(vi and vi.rows))
		local first, last, page, pages = remote.call(IT, "page_of", it, {}, 2)
		expect(first == 7 and last == 7 and page == 2 and pages == 2, "page 2: " .. serpent.line({ first, last, page, pages }))
		first, last, page = remote.call(IT, "page_of", it, {}, 5)
		expect(page == 2, "a page after the last is the last: " .. tostring(page))
		local built = remote.call(IT, "build_page", it, {}, 1) or {}
		local slot1 = built[2] and built[2].slots and built[2].slots[1]
		expect(#built == 6 and built[1].caption == "Smelter row" and #built[2].slots == 9 and slot1.sprite == "item/pipe"
			and slot1.style == "slot_button" and built[3].slots[3].style == "slot_button" and built[5].note ~= nil,
			"page 1 built: " .. #built .. " parts, " .. serpent.line(built[2]))
		local p2built = remote.call(IT, "build_page", it, {}, 2) or {}
		expect(#p2built == 1 and p2built[1].slots == nil, "page 2 built: " .. serpent.line(p2built))
		local ibuilt = remote.call(IT, "build_page", it, { filter = "@interfaces" }, 1) or {}
		expect(ibuilt[1] and ibuilt[1].slots and ibuilt[1].slots[1] and ibuilt[1].slots[1].sprite == "item/iron-plate"
			and ibuilt[1].slots[1].number == 50, "the interface's row button: " .. serpent.line(ibuilt[1]))
		local editing = remote.call(IT, "build_page", it, {}, 1, p3.unit_number) or {}
		expect(editing[1] and editing[1].caption == "textfield", "the name field while renaming: " .. serpent.line(editing[1]))
		local none = remote.call(IT, "build_page", it, { search = "nothing-makes-this" }, 1) or {}
		expect(#none == 1 and none[1].label ~= nil, "an empty list says so")

		--- issue #746: the machines in a provider's head row, one icon per kind with its number. A provider with 64 assemblers
		--- behind ME P2P tunnels has 64 names in its `near` (EXT.note_near: one per machine): one icon, number 64, the three
		--- buttons right of it; six kinds: six icons and no "+"; 20 kinds: six icons and "+14", whose tooltip lists eight and
		--- says "6 more"; a single machine has no number; a name the game does not have is left out; none: no icon.
		if remote.interfaces[IT].build_head then
			local function head(near) return remote.call(IT, "build_head", near) end
			local many = {}
			for i = 1, 64 do many[i] = "assembling-machine-2" end
			local h = head(many)
			expect(#h.icons == 1 and h.icons[1].sprite == "entity/assembling-machine-2" and h.icons[1].number == 64 and h.more == nil
				and h.buttons == 3, "64 assemblers: " .. serpent.line(h))
			local alone = head{}
			expect(#h.icons == 1 and h.children == alone.children, "64 assemblers take one element more than no machine takes for "
				.. "its note: " .. h.children .. " and " .. alone.children)
			expect(#alone.icons == 0 and alone.buttons == 3, "no machine: " .. serpent.line(alone))
			local g = remote.call(IT, "near_groups", { "iron-chest", "assembling-machine-2", "iron-chest", "no-such-machine", "iron-chest" })
			expect(serpent.line(g) == serpent.line({ { count = 3, name = "iron-chest" }, { count = 1, name = "assembling-machine-2" } }),
				"grouped in the order of first appearance: " .. serpent.line(g))
			local one = head{ "iron-chest" }
			expect(#one.icons == 1 and one.icons[1].number == nil, "a single machine has no number: " .. serpent.line(one.icons))
			local kinds = {}
			for name, proto in pairs(prototypes.entity) do
				if proto.type == "assembling-machine" or proto.type == "furnace" or proto.type == "container" then
					kinds[#kinds + 1] = name
					if #kinds == 20 then break end
				end
			end
			if #kinds == 20 then
				local six = {}
				for i = 1, 6 do six[i] = kinds[i] end
				six[7] = kinds[1]
				local h6 = head(six)
				expect(#h6.icons == 6 and h6.icons[1].number == 2 and h6.more == nil, "six kinds: " .. serpent.line(h6))
				local wide = {}
				for i = 1, 20 do for _ = 1, 3 do wide[#wide + 1] = kinds[i] end end
				local hw = head(wide)
				expect(#hw.icons == 6 and hw.more and hw.more[2] == 14 and hw.buttons == 3 and hw.children == h6.children + 1,
					"20 kinds: " .. #hw.icons .. " icons, " .. serpent.line(hw.more) .. ", " .. hw.children .. " elements")
				local tip = hw.more_tooltip or {}
				local lines, more = 0, nil
				for _, part in ipairs(tip) do
					if type(part) == "table" and part[1] == "fork-me-iface-terminal.machine-count" then lines = lines + 1 end
					if type(part) == "table" and part[1] == "fork-me-iface-terminal.machines-more" then more = part[2] end
				end
				expect(lines == 8 and more == 6 and #tip <= 20, "the tooltip of the rest: " .. lines .. " kinds, " .. tostring(more)
					.. " more, " .. #tip .. " parts")
			else
				expect(false, "the game has only " .. #kinds .. " kinds of machines and chests")
			end
		else
			expect(false, "no build_head: the head row is not grouped (issue #746)")
		end

		--- the window's click: a pattern into the hand and back; a provider of no network is refused
		local inv = game.create_inventory(4)
		local hand, back = inv[1], game.create_inventory(10)
		local why = remote.call(IT, "click", it, p1.unit_number, 1, hand, back, false)
		expect(not why and hand.valid_for_read and hand.name == "me-encoded-pattern" and list{ filter = "me-molecular-assembler" }.entries[1].filled == 1,
			"taken into the hand: " .. tostring(why))
		why = remote.call(IT, "click", it, p1.unit_number, 1, hand, back, false)
		expect(not why and not hand.valid_for_read and list{ filter = "me-molecular-assembler" }.entries[1].filled == 2, "put back: " .. tostring(why))
		why = remote.call(IT, "click", it, p1.unit_number, 2, hand, back, true)
		expect(not why and back.get_item_count("me-encoded-pattern") == 1, "shift: into the inventory: " .. tostring(why))
		expect(remote.call(IT, "click", it, lone.unit_number, 1, hand, back, false) == "not-in-network", "a provider of no network")

		--- shift + click in the pane: into the first free slot of the list as filtered
		local stack = back.find_item_stack("me-encoded-pattern")
		expect(remote.call(IT, "shift_in", it, stack, { filter = "iron-chest" }) == "no-free-slot", "the chest's provider is full")
		expect(remote.call(IT, "shift_in", it, stack, {}) == nil and back.get_item_count("me-encoded-pattern") == 0
			and list().entries[1].filled == 1, "into the first provider listed: " .. serpent.line(list().entries[1]))

		--- issue #858: the item filter. Now p1 makes iron-gear-wheel (slot 1), p3 ("Smelter row", no machine) copper-cable
		--- (slot 1, by the shift + click above), i1 has the row iron-plate. More patterns: p1 pipe-to-ground (a name that
		--- begins with p2's pipe), p3 an iron gear wheel of another quality (where the game has qualities) and steam.
		local q = (script.feature_flags.quality and prototypes.quality["uncommon"]) and "@uncommon" or ""
		expect(pattern(p1, "pipe-to-ground") and pattern(p3, "iron-gear-wheel" .. q) and pattern(p3, "fluid/steam"),
			"the patterns of the item filter")
		expect(remote.call(IT, "item_key", "iron-gear-wheel@rare") == "iron-gear-wheel"
			and remote.call(IT, "item_key", "fluid/steam@500") == "fluid/steam" and remote.call(IT, "item_key", nil) == nil
			and remote.call(IT, "item_key", "") == nil, "the item filter's key: every quality and temperature")
		--- by the item's name, every quality; exact (pipe is not pipe-to-ground); a fluid at any temperature; an interface's row
		expect(units(list{ item = "iron-gear-wheel" }) == u(p3, p1), "item filter gear: " .. units(list{ item = "iron-gear-wheel" }))
		expect(units(list{ item = "iron-gear-wheel@rare" }) == u(p3, p1), "item filter of another quality")
		expect(units(list{ item = "pipe" }) == u(p2), "item filter pipe is exact: " .. units(list{ item = "pipe" }))
		expect(units(list{ search = "pipe" }) == u(p2, p1), "the search pipe is not: " .. units(list{ search = "pipe" }))
		expect(units(list{ item = "fluid/steam" }) == u(p3) and units(list{ item = "fluid/steam@500" }) == u(p3),
			"item filter steam: " .. units(list{ item = "fluid/steam" }))
		expect(units(list{ item = "iron-plate" }) == u(i1), "item filter of an interface's row: " .. units(list{ item = "iron-plate" }))
		expect(#list{ item = "stone" }.entries == 0, "an item no pattern makes (an input is not an output)")
		--- with the other filters and the search
		expect(units(list{ item = "iron-gear-wheel", filter = "me-molecular-assembler" }) == u(p1), "item filter and the machine")
		expect(#list{ item = "iron-gear-wheel", filter = "@interfaces" }.entries == 0, "item filter and the interfaces alone")
		expect(units(list{ item = "iron-plate", filter = "@interfaces" }) == u(i1), "an interface's row and the interfaces alone")
		expect(units(list{ item = "iron-gear-wheel", search = "smelter" }) == u(p3), "item filter and the search by a name")
		expect(units(list{ item = "iron-gear-wheel", search = "cable" }) == u(p3), "item filter and the search by a product")
		expect(units(list{ item = "iron-gear-wheel", free = true }) == u(p3, p1), "item filter and free slots")
		expect(#list{ item = "pipe", free = true }.entries == 0, "item filter and free slots: the pipe's provider is full")
		expect(#list{ search = "", filter = "", free = false, page = 1 }.entries == 7, "the settings of a save from before: no item filter")
		--- the setting of a player: the picker's choice (any quality, a fluid's temperature left out), cleared
		local ui_index = 9858
		expect(remote.call(IT, "pick_item", ui_index, { kind = "item", name = "iron-gear-wheel", quality = "rare" }) == "iron-gear-wheel"
			and remote.call(IT, "ui_of", ui_index).item == "iron-gear-wheel" and remote.call(IT, "ui_of", ui_index).page == 1,
			"the picker's choice: " .. serpent.line(remote.call(IT, "ui_of", ui_index)))
		expect(units(list(remote.call(IT, "ui_of", ui_index))) == u(p3, p1), "the player's list by the item filter")
		expect(remote.call(IT, "pick_item", ui_index, { kind = "fluid", name = "steam", temperature = 500 }) == "fluid/steam",
			"a fluid's choice")
		expect(remote.call(IT, "pick_item", ui_index, { kind = "item", name = "no-such-item" }) == nil
			and remote.call(IT, "set_item", ui_index, nil) == nil and remote.call(IT, "ui_of", ui_index).item == nil, "cleared")
		--- the slot of the filter row: empty, or the item and the clear button
		local slot0, slot1, slotf = remote.call(IT, "item_slot", nil), remote.call(IT, "item_slot", "iron-gear-wheel"),
			remote.call(IT, "item_slot", "fluid/steam")
		expect(#slot0 == 1 and slot0[1].act == "it_item" and slot0[1].key == "" and slot0[1].sprite == nil, "the empty slot: " .. serpent.line(slot0))
		expect(#slot1 == 2 and slot1[1].sprite == "item/iron-gear-wheel" and slot1[1].key == "iron-gear-wheel"
			and slot1[2].act == "it_item_clear", "the item's slot: " .. serpent.line(slot1))
		expect(slotf[1] and slotf[1].sprite == "fluid/steam", "the fluid's slot: " .. serpent.line(slotf))
		--- the highlight: the matching slots lit, in the colour of their status; none without a filter or a search
		local function lit(built)
			local out = {}
			for i, e in ipairs(built) do
				local l = {}
				for slot, b in ipairs(e.slots or {}) do if b.highlight then l[#l + 1] = slot end end
				out[i] = table.concat(l, "+")
			end
			return table.concat(out, ",")
		end
		local plain_page = remote.call(IT, "build_page", it, {}, 1) or {}
		expect(lit(plain_page) == ",,,,,", "nothing lit without a filter: " .. lit(plain_page))
		local gear = remote.call(IT, "build_page", it, { item = "iron-gear-wheel" }, 1) or {}
		expect(lit(gear) == "2,1", "the gear wheels lit: " .. lit(gear))
		local lit_style = { slot_button = "slot_button", red_slot_button = "red_slot", yellow_slot_button = "yellow_slot" }
		local plain3 = plain_page[1] and plain_page[1].slots or {}
		local g2 = gear[1] and gear[1].slots and gear[1].slots[2]
		expect(g2 and plain3[2] and g2.style == lit_style[plain3[2].style] and gear[1].slots[1].style == plain3[1].style,
			"a lit slot keeps its status: " .. serpent.line(g2) .. " was " .. serpent.line(plain3[2]))
		local piped = remote.call(IT, "build_page", it, { search = "pipe" }, 1) or {}
		expect(lit(piped) == "1,2", "the search lights its products (pipe and pipe-to-ground): " .. lit(piped))
		local exact = remote.call(IT, "build_page", it, { item = "pipe", search = "pipe" }, 1) or {}
		expect(lit(exact) == "1", "the item filter and the search together: " .. lit(exact))
		local translated = remote.call(IT, "build_page", it, { search = "Zahnrad" }, 1, nil, { ["item/iron-gear-wheel"] = "zahnrad" }) or {}
		expect(lit(translated) == "2,1", "lit by a translated name: " .. lit(translated))
		local row = remote.call(IT, "build_page", it, { item = "iron-plate" }, 1) or {}
		expect(row[1] and row[1].slots and row[1].slots[1] and row[1].slots[1].highlight == true, "an interface's row lit: " .. serpent.line(row[1]))
		local rows = remote.call(IT, "build_page", it, { filter = "@interfaces" }, 1) or {}
		expect(rows[1] and rows[1].slots and rows[1].slots[1].highlight == false, "an interface's row without a filter")
		local view = remote.call(IT, "entry_view", it, { item = "iron-gear-wheel" }, 1)
		expect(view and view.slots[2] and view.slots[2].match == true and view.slots[1].match == nil and view.slots[3].match == nil,
			"the entry's data marks the slot: " .. serpent.line(view and view.slots))
		local view0 = remote.call(IT, "entry_view", it, {}, 1)
		expect(view0 and view0.slots[2] and view0.slots[2].match == nil, "and none without a filter")
		--- shift + click follows the item filter: the pipe's provider is full
		local spare = game.create_inventory(2)
		spare.insert{ name = "me-blank-pattern", count = 1 }
		remote.call(PT, "encode_def", spare, nil, { kind = "processing", inputs = { { key = "stone", amount = 1 } },
			outputs = { { key = "pipe", amount = 1 } } })
		local spare_stack = spare.find_item_stack("me-encoded-pattern")
		expect(spare_stack and remote.call(IT, "shift_in", it, spare_stack, { item = "pipe" }) == "no-free-slot",
			"shift + click by the item filter")
		spare.destroy()

		--- the names next to a provider follow the world (its rescan)
		chest.destroy{ raise_destroy = true }
		remote.call(AC, "provider_info", p2)
		local after = list()
		expect(serpent.line(after.machines) == serpent.line({ "me-molecular-assembler" }) and #list{ filter = "iron-chest" }.entries == 0,
			"the chest is gone: " .. serpent.line(after.machines))

		--- the terminal is a member: its screen is lit, the controller draws its power
		local screen = remote.call(NET, "screen", it)
		expect(screen and screen.on == true and screen.variation == 2, "the screen: " .. serpent.line(screen))
		local found
		for _, row in ipairs(remote.call(GUI, "controller_data", find("me-network-controller", 7, 0)).power_rows or {}) do
			if row.key == "interface-terminal" then found = row end
		end
		expect(found and found.n == 1 and found.w == power_setting_w("terminal", 8000), "its power: " .. serpent.line(found))
		expect(remote.call(GUI, "has_window", it), "it opens a window")

		inv.destroy()
		back.destroy()
		me_report("IFACETERM", "ME Interface Terminal", problems,
			"7 blocks in order, machine filter, free slots, search by product, translated name, interface row and name, item filter (quality, fluid, exact, interface row, with the other filters, picker choice, slot), highlight, pages, a page built, take and put, shift in, rename, tag, clone, paste, neighbours, screen, power")
	end

	function T.running(check) check(storage.ifaceterm336 and storage.ifaceterm336.done, "ME Interface Terminal") end

	return T
end
