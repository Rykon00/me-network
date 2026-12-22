--- Runtime test of me-network issue #890: storage cells brought to and fetched from the ME Drive and the ME Chest by
--- construction robots (scripts/fork-me-cell-requests.lua), on a surface of its own ("me-cellrobots-test", concrete):
--- * K (a roboport with construction robots, a provider chest P with cells, a storage chest S, one ME network):
---     insert   a 64k cell asked for into slot 7 of drive A ends there, the network's bytes grow by it;
---     remove   an uncommon 4k cell with 500 copper plates and a partition: gone from the network at the request, in S with the
---              same tags, asked for again it is back with them in the chosen slot 5 and the network counts 500 again;
---     chest    the same with an ME Chest whose input an inserter feeds all the time: no iron plate lost or doubled;
---     cancel   an insert request while the robot carries the cell (it goes back to the storage), a removal before the pickup
---              (the cell is back in its slot with its contents);
---     by hand  the asked slot is filled by hand while the robot flies: the cell goes into the next free slot, and out of an ME
---              Chest, which has none, back into S;
---     mark     a drive with open requests is marked for deconstruction and mined by the robots: its cells end in S.
--- * L (another roboport, an ME Logistic Interface in Automatic mode and no other storage): a filled and an empty cell taken out
---   of a drive stay in the interface's storage chest, and asked for again they come back, the filled one with its contents.
--- * U (no roboport, so requests stay open): mined, killed, destroyed by a script, cloned, moved (cloned and destroyed in one
---   tick, in either order with the container), the container destroyed alone; an inserter, an import bus and a storage bus
---   beside a drive with a waiting cell; a blueprint of it; the clicks of players with and without an inventory in the windows of
---   the drive, the ME Chest and a ghost.
--- The save at tick 500 lies between the requests and their ends. Loaded by control.lua: require("cellrobots")(H) returns
--- { setup, tick, running }.

local NET, GUI, REQ, GW, LIF = "gregtorio-me-network", "gregtorio-me-gui", "me-network-cell-requests", "gregtorio-me-ghostwin",
	"gregtorio-me-logistic-interface"
