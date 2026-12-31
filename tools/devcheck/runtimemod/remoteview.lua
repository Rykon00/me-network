--- Runtime test of me-network issues #176 and #177: ME windows in remote view (a space platform). The harness has no
--- player and cannot make one in the remote controller (defines.controllers.remote), so a table standing for a
--- LuaPlayer is made by the mod's remote interface (gregtorio-me-gui stand_in): in remote view get_main_inventory()
--- returns nil, the hand holds nothing, the character (when there is one) has the inventory. Tested: the helper for the
--- player's inventory (a normal player, remote view with and without a character), that the hand-over buffer is not used in
--- remote view, that a cell taken out of a drive or the workbench and an item taken out of the terminal go into the
--- character's inventory (and stay in the block without an inventory or when it is full, with their own reasons), and
--- that give_back never spills from remote view (the items are parked and returned when there is an inventory), while it
--- spills outside remote view as before. The remote controller itself is tested in game.
--- Issue #950 (reach, paid): a real character next to the block, far away, on another surface, and with a wireless terminal.
--- Loaded by control.lua: require("remoteview")(H) returns { setup, tick, running }.

local NET, GUI, TERM, WB = "gregtorio-me-network", "gregtorio-me-gui", "gregtorio-me-terminal", "gregtorio-me-workbench"
local BX, BY = 10, -340
local START = 130
--- a full inventory of iron plates (100 a stack in the base game, 200 with Krastorio 2: issue #591)
local function plates() return prototypes.item["iron-plate"].stack_size end

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	function T.setup(s)
		local fails = {}
		local what = "remote view"
		power(s, fails, what, BX, BY)
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, {}, "16k")
		local term = me_place(s, fails, what, "me-terminal", BX + 12.5, BY - 2.5)
		local bench = me_place(s, fails, what, "me-cell-workbench", BX + 16.5, BY + 4.5)   -- no cable: it needs no network
		--- issue #179: the other take-out paths (their records need no network)
		local provider = me_place(s, fails, what, "me-pattern-provider", BX + 20.5, BY + 4.5)
		local bus = me_place(s, fails, what, "me-import-bus", BX + 22.5, BY + 4.5)
		local pterm = me_place(s, fails, what, "me-pattern-terminal", BX + 24.5, BY + 4.5)
		--- issue #950: an access point for the wireless terminal, a conversion monitor
		local ap = me_place(s, fails, what, "me-wireless-access-point", BX + 14.5, BY - 2.5)
		local monitor = me_place(s, fails, what, "me-conversion-monitor", BX + 16.5, BY - 2.5)
		H.me_connect(fails, what, { ctrl, drive, term, ap, monitor })
		storage.remoteview_scene = { term = term, drive = drive, bench = bench, provider = provider, bus = bus, pterm = pterm,
			ap = ap, monitor = monitor }
		return fails
	end

	local function ground_items(surface, around)
		return #surface.find_entities_filtered{ name = "item-on-ground", position = around, radius = 30 }
	end

	--------------------------------------------------------------------------------
	--- issue #950: the character's inventory from remote view only when the character reaches the block, or through the wireless
	--- terminal. The stand-in's character is a real one, so the reach is the game's own.
	--------------------------------------------------------------------------------

	local function reach(sc, expect)
		local WL, PT, MON = "gregtorio-me-wireless", "gregtorio-me-pattern-terminal", "gregtorio-me-monitor"
		local g = function(fn, ...) return remote.call(GUI, fn, ...) end
		local s = game.surfaces[1]
		local drive, term, ap = sc.drive, sc.term, sc.ap
		if not (ap and ap.valid and sc.monitor and sc.monitor.valid) then return expect(false, "no access point or monitor") end
		local other = game.create_surface("me-remoteview-950", { width = 64, height = 64 })
		other.request_to_generate_chunks({ 0, 0 }, 1)
		other.force_generate_chunk_requests()
		local tp = term.position
		local CELL = "me-1k-storage-cell"
		local function body(surface, x, y)
			local e = surface.create_entity{ name = "character", position = { x, y }, force = "player" }
			expect(e ~= nil, "no character")
			return e, e and e.get_main_inventory()
		end
		local near, near_inv = body(s, tp.x + 1, tp.y - 3)
		local far, far_inv = body(s, tp.x + 25, tp.y)
		local away, away_inv = body(other, 0, 0)
		if not (near and far and away) then return end
		local function cells() local n = 0 for _ in pairs(remote.call(NET, "drive", drive)) do n = n + 1 end return n end
		local function plates_in() return remote.call(NET, "count", term, "iron-plate") end
		local function cell_slot() return (next(remote.call(NET, "drive", drive))) end
		local function last_text(who)
			local t = g("stand_in_texts", who)
			t = t[#t]
			return type(t) == "table" and t[1] or t
		end
		local function player(who, e) g("stand_in", who, { remote = true, body = e, index = 9950, gui = true }) end
		remote.call(NET, "insert", term, "iron-plate", 500)

		--- in reach: a take, a stack from the pane, a cell out of the drive all move
		player("near", near)
		local ok, how = g("stand_in_access", "near", term)
		expect(ok == true and how == "reach", "next to the block: " .. tostring(ok) .. "/" .. tostring(how))
		g("stand_in_open_entity", "near", term)
		local net_before = plates_in()
		expect(g("stand_in_slot_click", "near", "term_take", "key", "iron-plate", "left") ~= false, "no iron plate in the terminal's grid")
		local got = near_inv.get_item_count("iron-plate")
		expect(got > 0 and plates_in() == net_before - got, "a take next to the block: " .. got)
		g("stand_in_pane_click", "near", near_inv, 1)
		expect(near_inv.get_item_count("iron-plate") == 0 and plates_in() == net_before, "a pane click next to the block")
		local open, help, shown = g("stand_in_refresh", "near")
		expect(open and help == "fork-me-gui.remote-help" and shown, "the pane next to the block: " .. tostring(help))
		g("stand_in_close_window", "near", false)
		--- a block out of reach, opened from a terminal in reach (tag `via`): the terminal counts
		local pterm = sc.pterm.unit_number
		expect(g("stand_in_open_window", "near", "pattern-terminal", pterm).pane_help == "fork-me-gui.remote-too-far", "a block 15 tiles away")
		g("stand_in_close_window", "near", false)
		local view = g("stand_in_open_window", "near", "pattern-terminal", pterm, term.unit_number)
		expect(view.pane_help == "fork-me-gui.remote-help" and view.inventory_bound, "opened through a terminal in reach: " .. tostring(view.pane_help))
		g("stand_in_close_window", "near", false)

		--- far away on the same surface and on another surface: every window opens, nothing moves, the text says why
		for _, c in ipairs({ { "far", far, far_inv }, { "away", away, away_inv } }) do
			local who, e, inv = c[1], c[2], c[3]
			player(who, e)
			ok, how = g("stand_in_access", who, term)
			expect(ok == false and how == "too-far", who .. ": access " .. tostring(ok) .. "/" .. tostring(how))
			inv.insert{ name = "copper-plate", count = 7 }
			g("stand_in_open_entity", who, term)
			local hint
			open, help, shown, hint = g("stand_in_refresh", who)
			expect(open and help == "fork-me-gui.remote-too-far" and not shown, who .. ": the terminal's pane: " .. tostring(open) .. "/"
				.. tostring(help) .. "/" .. tostring(shown))
			--- issue #951: no line about shift + click on an inventory that is not there
			expect(hint == nil, who .. ": the terminal's pane names an inventory: " .. tostring(hint))
			for _, b in ipairs({ { "left", false }, { "right", false }, { "left", true }, { "right", true } }) do
				g("stand_in_slot_click", who, "term_take", "key", "iron-plate", b[1], b[2])
			end
			expect(plates_in() == net_before and inv.get_item_count() == 7, who .. ": a take moved items")
			expect(last_text(who) == "fork-me-net.error-too-far", who .. ": the text " .. tostring(last_text(who)))
			g("stand_in_pane_click", who, inv, 1)
			expect(inv.get_item_count("copper-plate") == 7 and remote.call(NET, "count", term, "copper-plate") == 0, who .. ": a pane click moved items")
			expect(last_text(who) == "fork-me-net.error-too-far", who .. ": the pane's text " .. tostring(last_text(who)))
			g("stand_in_close_window", who, false)
			--- the drive: no roboport here, so a click has no other way (with robots it is theirs: cellrobots.lua)
			local n = cells()
			g("stand_in_open_entity", who, drive)
			open, help, shown = g("stand_in_refresh", who)
			expect(open and help == "fork-me-gui.remote-too-far-cells" and not shown, who .. ": the drive's pane: " .. tostring(help))
			g("stand_in_close_window", who, false)
			local cur, hinv, rv = g("stand_in_hand", who, drive)
			expect(remote.call(NET, "drive_click", cur, hinv, drive, cell_slot(), rv) == "no-inventory" and cells() == n
				and inv.get_item_count() == 7, who .. ": a cell left the drive")
			--- the conversion monitor's Take and the workbench's Disassemble hand over to the player, not through the hand
			remote.call(MON, "set", sc.monitor, "iron-plate", true, nil, true)
			g("stand_in_open_entity", who, sc.monitor)
			expect(g("stand_in_act", who, "mon_take") ~= false, who .. ": no Take button")
			expect(plates_in() == net_before and inv.get_item_count() == 7 and last_text(who) == "fork-me-net.error-too-far",
				who .. ": the monitor's Take: " .. tostring(last_text(who)))
			g("stand_in_close_window", who, false)
			local tmp = game.create_inventory(1)
			tmp[1].set_stack{ name = CELL, count = 1 }
			remote.call(WB, "cell_click", sc.bench, tmp[1], nil, false)
			g("stand_in_open_entity", who, sc.bench)
			expect(g("stand_in_act", who, "wb_disassemble") ~= false, who .. ": no Disassemble button")
			local info = remote.call(WB, "info", sc.bench)
			expect(info and info.cell ~= nil and inv.get_item_count() == 7 and g("stand_in_parked", who) == 0, who .. ": the cell was taken apart")
			g("stand_in_close_window", who, false)
			remote.call(WB, "cell_click", sc.bench, tmp[1], nil, false)
			remote.call(WB, "cell_click", sc.bench, nil, tmp, true)
			--- the pattern terminal: Clear with a full blank slot would hand a blank over
			local slots = remote.call(PT, "inventory", sc.pterm)
			tmp.clear()
			local two = game.create_inventory(2)
			two[1].set_stack{ name = "me-blank-pattern", count = 1 }
			remote.call(PT, "encode_def", two, nil, { kind = "processing", inputs = { { key = "stone", amount = 2 } },
				outputs = { { key = "stone-brick", amount = 1 } } })
			slots[1].set_stack{ name = "me-blank-pattern", count = prototypes.item["me-blank-pattern"].stack_size }
			slots[2].transfer_stack(two[2])
			g("stand_in_open_entity", who, sc.pterm)
			expect(g("stand_in_act", who, "pat_clear") ~= false, who .. ": no Clear button")
			expect(slots[2].valid_for_read and slots[2].name == "me-encoded-pattern" and inv.get_item_count() == 7
				and last_text(who) == "fork-me-net.error-too-far", who .. ": Clear: " .. tostring(last_text(who)))
			g("stand_in_close_window", who, false)
			slots[1].clear()
			slots[2].clear()
			two.destroy()
			tmp.destroy()
			--- what is the player's already comes back wherever the character is (issue #177)
			local back = game.create_inventory(1)
			back[1].set_stack{ name = "coal", count = 3 }
			g("stand_in_give_back", who, back[1], term)
			expect(inv.get_item_count("coal") == 3 and g("stand_in_parked", who) == 0, who .. ": give back")
			inv.insert{ name = "stone", count = 100000 }
			back[1].set_stack{ name = "coal", count = 50 }
			inv.remove{ name = "coal", count = 3 }
			inv.insert{ name = "stone", count = 100000 }
			g("stand_in_give_back", who, back[1], term)
			expect(g("stand_in_parked", who) == 50, who .. ": parked " .. g("stand_in_parked", who))
			inv.clear()
			expect(g("stand_in_return_parked", who) == 0 and inv.get_item_count("coal") == 50, who .. ": the parked items came back")
			inv.clear()
			back.destroy()
		end

		--- far away with a wireless terminal: linked and charged it moves items and pays, empty it does not, on another surface never
		player("far", far)
		far_inv.insert{ name = "me-wireless-terminal", count = 1 }
		local wt = far_inv.find_item_stack("me-wireless-terminal")
		expect(select(2, g("stand_in_access", "far", term)) == "too-far", "an unlinked terminal gives access")
		remote.call(WL, "link_item", wt, ap)
		expect(select(2, g("stand_in_access", "far", term)) == "too-far", "a terminal without energy gives access")
		remote.call(WL, "set_item_energy", wt, 1e8)
		expect(select(2, g("stand_in_access", "far", term)) == "wireless", "a linked and charged terminal in range: "
			.. tostring(select(2, g("stand_in_access", "far", term))))
		expect(select(2, g("stand_in_access", "far", sc.bench)) == "too-far", "a block outside the network through the terminal")
		g("stand_in_open_entity", "far", term)
		g("stand_in_slot_click", "far", "term_take", "key", "iron-plate", "left")
		got = far_inv.get_item_count("iron-plate")
		expect(got > 0 and plates_in() == net_before - got, "a take through the wireless terminal: " .. got)
		open, help, shown = g("stand_in_refresh", "far")
		expect(open and help == "fork-me-gui.remote-help-wireless" and shown, "the pane through the wireless terminal: " .. tostring(help))
		storage.remoteview_950 = { got = got, before = net_before, bodies = { near, far, away }, surface = other, tick = game.tick,
			energy = remote.call(WL, "item_data", wt).energy }

		--- the other surface with the same terminal
		player("away", away)
		away_inv.insert{ name = "me-wireless-terminal", count = 1 }
		local wt2 = away_inv.find_item_stack("me-wireless-terminal")
		remote.call(WL, "link_item", wt2, ap)
		remote.call(WL, "set_item_energy", wt2, 1e8)
		expect(select(2, g("stand_in_access", "away", term)) == "too-far", "a wireless terminal on another surface")
	end

	--- a second later: the open window has paid from the terminal; then the terminal is empty: the window stays, the inventory goes
	local function paid(sc, st, expect)
		local WL = "gregtorio-me-wireless"
		local g = function(fn, ...) return remote.call(GUI, fn, ...) end
		local far_inv = st.bodies[2].get_main_inventory()
		local wt = far_inv.find_item_stack("me-wireless-terminal")
		g("stand_in_refresh", "far")
		local left = remote.call(WL, "item_data", wt).energy
		local use = st.energy - left
		local least = remote.call(WL, "use_rate", "item", 0, 1) * (game.tick - st.tick) / 60
		expect(use >= least * 0.99 and use <= 2.01 * least, "the energy paid: " .. use .. " J, at least " .. least)
		remote.call(WL, "set_item_energy", wt, 0)
		local before = remote.call(NET, "count", sc.term, "iron-plate")
		g("stand_in_slot_click", "far", "term_take", "key", "iron-plate", "left")
		expect(remote.call(NET, "count", sc.term, "iron-plate") == before and far_inv.get_item_count("iron-plate") == st.got,
			"a take with an empty wireless terminal")
		local open, help, shown, hint = g("stand_in_refresh", "far")
		expect(open and help == "fork-me-gui.remote-too-far" and not shown and hint == nil, "the pane with an empty terminal: "
			.. tostring(open) .. "/" .. tostring(help) .. "/" .. tostring(hint))
		remote.call(WL, "set_item_energy", wt, 1e8)
		open, help, shown, hint = g("stand_in_refresh", "far")
		expect(open and help == "fork-me-gui.remote-help-wireless" and shown and hint == "fork-me-gui.store-help",
			"the pane with the terminal charged again: " .. tostring(help) .. "/" .. tostring(hint))
		g("stand_in_close_window", "far", false)
		for _, who in ipairs({ "near", "far", "away" }) do g("stand_in_forget", who) end
		for _, e in ipairs(st.bodies) do e.destroy() end
		game.delete_surface(st.surface)
	end

	function T.tick()
		local st = storage.remoteview
		if st and st.wait and game.tick >= st.wait then             -- (issue #950: a second after the rest)
			st.wait, st.done = nil, true
			local ok, err = pcall(paid, storage.remoteview_scene, storage.remoteview_950,
				function(good, text) if not good then st.problems[#st.problems + 1] = text end end)
			if not ok then st.problems[#st.problems + 1] = tostring(err) end
			return me_report("REMOTEVIEW", "ME windows in remote view", st.problems,
				"the helper, the pane's flags, a cell and an item out into the character's inventory or kept, no spill, parked and returned; "
				.. "issue #950: in reach, far away, another surface, through the wireless terminal, its energy")
		end
		if st or game.tick < START then return end
		st = { problems = {} }
		storage.remoteview = st
		local problems = st.problems
		local function expect(ok, text) if not ok then problems[#problems + 1] = text end end
		local sc = storage.remoteview_scene
		local drive, term, bench = sc and sc.drive, sc and sc.term, sc and sc.bench
		if not (drive and drive.valid and term and term.valid and bench and bench.valid) then
			expect(false, "the scene was not built")
			st.done = true
			return me_report("REMOTEVIEW", "ME windows in remote view", problems)
		end
		local g = function(fn, ...) return remote.call(GUI, fn, ...) end
		local surface = game.surfaces[1]
		local main, char = game.create_inventory(10), game.create_inventory(10)

		--- the helper: a normal player, remote view with a character, remote view without one
		g("stand_in", "normal", { main = main, character = char, index = 9001 })
		g("stand_in", "remote", { remote = true, character = char, index = 9002 })
		g("stand_in", "none", { remote = true, index = 9003 })
		expect(g("stand_in_inventory", "normal") == main, "a normal player: their main inventory")
		expect(g("stand_in_inventory", "remote", term) == char, "remote view with a character: the character's inventory")
		expect(g("stand_in_inventory", "none", term) == nil, "remote view without a character: nil")
		local c, inv, remote_view = g("stand_in_hand", "remote", term)
		expect(c == nil and inv == char and remote_view == true, "the hand in remote view: no cursor, the character's inventory, remote")
		c, inv, remote_view = g("stand_in_hand", "none", term)
		expect(c == nil and inv == nil and remote_view == true, "the hand in remote view without a character")
		--- issue #542: the pane's inventory element leaves the hand to the mod in remote view (a click sends the stack)
		expect(g("pane_flags", false).handle_cursor_transfer == true and g("pane_flags", true).handle_cursor_transfer == false,
			"the game handles the hand outside remote view only")

		--- a cell out of the drive (issue #177): no inventory -> it stays; a full inventory -> it stays; else it arrives
		local function cells() local n = 0 for _ in pairs(remote.call(NET, "drive", drive)) do n = n + 1 end return n end
		local before = cells()
		local why, out = remote.call(NET, "drive_click", nil, nil, drive, 2, true)
		expect(why == "no-inventory" and out == nil and cells() == before, "no inventory: " .. tostring(why) .. ", cells " .. cells())
		char.insert{ name = "iron-plate", count = plates() * #char }
		why, out = remote.call(NET, "drive_click", nil, char, drive, 2, true)
		expect(why == "inventory-full" and cells() == before, "full inventory: " .. tostring(why) .. ", cells " .. cells())
		char.clear()
		why, out = remote.call(NET, "drive_click", nil, char, drive, 2, true)
		expect(why == nil and out == "out" and cells() == before - 1 and char.get_item_count("me-16k-storage-cell") == 1,
			"the cell into the character's inventory: " .. tostring(why) .. "/" .. tostring(out) .. ", cells " .. cells())

		--- the workbench's cell slot (block_click, the window's click): the same
		local hand = game.create_inventory(1)
		hand[1].set_stack{ name = "me-1k-storage-cell", count = 1 }
		remote.call(WB, "cell_click", bench, hand[1], char, false)
		local function bench_cell() local i = remote.call(WB, "info", bench) return i and i.cell end
		expect(bench_cell() ~= nil, "a cell in the workbench")
		why, out = g("block_click", bench, 1, nil, nil, true)
		expect(why == "no-inventory" and bench_cell() ~= nil, "workbench without an inventory: " .. tostring(why))
		why, out = g("block_click", bench, 1, nil, char, true)
		expect(why == nil and out == "out" and bench_cell() == nil and char.get_item_count("me-1k-storage-cell") == 1,
			"workbench cell into the inventory: " .. tostring(why) .. "/" .. tostring(out))

		--- issue #179: every other take-out path refuses without an inventory and keeps the item, and takes into one
		local AC, IO, PT = "gregtorio-me-autocraft", "gregtorio-me-io", "gregtorio-me-pattern-terminal"
		--- the workbench's card slot: the cell back in, a Fuzzy Card into its first card slot
		local cell = char.find_item_stack("me-1k-storage-cell")
		if cell then hand[1].transfer_stack(cell) end
		remote.call(WB, "cell_click", bench, hand[1], char, false)
		hand[1].set_stack{ name = "me-fuzzy-card", count = 1 }
		expect(remote.call(WB, "card_click", bench, 1, hand[1], char, false) == nil and not hand[1].valid_for_read, "a card into the workbench")
		why = g("block_click", bench, 2, nil, nil, true)
		expect(why == "no-inventory" and remote.call(WB, "inventories", bench).cards[1].valid_for_read, "workbench card without an inventory: " .. tostring(why))
		why, out = g("block_click", bench, 2, nil, char, true)
		expect(why == nil and out == "out" and char.get_item_count("me-fuzzy-card") == 1, "workbench card into the inventory: " .. tostring(why))
		--- the provider's pattern slot
		local provider, bus, pterm = sc.provider, sc.bus, sc.pterm
		if provider and provider.valid and bus and bus.valid and pterm and pterm.valid then
			local tmp = game.create_inventory(2)
			tmp.insert{ name = "me-blank-pattern", count = 1 }
			local ew, ewhy = remote.call(PT, "encode_def", tmp, nil, { kind = "processing", inputs = { { key = "stone", amount = 2 } },
				outputs = { { key = "stone-brick", amount = 1 } } })
			local enc = tmp.find_item_stack("me-encoded-pattern")
			local ins, iwhy = remote.call(AC, "insert_pattern", provider, enc)
			expect(ins == 1, "a pattern into the provider: encode " .. tostring(ew) .. "/" .. tostring(ewhy) .. ", insert " .. tostring(ins) .. "/" .. tostring(iwhy))
			why = remote.call(AC, "provider_click", nil, nil, provider, 1, true)
			expect(why == "no-inventory" and remote.call(AC, "provider_info", provider).slots[1] ~= nil, "provider without an inventory: " .. tostring(why))
			why, out = remote.call(AC, "provider_click", nil, char, provider, 1, true)
			expect(why == nil and out == "out" and char.get_item_count("me-encoded-pattern") == 1, "provider pattern into the inventory: " .. tostring(why))
			--- the import bus's card slot
			hand[1].set_stack{ name = "me-acceleration-card", count = 1 }
			expect(remote.call(IO, "bus_card_click", bus, 1, hand[1], char, false) == nil, "a card into the bus")
			why = remote.call(IO, "bus_card_click", bus, 1, nil, nil, true)
			expect(why == "no-inventory" and remote.call(IO, "bus_inventory", bus)[1].valid_for_read, "bus card without an inventory: " .. tostring(why))
			why, out = remote.call(IO, "bus_card_click", bus, 1, nil, char, true)
			expect(why == nil and out == "out" and char.get_item_count("me-acceleration-card") == 1, "bus card into the inventory: " .. tostring(why))
			--- the pattern terminal's output slot
			local pat = char.find_item_stack("me-encoded-pattern")
			if pat then hand[1].transfer_stack(pat) else hand[1].clear() end
			expect(hand[1].valid_for_read and remote.call(PT, "click", pterm, 2, hand[1], char, false) == nil and not hand[1].valid_for_read,
				"a pattern into the output slot")
			why = remote.call(PT, "click", pterm, 2, nil, nil, true)
			expect(why == "no-inventory" and remote.call(PT, "inventory", pterm)[2].valid_for_read, "pattern terminal without an inventory: " .. tostring(why))
			why, out = remote.call(PT, "click", pterm, 2, nil, char, true)
			expect(why == nil and out == "out" and char.get_item_count("me-encoded-pattern") == 1, "pattern terminal into the inventory: " .. tostring(why))
			tmp.destroy()
		else
			expect(false, "the provider, the bus or the pattern terminal was not built")
		end
		char.clear()
		hand.destroy()

		--- the terminal's take buttons: remote view takes into the inventory (a stack, or one item), never the hand
		local before_plates = remote.call(NET, "count", term, "iron-plate")
		local size = prototypes.item["iron-plate"].stack_size
		local feed = game.create_inventory(4)
		feed.insert{ name = "iron-plate", count = 2 * size + 10 }
		remote.call(GUI, "inventory_click", nil, feed, 1, "control", term)
		expect(remote.call(NET, "count", term, "iron-plate") == before_plates + 2 * size + 10, "plates fed to the network")
		local n, tw = remote.call(TERM, "take", nil, nil, term, "iron-plate", "inventory-one")
		expect(n == nil and tw == "no-inventory", "terminal take without an inventory: " .. tostring(n) .. "/" .. tostring(tw))
		n = remote.call(TERM, "take", nil, char, term, "iron-plate", "inventory-one")
		expect(n == 1 and char.get_item_count("iron-plate") == 1, "terminal take one: " .. tostring(n))
		n = remote.call(TERM, "take", nil, char, term, "iron-plate", "inventory")
		expect(n == size and char.get_item_count("iron-plate") == size + 1, "terminal take a stack: " .. tostring(n))
		feed.destroy()
		char.clear()

		--- give_back (issue #177): from remote view never spilled; parked, and returned when there is an inventory
		local ground = ground_items(surface, { 0, 0 })
		local tmp = game.create_inventory(2)
		tmp.insert{ name = "copper-plate", count = 5 }
		g("stand_in_give_back", "none", tmp[1], term)
		expect(not tmp[1].valid_for_read and g("stand_in_parked", "none") == 5, "no inventory: parked " .. g("stand_in_parked", "none"))
		expect(ground_items(surface, { 0, 0 }) == ground, "nothing was spilled from remote view without an inventory")
		expect(#g("stand_in_texts", "none") >= 1, "the player was told that the items are kept")
		char.insert{ name = "iron-plate", count = plates() * #char }
		tmp.insert{ name = "copper-plate", count = 7 }
		g("stand_in_give_back", "remote", tmp[1], term)
		expect(not tmp[1].valid_for_read and g("stand_in_parked", "remote") == 7, "full inventory: parked " .. g("stand_in_parked", "remote"))
		expect(ground_items(surface, { 0, 0 }) == ground, "nothing was spilled from remote view with a full inventory")
		tmp.insert{ name = "copper-plate", count = 9 }          -- a part (the way the cards of a cell are given back)
		g("stand_in_give_back", "remote", tmp[1], term)
		expect(g("stand_in_parked", "remote") == 16, "parked again: " .. g("stand_in_parked", "remote"))
		--- the character gets room (a new stand-in with the same index, as the player's next window finds them)
		char.clear()
		g("stand_in", "remote", { remote = true, character = char, index = 9002 })
		local left = g("stand_in_return_parked", "remote")
		expect(left == 0 and g("stand_in_parked", "remote") == 0 and char.get_item_count("copper-plate") == 16,
			"parked items returned: " .. left .. ", " .. char.get_item_count("copper-plate"))
		g("stand_in", "none", { remote = true, character = main, index = 9003 })
		left = g("stand_in_return_parked", "none")
		expect(left == 0 and main.get_item_count("copper-plate") == 5, "parked items returned to another character: " .. left)
		--- with an inventory the item arrives there and nothing is parked
		tmp.insert{ name = "copper-plate", count = 3 }
		g("stand_in_give_back", "remote", tmp[1], term)
		expect(not tmp[1].valid_for_read and g("stand_in_parked", "remote") == 0 and char.get_item_count("copper-plate") == 19,
			"give back with an inventory: " .. char.get_item_count("copper-plate"))
		--- outside remote view it is as before: what the inventory cannot take is spilled at the character
		main.clear()
		main.insert{ name = "iron-plate", count = plates() * #main }
		tmp.insert{ name = "copper-plate", count = 2 }
		g("stand_in_give_back", "normal", tmp[1], term)
		expect(not tmp[1].valid_for_read and g("stand_in_parked", "normal") == 0 and ground_items(surface, { 0, 0 }) > ground,
			"a normal player with a full inventory: spilled")

		--- issue #179: a removed player's parked items go with the player (as the game drops a removed player's inventory)
		tmp.insert{ name = "copper-plate", count = 4 }
		g("stand_in", "gone", { remote = true, index = 9009 })
		g("stand_in_give_back", "gone", tmp[1], term)
		expect(g("stand_in_parked", "gone") == 4, "parked for a player who will be removed: " .. g("stand_in_parked", "gone"))
		g("forget_player", 9009)
		expect(g("stand_in_parked", "gone") == 0, "nothing is kept for a removed player: " .. g("stand_in_parked", "gone"))
		g("stand_in_forget", "gone")
		for _, name in ipairs{ "normal", "remote", "none" } do g("stand_in_forget", name) end
		tmp.destroy()
		main.destroy()
		char.destroy()
		local ok, err = pcall(reach, sc, expect)
		if not ok then expect(false, tostring(err)) end
		if not storage.remoteview_950 then
			st.done = true
			return me_report("REMOTEVIEW", "ME windows in remote view", problems)
		end
		st.wait = game.tick + 60
	end

	function T.running(check) check(storage.remoteview and storage.remoteview.done, "ME windows in remote view") end

	return T
end
