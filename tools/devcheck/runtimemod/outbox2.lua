--- Runtime test of me-network Task-Ingame #882 (issue #880), the points OUTBOX leaves: the oil refinery on coal liquefaction
--- with pipes on its heavy oil input and output and an UNFILTERED import bus, a Crafting Card's delivery, and water into a
--- storage tank and a chemical plant. (In 2.1 a crafting machine's box is no part of a fluid segment: a side is the box and the
--- segment of its pipes.) Checked:
---   * the unfiltered import bus never takes the heavy oil of the input side (a second source: the input pipes are filled first,
---     the refinery has no coal yet): after its visits the input side holds what it held, so nothing goes back and forth between
---     the two buses;
---   * a Crafting Card job's heavy oil handed to the export bus (N.deliverers.io) goes into the input box only, never into the
---     output side: once while the input box has room (what it took is what the box holds), once with the box full (it takes
---     nothing);
---   * the buses at work for CRAFTS crafts: the output side never holds more than the crafts made (the refinery pushes it into its
---     pipes itself; the import bus takes from the box only), and at the end heavy oil and steam add up over the network, the boxes and the pipes (each segment once) to
---     what the crafts used and made: nothing lost or doubled;
---   * a second refinery without pipes, with its own export bus and an unfiltered import bus: the heavy oil it makes goes into
---     the network (at most one craft's heavy oil left in its output box) and it keeps working;
---   * regression: an export bus of water fills a storage tank, and the water input of a chemical plant on a water recipe
---     (never above its capacity, no water in an output box).
--- Loaded by control.lua: require("outbox2")(H) returns { setup, tick, running }.

local NET, IO = "gregtorio-me-network", "gregtorio-me-io"
local BX, BY = 1120, -50
local START, TIMEOUT = 150, 1150
local RECIPES, REFINERY = { "coal-liquefaction", "zz-devcheck-880-liquefaction" }, "oil-refinery"
local CRAFTS = 2
local HEAVY, STEAM, WATER, COAL = 2000, 2000, 2000, 200
local HEAVY_IN, HEAVY_OUT, STEAM_IN = 25, 90, 50
local PREFILL = 150                        -- heavy oil in the input pipes (the second source)
local NORTH, SOUTH = { direction = defines.direction.north }, { direction = defines.direction.south }

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	local function usable()
		local refinery = prototypes.entity[REFINERY]
		if not (refinery and prototypes.item.coal) then return nil end
		for _, name in ipairs(RECIPES) do
			local r = prototypes.recipe[name]
			local made = false
			for _, cat in pairs(r and r.categories or {}) do if refinery.crafting_categories[cat] then made = true end end
			if made then
				local need = { ["heavy-oil"] = true, steam = true }
				for _, i in pairs(r.ingredients) do if i.type == "fluid" then need[i.name] = nil end end
				if next(need) == nil then return name end
			end
		end
		return nil
	end

	--- a chemical plant recipe with water among its fluid ingredients (nil: none)
	local function water_recipe()
		local cp = prototypes.entity["chemical-plant"]
		if not cp then return nil end
		local names = {}
		for name, r in pairs(prototypes.recipe) do
			local made = false
			for _, cat in pairs(r.categories or {}) do if cp.crafting_categories[cat] then made = true end end
			if made then
				for _, i in pairs(r.ingredients) do
					if i.type == "fluid" and i.name == "water" then names[#names + 1] = name break end
				end
			end
		end
		table.sort(names)
		return names[1]
	end

	local function box(m, kind, name)
		for i = 1, m.fluids_count do
			local p = m.get_fluid_box_prototype(i)
			if p and p.production_type == nil and p[1] then p = p[1] end
			local f = m.get_fluid_filter(i)
			if p and p.production_type == kind and f and f.name == name then return i end
		end
		return nil
	end

	--- pipes from box `i` of `m` outwards: one on each connection's target and one more beyond it; returns them
	local function pipes(s, fails, m, i)
		local out = {}
		for _, c in pairs(m.get_fluid_box_pipe_connections(i) or {}) do
			local t = c.target_position
			if t then
				local dx, dy = t.x - c.position.x, t.y - c.position.y
				for k = 0, 1 do
					local pos = { t.x + dx * k, t.y + dy * k }
					local p = s.create_entity{ name = "pipe", position = pos, force = "player" }
					if p then out[#out + 1] = p else fails[#fails + 1] = "outbox2: no pipe at " .. serpent.line(pos) end
				end
			end
		end
		return out
	end

	--- the amount of fluid `name` in the boxes of `entities`, each fluid segment counted once
	local function held(entities, name)
		local total, seen = 0, {}
		for _, e in pairs(entities) do
			if e and e.valid then
				for i = 1, e.fluids_count do
					if e.has_fluid_segment(i) then
						local id = e.get_fluid_segment_id(i)
						if not seen[id] then
							seen[id] = true
							local f = e.get_fluid_segment_fluid(i)
							if f and f.name == name then total = total + f.amount end
						end
					else
						local f = e.get_fluid(i)
						if f and f.name == name then total = total + f.amount end
					end
				end
			end
		end
		return total
	end

	--- the amount in box `i` of `m`
	local function box_amount(m, i)
		local f = i and m.get_fluid(i)
		return f and f.amount or 0
	end

	function T.setup(s)
		local fails = {}
		local what = "outbox2"
		local recipe = usable()
		if not recipe then return fails end
		local tiles = {}
		for x = BX - 4, BX + 36 do
			for y = BY - 8, BY + 22 do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		power(s, fails, what, BX, BY)
		power(s, fails, what, BX + 12, BY + 10)
		power(s, fails, what, BX + 26, BY + 10)
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, { coal = COAL })
		local tank = H.me_drive(s, fails, what, BX + 8.5, BY + 3.5, {}, "64k", true)
		if tank then
			for name, n in pairs({ ["heavy-oil"] = HEAVY, steam = STEAM, water = WATER }) do
				local got = remote.call(NET, "store_fluid_in_drive", tank, name, n)
				if got ~= n then fails[#fails + 1] = what .. ": only " .. tostring(got) .. " " .. name .. " went into the drive" end
			end
		end
		local m = me_place(s, fails, what, REFINERY, BX + 16.5, BY + 4.5)
		local eb = me_place(s, fails, what, "me-export-bus", BX + 16.5, BY + 7.5, NORTH)
		local ib = me_place(s, fails, what, "me-import-bus", BX + 16.5, BY + 1.5, SOUTH)
		local members = { ctrl, drive, tank, eb, ib }
		local sc = { ctrl = ctrl, m = m, eb = eb, ib = ib, recipe = recipe }
		if m then
			m.force.recipes[recipe].enabled = true
			m.set_recipe(recipe)
			local hin, hout = box(m, "input", "heavy-oil"), box(m, "output", "heavy-oil")
			if hin and hout then
				sc.pin, sc.pout = pipes(s, fails, m, hin), pipes(s, fails, m, hout)
				if #sc.pin > 0 then
					local got = sc.pin[#sc.pin].insert_fluid{ name = "heavy-oil", amount = PREFILL }
					if math.abs(got - PREFILL) > 0.01 then fails[#fails + 1] = what .. ": the input pipes took " .. got .. " heavy oil" end
				end
			else
				fails[#fails + 1] = what .. ": the refinery's heavy oil boxes were not found"
			end
		end
		--- a second refinery without pipes and with an unfiltered import bus: the heavy oil it makes goes into the network
		local m2 = me_place(s, fails, what, REFINERY, BX + 16.5, BY + 14.5)
		local ib2 = me_place(s, fails, what, "me-import-bus", BX + 16.5, BY + 11.5, SOUTH)
		local eb4 = me_place(s, fails, what, "me-export-bus", BX + 16.5, BY + 17.5, NORTH)
		if m2 then m2.set_recipe(recipe) end
		members[#members + 1] = ib2
		members[#members + 1] = eb4
		sc.m2, sc.ib2, sc.eb4 = m2, ib2, eb4
		--- water: a storage tank and a chemical plant, each with an export bus of water
		if prototypes.entity["storage-tank"] then
			local wtank = me_place(s, fails, what, "storage-tank", BX + 24.5, BY + 4.5)
			local eb2 = me_place(s, fails, what, "me-export-bus", BX + 24.5, BY + 6.5, NORTH)
			members[#members + 1] = eb2
			sc.wtank, sc.eb2 = wtank, eb2
		end
		local wr = water_recipe()
		if wr then
			local cp = me_place(s, fails, what, "chemical-plant", BX + 30.5, BY + 4.5)
			local eb3 = me_place(s, fails, what, "me-export-bus", BX + 30.5, BY + 6.5, NORTH)
			if cp then
				cp.force.recipes[wr].enabled = true
				cp.set_recipe(wr)
			end
			members[#members + 1] = eb3
			sc.cp, sc.eb3, sc.wr = cp, eb3, wr
		end
		H.me_connect(fails, what, members)
		if sc.eb2 then remote.call(IO, "set_bus_filters", sc.eb2, { "fluid/water" }) end
		if sc.eb3 then remote.call(IO, "set_bus_filters", sc.eb3, { "fluid/water" }) end
		if eb4 then remote.call(IO, "set_bus_filters", eb4, { "coal", "fluid/heavy-oil", "fluid/steam" }) end
		storage.outbox882_scene = sc
		return fails
	end

	function T.tick()
		local tick = game.tick
		local st = storage.outbox882
		if tick < START or (st and st.done) then return end
		if not st then
			st = { problems = {}, phase = 1 }
			storage.outbox882 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local function finish(note)
			st.done = true
			me_report("OUTBOX2", "a refinery with pipes, an unfiltered import bus, a Crafting Card, water (Task-Ingame #882)", problems,
				note or "")
		end
		if not usable() then return finish("nothing to check: no oil refinery with coal liquefaction") end
		local sc = storage.outbox882_scene
		for _, k in ipairs({ "ctrl", "m", "eb", "ib", "m2", "ib2", "eb4" }) do
			if not (sc and sc[k] and sc[k].valid) then
				expect(false, "the entities were not built (" .. k .. ")")
				return finish()
			end
		end
		local m = sc.m
		local function fluid(name) return remote.call(NET, "fluid_count", sc.ctrl, name) end
		local hin, hout, sin = box(m, "input", "heavy-oil"), box(m, "output", "heavy-oil"), box(m, "input", "steam")
		if not (hin and hout and sin) then
			expect(false, "the refinery's boxes were not found")
			return finish()
		end
		local m2 = sc.m2
		local h2out = box(m2, "output", "heavy-oil")
		local all = { m, m2 }
		for _, p in pairs(sc.pin or {}) do all[#all + 1] = p end
		for _, p in pairs(sc.pout or {}) do all[#all + 1] = p end
		--- a side: the machine's box and the segment of its pipes (a crafting machine's box is no part of a segment)
		local function side_in() return box_amount(m, hin) + held(sc.pin or {}, "heavy-oil") end
		local function side_out() return box_amount(m, hout) + held(sc.pout or {}, "heavy-oil") end

		if st.phase == 1 then
			--- the unfiltered import bus has run since the start: the input side (box and pipes) still holds its heavy oil
			local inside = side_in()
			expect(math.abs(inside - PREFILL) < 0.01, string.format("the unfiltered import bus took heavy oil of the input side: %.1f of "
				.. "%d left (network %.1f)", inside, PREFILL, fluid("heavy-oil")))
			expect(box_amount(m, hin) > 0.01, "no heavy oil came from the input pipes into the box: " .. box_amount(m, hin))
			for _ = 1, 3 do remote.call(IO, "step", sc.ib) end
			expect(math.abs(side_in() - PREFILL) < 0.01, string.format("three import visits by hand took heavy oil of the input side: "
				.. "%.1f of %d left", side_in(), PREFILL))
			--- a Crafting Card's delivery: into the input box, never the output box (the box emptied first, the pipes too)
			m.clear_fluid(hin)
			for _, p in pairs(sc.pin or {}) do if p.valid then p.clear_fluid_inside() end end
			local took = remote.call(IO, "deliver", sc.eb, "fluid/heavy-oil", 1000)
			local cap = m.get_fluid_capacity(hin)
			st.deliver1 = string.format("took %.1f, the input box %.1f of %.1f, the output side %.1f", took or -1, box_amount(m, hin), cap,
				side_out())
			expect((took or 0) > 0 and math.abs(box_amount(m, hin) - took) < 0.01, "a delivery with room: " .. st.deliver1)
			expect(side_out() < 0.01, "a delivery put heavy oil into the output side: " .. st.deliver1)
			--- the input box full: nothing more
			local took2 = remote.call(IO, "deliver", sc.eb, "fluid/heavy-oil", 100)
			st.deliver2 = string.format("input box %.1f of %.1f, took %.1f, output side %.1f", box_amount(m, hin), cap, took2 or -1, side_out())
			expect((took2 or 0) < 0.01 and side_out() < 0.01, "a delivery into a full input box: " .. st.deliver2)
			--- the buses at work
			st.heavy0, st.steam0 = fluid("heavy-oil") + held(all, "heavy-oil"), fluid("steam") + held(all, "steam")
			st.done0, st.at, st.max_out = m.products_finished, tick, 0
			st.done2, st.busy2 = m2.products_finished, (m2.crafting_progress or 0) > 0 and 1 or 0
			remote.call(IO, "set_bus_filters", sc.eb, { "coal", "fluid/heavy-oil", "fluid/steam" })
			st.phase = 2
			return
		end
		local n = m.products_finished - st.done0
		local out = side_out()

		if out > st.max_out then st.max_out = out end
		expect(out <= HEAVY_OUT * n + 0.01, string.format("tick %d: the heavy oil output side holds %.1f after %d craft(s)", tick, out, n))
		if #problems > 0 then return finish() end
		if n < CRAFTS then
			if tick > st.at + TIMEOUT then
				expect(false, string.format("only %d of %d crafts after %d ticks (status %s)", n, CRAFTS, TIMEOUT, tostring(m.status)))
				finish()
			end
			return
		end
		local started = n + ((m.crafting_progress or 0) > 0 and 1 or 0)
		local n2 = m2.products_finished - st.done2
		local started2 = n2 + ((m2.crafting_progress or 0) > 0 and 1 or 0) - st.busy2
		local heavy = fluid("heavy-oil") + held(all, "heavy-oil")
		local want_heavy = st.heavy0 + HEAVY_OUT * (n + n2) - HEAVY_IN * (started + started2)
		expect(math.abs(heavy - want_heavy) < 0.05, string.format("heavy oil: %.2f in network, boxes and pipes, expected %.2f", heavy, want_heavy))
		local steam = fluid("steam") + held(all, "steam")
		local want_steam = st.steam0 - STEAM_IN * (started + started2)
		expect(math.abs(steam - want_steam) < 0.05, string.format("steam: %.2f, expected %.2f", steam, want_steam))
		--- (with pipes on the output the refinery pushes its heavy oil into them itself; the import bus takes from the box only)
		local imported = HEAVY_OUT * n - side_out()
		--- the refinery without pipes: its unfiltered import bus took the heavy oil it made (at most one craft's left in the box)
		local all2 = m2.products_finished
		local left2 = box_amount(m2, h2out)
		expect(all2 >= 2 and left2 <= HEAVY_OUT + 0.01, string.format("the unfiltered import bus left %.1f heavy oil in the output box "
			.. "of a refinery without pipes after %d crafts (status %s)", left2, all2, tostring(m2.status)))
		--- water: the tank and the chemical plant
		local tw = sc.wtank and sc.wtank.valid and held({ sc.wtank }, "water") or -1
		expect(not sc.wtank or tw > 0, "the export bus put no water into the storage tank (" .. serpent.line(sc.eb2 and sc.eb2.valid
			and remote.call(IO, "bus_info", sc.eb2), { comment = false }) .. ")")
		local cpnote = "no chemical plant recipe with water"
		if sc.cp and sc.cp.valid then
			local win, wsum, wout = box(sc.cp, "input", "water"), 0, 0
			for i = 1, sc.cp.fluids_count do
				local f = sc.cp.get_fluid(i)
				local p = sc.cp.get_fluid_box_prototype(i)
				if p and p.production_type == nil and p[1] then p = p[1] end
				if f and f.name == "water" then
					if p and p.production_type == "output" then wout = wout + f.amount else wsum = wsum + f.amount end
				end
			end
			expect(win ~= nil and wsum > 0, "the export bus put no water into the chemical plant (" .. tostring(sc.wr) .. ")")
			expect(win == nil or wsum <= sc.cp.get_fluid_capacity(win) + 0.01, "the chemical plant holds " .. wsum .. " water, above its box")
			expect(wout < 0.01, "water in an output box of the chemical plant: " .. wout)
			cpnote = string.format("%s: %.1f water in", sc.wr, wsum)
		end
		return finish(string.format("%s; the input side kept its %d heavy oil under the unfiltered import bus; Crafting Card: %s; full: "
			.. "%s; %d crafts after %d ticks, output side at most %.1f, %.1f heavy oil made left the output side; without pipes %d crafts, "
			.. "%.1f heavy oil left in the box; balance ok; tank %.1f water; %s",
			sc.recipe, PREFILL, st.deliver1, st.deliver2, n, tick - st.at, st.max_out, imported, all2, left2, tw, cpnote))
	end

	function T.running(check) check(storage.outbox882 and storage.outbox882.done, "a refinery with pipes, an unfiltered import bus") end

	return T
end