local SURFACE = "me-cellrobots-test"
local BOX, PROXY = "me-cell-handover", "item-request-proxy"
local X = { K = 0, L = 250, U = 500 }
local T0, T_SAVED, T_END = 60, 620, 1380
local KEY = 9890
local function c(size) return "me-" .. size .. "-storage-cell" end

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	local function surface()
		local s = game.create_surface(SURFACE, { width = 1200, height = 160, default_enable_all_autoplace_controls = false,
			autoplace_settings = { entity = { treat_missing_as_default = false, settings = {} },
				decorative = { treat_missing_as_default = false, settings = {} } } })
		s.always_day = true
		local tiles = {}
		for _, x0 in pairs(X) do
			s.request_to_generate_chunks({ x0, 0 }, 3)
			for x = x0 - 32, x0 + 47 do for y = -32, 31 do tiles[#tiles + 1] = { name = "refined-concrete", position = { x, y } } end end
		end
		s.force_generate_chunk_requests()
		s.set_tiles(tiles)
		return s
	end

	--- the better quality of the test (Factorio without the quality mod has the normal one only)
	local function uncommon() return prototypes.quality.uncommon and "uncommon" or "normal" end

	--- a new cell of `size` into `slot` of `e`, with `count` of `item` when given
	local function cell(e, slot, size, item, count, quality)
		local inv = game.create_inventory(1)
		inv[1].set_stack{ name = c(size), count = 1, quality = quality or "normal" }
		local got, why = remote.call(NET, "insert_cell", e, inv[1], slot)
		inv.destroy()
		if got ~= slot then return "no cell in slot " .. slot .. ": " .. tostring(why) end
		if item and remote.call(NET, "store_in_drive", e, item, count) ~= count then return "the cell of slot " .. slot .. " was not filled" end
	end

	local function slots(e) return remote.call(NET, "drive", e) or {} end
	local function requests(e) return remote.call(REQ, "list", e) end
	local function parts(e) return remote.call(REQ, "parts", e) end
	local function item_count(chest, size, quality)
		return chest.get_inventory(defines.inventory.chest).get_item_count{ name = c(size), quality = quality or "normal" }
	end
	--- the first stack of `size` in an inventory, and what its tags say
	local function stack_of(inv, size)
		for i = 1, #inv do
			if inv[i].valid_for_read and inv[i].name == c(size) then return inv[i] end
		end
	end
	local function tags_of(stack) return stack and serpent.line(stack.tags, { sortkeys = true }) .. "|" .. stack.quality.name or "none" end
	--- containers and proxies around a position
	local function leftovers(s, x, y, r)
		return #s.find_entities_filtered{ name = { BOX, PROXY }, area = { { x - r, y - r }, { x + r, y + r } } }
	end
	--- the storage cells on the ground around a position: { tags }, sorted; they are taken away
	local function ground(s, x, y, r)
		local out = {}
		for _, e in pairs(s.find_entities_filtered{ name = "item-on-ground", area = { { x - r, y - r }, { x + r, y + r } } }) do
			out[#out + 1] = e.stack.name .. " " .. tags_of(e.stack)
			e.destroy()
		end
		table.sort(out)
		return out
	end

	function T.setup()
		local fails = {}
		local what = "cells by robots"
		local s = surface()
		local function at(name, x, y, extra) return me_place(s, fails, what, name, x, y, extra) end
		local function fill(e, ...)
			local why = e and cell(e, ...)
			if why then fails[#fails + 1] = what .. ": " .. why end
		end
		local function port(x0)
			power(s, fails, what, x0 - 7, 0)
			local p = at("roboport", x0, 0)
			if p then
				p.energy = p.electric_buffer_size
				p.insert{ name = "construction-robot", count = 30 }
			end
		end
		local sc = {}
		--- K
		port(0)
		sc.P = at("passive-provider-chest", 0.5, 4.5)
		sc.S = at("storage-chest", 2.5, 4.5)
		if sc.P then for _, size in ipairs({ "64k", "256k", "16k-fluid", "4k-fluid" }) do sc.P.insert{ name = c(size), count = 1 } end end
		sc.ctrl = at("me-network-controller", 5, -6)
		sc.A = at("me-drive", 8.5, -6.5)
		sc.B = at("me-drive", 10.5, -6.5)
		sc.D = at("me-drive", 12.5, -6.5)
		sc.E = at("me-drive", 14.5, -6.5)
		sc.M = at("me-drive", 6.5, 9.5)
		sc.C = at("me-chest", 8.5, 5.5)
		sc.CE = at("me-chest", 10.5, 9.5)
		sc.feed = at("steel-chest", 10.5, 5.5)
		sc.ins = at("inserter", 9.5, 5.5, { direction = defines.direction.east })
		if sc.ins and sc.ins.pickup_position.x < 9.5 then sc.ins.direction = defines.direction.west end
		if sc.feed then sc.feed.insert{ name = "iron-plate", count = 400 } end
		fill(sc.A, 1, "16k", "iron-plate", 100)
		fill(sc.B, 3, "4k", "copper-plate", 500, uncommon())
		if sc.B then remote.call(NET, "partition_from_contents", sc.B, 3) end
		fill(sc.C, 1, "1k")
		fill(sc.D, 2, "16k", "coal", 70)
		fill(sc.M, 1, "4k", "stone", 40)
		at("substation", 13, 2)
		H.me_connect(fails, what, { sc.ctrl, sc.A, sc.B, sc.D, sc.E, sc.C, sc.CE })
		--- L
		local l = X.L
		port(l)
		sc.lctrl = at("me-network-controller", l + 5, -6)
		sc.LD = at("me-drive", l + 7.5, -6.5)
		sc.lif = at("me-logistic-interface", l + 4.5, 3.5)
		fill(sc.LD, 2, "4k", "copper-plate", 300, uncommon())
		fill(sc.LD, 1, "16k")
		H.me_connect(fails, what, { sc.lctrl, sc.LD, sc.lif })
		--- U: drives with a filled 4k cell in slot 1 (100 stone; an empty 1k in slot 2), and the neighbours of W
		local u = X.U
		for i, k in ipairs({ "mined", "died", "gone", "copied", "moved1", "moved2", "boxed", "saved", "W", "G" }) do
			local e = at("me-drive", u + 4 * i - 24.5, 0.5)
			sc[k] = e
			fill(e, 1, "4k", "stone", 100 + i, uncommon())
			fill(e, 2, "1k")
		end
		sc.GC = at("me-chest", u - 20.5, 10.5)
		fill(sc.GC, 1, "4k", "stone", 5)
		sc.uchest = at("me-chest", u - 16.5, 10.5)
		fill(sc.uchest, 1, "4k", "stone", 7)
		if sc.uchest then sc.uchest.insert{ name = "coal", count = 3 } end
		power(s, fails, what, u - 10, 10)
		local w = sc.W and sc.W.position
		if w then
			sc.wctrl = at("me-network-controller", w.x + 5.5, w.y + 5.5)
			sc.wins = at("inserter", w.x, w.y + 1, { direction = defines.direction.north })
			if sc.wins and sc.wins.pickup_position.y > w.y + 1 then sc.wins.direction = defines.direction.south end
			sc.wchest = at("steel-chest", w.x, w.y + 2)
			sc.wimp = at("me-import-bus", w.x, w.y - 1, { direction = defines.direction.south })
			sc.wsb = at("me-storage-bus", w.x + 1, w.y, { direction = defines.direction.west })
			at("substation", w.x + 3, w.y - 4)
			at("electric-energy-interface", w.x + 6, w.y - 4)
			H.me_connect(fails, what, { sc.wctrl, sc.W, sc.wimp, sc.wsb })
		end
		storage.cellrobots_scene = sc
		return fails
	end

	--------------------------------------------------------------------------------
	--- U: blocks no robot reaches
	--------------------------------------------------------------------------------

	--- the filled cell of slot 1 waits, a 64k cell is asked for into slot 5; returns the waiting cell's name and tags
	local function open_requests(expect, e, what)
		local why = remote.call(REQ, "remove", e, 1)
		local why2 = remote.call(REQ, "request", e, 5, c("64k"), "normal")
		expect(why == nil and why2 == nil, what .. ": the requests were refused: " .. tostring(why) .. ", " .. tostring(why2))
		local p = parts(e)
		local ok = p and p.box and p.proxy
		expect(ok, what .. ": no container or no proxy")
		expect(#requests(e) == 2 and slots(e)[1] == nil, what .. ": " .. #requests(e) .. " requests, not 2")
		local st = ok and stack_of(p.box.get_inventory(defines.inventory.chest), "4k")
		expect(st ~= nil and next(st.tags) ~= nil, what .. ": the waiting cell has no contents")
		return st and st.name .. " " .. tags_of(st) or "none", p and p.box
	end

	local EMPTY = "me-1k-storage-cell {}|normal"

	local function apart(sc, expect)
		local s = game.surfaces[SURFACE]
		local function same(list, want, what)
			table.sort(want)
			expect(serpent.line(list) == serpent.line(want), what .. ": " .. serpent.line(list) .. ", not " .. serpent.line(want))
		end
		local function none(e, x, y, what)
			expect(leftovers(s, x, y, 1.2) == 0, what .. ": a container or a proxy is left")
			expect(not (e and e.valid) or parts(e) == nil, what .. ": the requests are left")
		end
		--- mined into a buffer
		local e = sc.mined
		local x, y = e.position.x, e.position.y
		local tag = open_requests(expect, e, "mined")
		local buffer = game.create_inventory(20)
		remote.call(REQ, "removed", e, buffer)
		remote.call(NET, "removed", e, buffer)
		e.destroy()
		local got = {}
		for i = 1, #buffer do if buffer[i].valid_for_read then got[#got + 1] = buffer[i].name .. " " .. tags_of(buffer[i]) end end
		table.sort(got)
		buffer.destroy()
		same(got, { tag, EMPTY }, "mined, the buffer")
		same(ground(s, x, y, 1.9), {}, "mined, the ground")
		none(nil, x, y, "mined")
		--- killed; destroyed by a script
		for _, k in ipairs({ "died", "gone" }) do
			e = sc[k]
			x, y = e.position.x, e.position.y
			tag = open_requests(expect, e, k)
			if k == "died" then e.die() else e.destroy{ raise_destroy = true } end
			expect(not e.valid, k .. ": the drive stands")
			same(ground(s, x, y, 1.9), { tag, EMPTY }, k .. ", the ground")
			none(nil, x, y, k)
		end
		--- a clone gets no requests, the source keeps them
		e = sc.copied
		x, y = e.position.x, e.position.y
		tag = open_requests(expect, e, "copied")
		s.clone_area{ source_area = { { x - 0.5, y - 0.5 }, { x + 0.5, y + 0.5 } },
			destination_area = { { x - 0.5, y + 19.5 }, { x + 0.5, y + 20.5 } }, clone_tiles = false, clone_entities = true,
			clone_decoratives = false }
		local clone = s.find_entity("me-drive", { x, y + 20 })
		expect(clone ~= nil and next(slots(clone)) == nil, "copied: no clone, or it has cells")
		none(clone, x, y + 20, "copied, the clone")
		same(ground(s, x, y + 20, 3), {}, "copied, the ground at the clone")
		expect(#requests(e) == 2 and leftovers(s, x, y, 1.2) == 2, "copied: the source lost its requests")
		remote.call(REQ, "cancel", e, requests(e)[1].index)
		remote.call(REQ, "cancel", e, requests(e)[1].index)
		none(e, x, y, "copied, both cancelled")
		expect(slots(e)[1] ~= nil and slots(e)[5] == nil, "copied: the waiting cell is not back in slot 1")
		--- moved: cloned, and the originals destroyed in the same tick, the drive or its container first
		for _, k in ipairs({ "moved1", "moved2", "uchest" }) do
			e = sc[k]
			x, y = e.position.x, e.position.y
			local name = e.name
			local slot = k ~= "uchest" and 5 or nil
			if slot then
				tag = open_requests(expect, e, k)
			else
				expect(remote.call(REQ, "remove", e, 1) == nil, "ME Chest: the removal was refused")
				local st = stack_of(parts(e).box.get_inventory(defines.inventory.chest), "4k")
				tag = st.name .. " " .. tags_of(st)
				expect(remote.call(REQ, "request", e, 1, c("64k"), "normal") == nil, "ME Chest: the request was refused")
			end
			s.clone_area{ source_area = { { x - 0.5, y - 0.5 }, { x + 0.5, y + 0.5 } },
				destination_area = { { x - 0.5, y - 20.5 }, { x + 0.5, y - 19.5 } }, clone_tiles = false, clone_entities = true,
				clone_decoratives = false }
			local box = parts(e).box
			local first, second = e, box
			if k == "moved2" then first, second = box, e end
			for _, d in ipairs({ first, second }) do if d.valid then d.destroy{ raise_destroy = true } end end
			for _, d in pairs(s.find_entities_filtered{ name = PROXY, area = { { x - 1, y - 1 }, { x + 1, y + 1 } } }) do d.destroy() end
			local to = s.find_entity(name, { x, y - 20 })
			expect(to ~= nil, k .. ": did not arrive")
			if to then
				local list = requests(to)
				expect(#list == 2, k .. ": " .. #list .. " requests arrived, not 2")
				expect(leftovers(s, x, y - 20, 1.2) == 2, k .. ": " .. leftovers(s, x, y - 20, 1.2) .. " containers and proxies at the new place, not 2")
				local p = parts(to)
				local st = p and p.box and stack_of(p.box.get_inventory(defines.inventory.chest), "4k")
				expect(st and st.name .. " " .. tags_of(st) == tag, k .. ": the waiting cell did not arrive as it was")
				if slot then expect(slots(to)[2] ~= nil and slots(to)[1] == nil, k .. ": the drive's other cell") end
				sc[k] = to
			end
			same(ground(s, x, y, 1.9), {}, k .. ", the ground at the old place")
			same(ground(s, x, y - 20, 1.9), {}, k .. ", the ground at the new place")
		end
		--- the container alone destroyed by a script: the waiting cell is back
		e = sc.boxed
		x, y = e.position.x, e.position.y
		local _, box = open_requests(expect, e, "boxed")
		if box then box.destroy{ raise_destroy = true } end
		none(e, x, y, "the container destroyed")
		expect(slots(e)[1] ~= nil, "the container destroyed: the waiting cell is not back")
		same(ground(s, x, y, 1.9), {}, "the container destroyed, the ground")
		--- a blueprint of a drive with open requests has the drive only
		tag = open_requests(expect, sc.saved, "saved")
		storage.cellrobots.saved_tag = tag
		x, y = sc.saved.position.x, sc.saved.position.y
		local inv = game.create_inventory(1)
		inv[1].set_stack{ name = "blueprint" }
		inv[1].create_blueprint{ surface = s, force = "player", area = { { x - 0.5, y - 0.5 }, { x + 0.5, y + 0.5 } } }
		local names = {}
		for _, b in pairs(inv[1].get_blueprint_entities() or {}) do names[#names + 1] = b.name end
		same(names, { "me-drive" }, "a blueprint")
		inv.destroy()
		--- the neighbours of W work on it from now on
		storage.cellrobots.w_tag = open_requests(expect, sc.W, "neighbours")
		expect(box == nil or not prototypes.entity[BOX].selectable_in_game, "the container is selectable")
		expect(remote.call(NET, "kind", BOX) == nil, "the container is a network member")
	end

	--------------------------------------------------------------------------------
	--- the windows: a player without an inventory (remote view without a character) and one with
	--------------------------------------------------------------------------------

	local function windows(sc, expect)
		local g = function(fn, ...) return remote.call(GUI, fn, ...) end
		local main = game.create_inventory(20)
		local function texts(who)
			local out = {}
			for i, t in ipairs(g("stand_in_texts", who)) do out[i] = type(t) == "table" and t[1] or t end
			return table.concat(out, ",")
		end
		local ghost = { name = c("64k"), quality = uncommon() }
		local function player(who, spec)
			spec.gui, spec.index, spec.surface = true, KEY, game.surfaces[SURFACE]
			g("stand_in", who, spec)
		end
		for _, b in ipairs({ { sc.G, "drive_slot", "slot", 1, 4, "the drive's window" }, { sc.GC, "chest_cell", nil, nil, nil, "the ME Chest's window" } }) do
			local e, act, field, full, empty, what = table.unpack(b, 1, 6)
			local drive = e == sc.G
			local fslot, eslot = full or 1, empty or 1
			local function click(who, slot, control)
				g("stand_in_open_entity", who, e)
				expect(g("stand_in_slot_click", who, act, field, slot, "left", control) ~= false, what .. ": no slot " .. tostring(slot))
			end
			local function state()
				local out = {}
				for _, a in ipairs(requests(e)) do out[#out + 1] = a.kind .. a.slot .. a.name .. "@" .. a.quality end
				return table.concat(out, ",")
			end
			local function is(want, step) expect(state() == want, what .. ", " .. step .. ": " .. state() .. ", not " .. want) end
			local out4 = "out14k"
			out4 = "out" .. fslot .. c("4k") .. "@" .. (drive and uncommon() or "normal")
			local in64 = "in" .. eslot .. c("64k") .. "@" .. uncommon()

			--- without an inventory: a plain click makes the requests, and the pane's line says so (issue #891)
			player("robots-none", { remote = true })
			local view = g("stand_in_open_window", "robots-none", drive and "drive" or "terminal", e.unit_number)
			expect(view.pane_help == "fork-me-gui.remote-no-inventory-cells", what .. ": the pane says " .. tostring(view.pane_help))
			g("stand_in_close_window", "robots-none", false)
			if not drive then                                       -- (a window of another block: nothing goes in or out)
				view = g("stand_in_open_window", "robots-none", "controller")
				expect(view.pane_help == "fork-me-gui.remote-no-inventory", "the controller's pane says " .. tostring(view.pane_help))
				g("stand_in_close_window", "robots-none", false)
			end
			click("robots-none", full)
			is(out4, "a click on the cell without an inventory")
			click("robots-none", full)
			is("", "a click on the waiting cell")
			expect(slots(e)[fslot] ~= nil, what .. ": the cancelled cell is not back")
			if drive then
				click("robots-none", empty)
				is("", "an empty slot opens the picker")
				expect(g("stand_in_picker", "robots-none") == "cell_request", what .. ": no picker: " .. tostring(g("stand_in_picker", "robots-none")))
			end
			expect(texts("robots-none") == "", what .. ": texts " .. texts("robots-none"))
			click("robots-none", full)                              -- (the ME Chest's one slot is free for the request)
			player("robots-none", { remote = true, ghost = ghost })
			click("robots-none", empty)
			is(in64 .. "," .. out4, "a click with a ghost")
			player("robots-none", { remote = true })
			click("robots-none", empty)
			is(out4, "a click on the asked cell")
			click("robots-none", full)
			is("", "all cancelled")

			--- with a character: the hand as before, the robots with control or a ghost
			player("robots-main", { main = main })
			click("robots-main", full, true)
			is(out4, "control + click on the cell")
			click("robots-main", full)
			is("", "a click on the waiting cell, with an inventory")
			expect(main.is_empty(), what .. ": control + click gave a cell into the inventory")
			if drive then
				click("robots-main", empty)
				is("", "a click on an empty slot, with an inventory")
				expect(g("stand_in_picker", "robots-main") == nil, what .. ": a picker for a player with an inventory")
				click("robots-main", empty, true)
				expect(g("stand_in_picker", "robots-main") == "cell_request", what .. ": control + click opened no picker")
			end
			--- (a click without a hand: the cell into the inventory, as before)
			player("robots-char", { remote = true, character = main })
			click("robots-char", full)
			is("", "a click in remote view with a character")
			expect(slots(e)[fslot] == nil and main.get_item_count{ name = c("4k"), quality = drive and uncommon() or "normal" } == 1,
				what .. ": the cell did not go into the character's inventory")
			local st = stack_of(main, "4k")
			player("robots-main", { main = main, cursor = st })
			click("robots-main", full)
			expect(slots(e)[fslot] ~= nil and main.is_empty() and state() == "", what .. ": the cell in hand did not go into the slot")
		end
		--- a ghost's window makes no request
		local s = game.surfaces[SURFACE]
		local gh = s.create_entity{ name = "entity-ghost", inner_name = "me-drive", position = { X.U + 0.5, 12.5 }, force = "player" }
		player("robots-none", { remote = true, ghost = ghost })
		local e = remote.call(GW, "stage", gh, KEY)
		expect(e ~= nil, "a ghost's window: no stand-in")
		if e then
			g("stand_in_open_entity", "robots-none", e)
			g("stand_in_slot_click", "robots-none", "drive_slot", "slot", 1, "left")
			expect(parts(e) == nil and texts("robots-none") == "fork-me-net.error-robots-ghost", "a ghost's window: " .. texts("robots-none"))
			g("stand_in_close_window", "robots-none")
			remote.call(GW, "unstage", KEY)
		end
		gh.destroy()
		for _, who in ipairs({ "robots-none", "robots-main", "robots-char" }) do g("stand_in_forget", who) end
		main.destroy()
	end

	--------------------------------------------------------------------------------
	--- K and L: the robots
	--------------------------------------------------------------------------------

	--- step `n` of flow `name`: `fn` runs every 10 ticks until it returns true, then the next step
	local function flow(st, name, steps)
		local f = st.flows[name] or { n = 1 }
		st.flows[name] = f
		f.steps = #steps
		while steps[f.n] do
			if not steps[f.n](f) then return false end
			f.n = f.n + 1
		end
		return true
	end

	--- the iron plates of the ME Chest's line
	local function plates(sc)
		local held = sc.ins.held_stack
		return sc.feed.get_item_count("iron-plate") + (held.valid_for_read and held.count or 0) + sc.C.get_item_count("iron-plate")
			+ (slots(sc.C)[1] and remote.call(NET, "chest_count", sc.C, "iron-plate") or 0)
	end

	local function robots(st, sc, expect)
		local function req(e, slot, size, quality)
			local why = remote.call(REQ, "request", e, slot, c(size), quality or "normal")
			expect(why == nil, "a request of " .. size .. " was refused: " .. tostring(why))
			return true
		end
		local S, P = sc.S.get_inventory(defines.inventory.chest), sc.P
		local done = true
		local function run(name, steps) done = flow(st, name, steps) and done end
		run("insert", {
			function(f) f.bytes = remote.call(NET, "network", sc.A).bytes_total return req(sc.A, 7, "64k") end,
			function(f)
				local cell7 = slots(sc.A)[7]
				if not cell7 then return false end
				expect(cell7.name == c("64k") and slots(sc.A)[2] == nil, "insert: slot 7 holds " .. serpent.line(cell7.name))
				expect(remote.call(NET, "network", sc.A).bytes_total > f.bytes, "insert: the network's bytes did not grow")
				expect(item_count(P, "64k") == 0 and parts(sc.A) == nil, "insert: something is left")
				return true
			end,
		})
		run("remove", {
			function(f)
				expect(remote.call(NET, "count", sc.B, "copper-plate") == 500, "remove: no 500 copper plates at first")
				expect(remote.call(REQ, "remove", sc.B, 3) == nil, "remove: refused")
				expect(remote.call(NET, "count", sc.B, "copper-plate") == 0, "remove: the contents are still counted")
				local p = parts(sc.B)
				f.tags = tags_of(p and stack_of(p.box.get_inventory(defines.inventory.chest), "4k"))
				return true
			end,
			function(f)
				local got = stack_of(S, "4k")
				if parts(sc.B) or not got then return false end
				expect(tags_of(got) == f.tags and f.tags:find("500", 1, true) ~= nil, "remove: the cell changed: " .. tags_of(got) .. ", not " .. f.tags)
				return req(sc.B, 5, "4k", uncommon())
			end,
			function()
				if not slots(sc.B)[5] then return false end
				expect(remote.call(NET, "count", sc.B, "copper-plate") == 500, "remove: " .. remote.call(NET, "count", sc.B, "copper-plate") .. " copper plates came back, not 500")
				expect(#remote.call(NET, "get_partition", sc.B, 5) == 1, "remove: the partition did not come back")
				expect(item_count(sc.S, "4k", uncommon()) == 0, "remove: the cell is doubled")
				return true
			end,
		})
		run("chest", {
			function(f)
				if remote.call(NET, "chest_count", sc.C, "iron-plate") < 4 then return false end
				f.n0 = plates(sc)
				expect(f.n0 == 400, "chest: " .. f.n0 .. " iron plates at first, not 400")
				f.held = remote.call(NET, "chest_count", sc.C, "iron-plate")
				expect(remote.call(REQ, "remove", sc.C, 1) == nil, "chest: refused")
				local p = parts(sc.C)
				f.tags = tags_of(p and stack_of(p.box.get_inventory(defines.inventory.chest), "1k"))
				return true
			end,
			function(f)
				local got = stack_of(S, "1k")
				if parts(sc.C) or not got then return false end
				expect(tags_of(got) == f.tags, "chest: the cell changed: " .. tags_of(got) .. ", not " .. f.tags)
				expect(plates(sc) == 400 - f.held, "chest: " .. plates(sc) .. " iron plates and " .. f.held .. " in the cell")
				return req(sc.C, 1, "1k")
			end,
			function(f)
				if not slots(sc.C)[1] then return false end
				f.at = remote.call(NET, "chest_count", sc.C, "iron-plate")
				expect(f.at >= f.held and plates(sc) == 400, "chest: " .. plates(sc) .. " iron plates in the end, not 400")
				return true
			end,
			function(f)                                             -- (the inserter feeds the cell again)
				if remote.call(NET, "chest_count", sc.C, "iron-plate") <= f.at then return false end
				expect(plates(sc) == 400, "chest: " .. plates(sc) .. " iron plates after more feeding, not 400")
				return true
			end,
		})
		run("cancel", {
			function()
				expect(remote.call(REQ, "remove", sc.D, 2) == nil, "cancel: refused")
				local a = requests(sc.D)[1]
				expect(a and remote.call(REQ, "cancel", sc.D, a.index) == nil, "cancel: the removal was not cancelled")
				expect(remote.call(NET, "count", sc.D, "coal") == 70 and slots(sc.D)[2] ~= nil and parts(sc.D) == nil,
					"cancel: the cell is not back in slot 2 with its coal")
				return req(sc.D, 4, "256k")
			end,
			function(f)                                             -- (the robot carries it)
				if item_count(P, "256k") > 0 then return false end
				local a = requests(sc.D)[1]
				f.flew = a ~= nil
				expect(a ~= nil, "cancel: the cell was brought between two looks")
				if a then remote.call(REQ, "cancel", sc.D, a.index) end
				expect(parts(sc.D) == nil, "cancel: a container or a proxy is left")
				return true
			end,
			function()
				if item_count(sc.S, "256k") + item_count(P, "256k") < 1 then return false end
				expect(slots(sc.D)[4] == nil, "cancel: the cancelled cell came")
				return true
			end,
		})
		run("hand", {
			function() return req(sc.E, 1, "16k-fluid") end,
			function()
				if item_count(P, "16k-fluid") > 0 then return false end
				expect(slots(sc.E)[1] == nil, "by hand: the cell was brought between two looks")
				local why = cell(sc.E, 1, "1k-fluid")
				expect(why == nil, "by hand: " .. tostring(why))
				return true
			end,
			function()
				if not slots(sc.E)[2] then return false end
				expect(slots(sc.E)[1].name == c("1k-fluid") and slots(sc.E)[2].name == c("16k-fluid"), "by hand: the wrong cells")
				expect(parts(sc.E) == nil, "by hand: a container or a proxy is left")
				return true
			end,
		})
		run("handchest", {
			function() return req(sc.CE, 1, "4k-fluid") end,
			function()
				if item_count(P, "4k-fluid") > 0 then return false end
				expect(slots(sc.CE)[1] == nil, "by hand, ME Chest: the cell was brought between two looks")
				local why = cell(sc.CE, 1, "1k-fluid")
				expect(why == nil, "by hand, ME Chest: " .. tostring(why))
				return true
			end,
			function()
				if item_count(sc.S, "4k-fluid") < 1 then return false end
				expect(slots(sc.CE)[1].name == c("1k-fluid") and parts(sc.CE) == nil, "by hand, ME Chest: something is left")
				return true
			end,
		})
		run("mark", {
			function(f)
				local e = sc.M
				f.x, f.y = e.position.x, e.position.y
				expect(remote.call(REQ, "remove", e, 1) == nil, "mark: refused")
				req(e, 3, "1k")
				local p = parts(e)
				f.tags = tags_of(p and stack_of(p.box.get_inventory(defines.inventory.chest), "4k"))
				e.order_deconstruction("player")
				expect(parts(e) == nil and slots(e)[1] ~= nil, "mark: the requests are not cancelled")
				expect(remote.call(REQ, "remove", e, 1) == "robots-marked", "mark: a request of a marked drive")
				return true
			end,
			function(f)
				if sc.M.valid or S.get_item_count("me-drive") < 1 or item_count(sc.S, "4k") < 1 then return false end
				local found = 0
				for i = 1, #S do
					if S[i].valid_for_read and S[i].name == c("4k") and S[i].quality.name == "normal" then
						found = found + 1
						expect(tags_of(S[i]) == f.tags, "mark: the cell changed: " .. tags_of(S[i]))
					end
				end
				expect(found == 1, "mark: " .. found .. " cells of the mined drive in the storage, not 1")
				expect(leftovers(game.surfaces[SURFACE], f.x, f.y, 1.2) == 0, "mark: a container or a proxy is left")
				return true
			end,
		})
		run("lif", {
			function(f)
				expect(remote.call(REQ, "remove", sc.LD, 2) == nil and remote.call(REQ, "remove", sc.LD, 1) == nil, "interface: refused")
				local p = parts(sc.LD)
				f.tags = tags_of(p and stack_of(p.box.get_inventory(defines.inventory.chest), "4k"))
				return true
			end,
			function(f)
				local chests = remote.call(LIF, "chests", sc.lif)
				if not chests or parts(sc.LD) then return false end
				f.at = f.at or game.tick
				if game.tick < f.at + 120 then return false end       -- (the interface visits its chests meanwhile)
				local inv = chests.store.get_inventory(defines.inventory.chest)
				expect(tags_of(stack_of(inv, "4k")) == f.tags, "interface: the filled cell: " .. tags_of(stack_of(inv, "4k")))
				expect(stack_of(inv, "16k") ~= nil, "interface: the empty cell is not in its storage chest")
				req(sc.LD, 6, "16k")
				return req(sc.LD, 3, "4k", uncommon())
			end,
			function()
				if not (slots(sc.LD)[3] and slots(sc.LD)[6]) then return false end
				expect(remote.call(NET, "count", sc.LD, "copper-plate") == 300, "interface: the contents did not come back")
				expect(slots(sc.LD)[6].name == c("16k"), "interface: slot 6 has another cell")
				return true
			end,
		})
		return done
	end

	function T.tick()
		local st = storage.cellrobots
		local sc = storage.cellrobots_scene
		if st and st.done or game.tick < T0 or not sc then return end
		local first = not st
		if first then
			st = { problems = {}, flows = {} }
			storage.cellrobots = st
			for _, k in ipairs({ "P", "S", "A", "B", "C", "CE", "D", "E", "M", "LD", "lif", "mined", "saved", "W", "G", "GC", "uchest", "feed", "ins" }) do
				if not (sc[k] and sc[k].valid) then st.problems[#st.problems + 1] = "the scene has no " .. k end
			end
			if #st.problems > 0 then
				st.done = true
				return me_report("CELLROBOTS", "storage cells by construction robots (issue #890)", st.problems)
			end
		end
		local function expect(ok, text) if not ok then st.problems[#st.problems + 1] = text end end
		if first then
			apart(sc, expect)
			windows(sc, expect)
		end
		local done = robots(st, sc, expect)
		if (not done and game.tick < T_END) or game.tick < T_SAVED then return end
		if not done then
			for name, f in pairs(st.flows) do
				if f.n <= f.steps then st.problems[#st.problems + 1] = name .. ": still at step " .. f.n end
			end
			table.sort(st.problems)
		end
		--- the open requests over the save at tick 500, and what the neighbours of W did in all the time
		for _, k in ipairs({ "saved", "W" }) do
			local e = sc[k]
			local p = parts(e)
			local tag = k == "saved" and st.saved_tag or st.w_tag
			local cell4 = p and p.box and stack_of(p.box.get_inventory(defines.inventory.chest), "4k")
			expect(#requests(e) == 2 and p and p.proxy, k .. ": the requests are gone")
			expect(cell4 and cell4.name .. " " .. tags_of(cell4) == tag, k .. ": the waiting cell is gone or changed")
			for _ = 1, 2 do
				local a = requests(e)[1]
				if a then remote.call(REQ, "cancel", e, a.index) end
			end
			expect(slots(e)[1] ~= nil and parts(e) == nil, k .. ": not cancelled in the end")
		end
		expect(sc.wchest.get_inventory(defines.inventory.chest).is_empty() and not sc.wins.held_stack.valid_for_read, "the inserter took a cell")
		--- what is kept: the requests of the three moved blocks
		local n = remote.call(REQ, "counts")
		expect(n.recs == 3 and n.list == 3 and n.regs == 3 and n.trash == 0, "kept in the end: " .. serpent.line(n))
		st.done = true
		me_report("CELLROBOTS", "storage cells by construction robots (issue #890)", st.problems, "brought, fetched, cancelled, "
			.. "filled by hand, mined, killed, cloned, moved, marked, saved; the interface's chest; the windows; tick " .. game.tick)
	end

	function T.running(check) check(storage.cellrobots and storage.cellrobots.done, "Storage cells by robots") end
	return T
end
