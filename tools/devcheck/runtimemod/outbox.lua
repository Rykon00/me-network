--- Runtime test of me-network issue #880: no bus puts fluid into a crafting machine's output box. An oil refinery on coal
--- liquefaction (10 coal, 25 heavy oil and 50 steam into 90 heavy oil, 20 light oil and 10 petroleum gas: heavy oil is an
--- ingredient and a product) with an export bus of coal, heavy oil and steam on its south side and an import bus of light oil and
--- petroleum gas only on its north side; the network has the coal, heavy oil and steam in its drives.
--- LuaEntity.insert_fluid picks the box itself: once the heavy oil input box was full, the export bus's insert went on into the
--- heavy oil output box, above what the machine made, and the refinery stopped at "Output full" with nothing to drain it.
--- Checked:
---   * phase 1, one export visit by hand with the heavy oil input box full: the output boxes stay empty, nothing is taken from
---     the network; one visit of the import bus (filtered to light oil and petroleum gas) leaves a heavy oil output box as it is;
---   * phase 2, the buses at work for CRAFTS crafts: the heavy oil output box never holds more than the crafts since the start
---     made (90 each) and never more than its capacity, the refinery is never at a full output, the light oil and petroleum gas
---     reach the network; at the end heavy oil, steam, light oil and petroleum gas add up (network and boxes) to what the
---     crafts used and made: nothing duplicated or lost.
--- Where the game's recipe is gone (Gregtorio Continued) the same recipe under a name of its own (runtimemod's
--- data-final-fixes); without the refinery: nothing to check.
--- Loaded by control.lua: require("outbox")(H) returns { setup, tick, running, on_tick }.

local NET, IO = "gregtorio-me-network", "gregtorio-me-io"
local BX, BY = 1120, -100
local START, TIMEOUT = 150, 1000
--- the game's coal liquefaction, else the same recipe under a name of its own (runtimemod's data-final-fixes: Gregtorio Continued
--- removes the game's)
local RECIPES, REFINERY = { "coal-liquefaction", "zz-devcheck-880-liquefaction" }, "oil-refinery"
local CRAFTS = 2
local HEAVY, STEAM, COAL = 2000, 2000, 50
local HEAVY_IN, HEAVY_OUT, LIGHT_OUT, GAS_OUT, STEAM_IN = 25, 90, 20, 10, 50
local NORTH, SOUTH = { direction = defines.direction.north }, { direction = defines.direction.south }

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	--- the recipe to use (nil: nothing to check)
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

	--- the box of machine `m` of production type `kind` whose filter is `name`
	local function box(m, kind, name)
		for i = 1, m.fluids_count do
			local p = m.get_fluid_box_prototype(i)
			if p and p.production_type == nil and p[1] then p = p[1] end
			local f = m.get_fluid_filter(i)
			if p and p.production_type == kind and f and f.name == name then return i end
		end
		return nil
	end
	local function amount(m, i)
		local f = i and m.get_fluid(i)
		return f and f.amount or 0
	end

	function T.setup(s)
		local fails = {}
		local what = "outbox"
		local recipe = usable()
		if not recipe then return fails end
		local tiles = {}
		for x = BX - 4, BX + 24 do
			for y = BY - 8, BY + 14 do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		power(s, fails, what, BX, BY)
		power(s, fails, what, BX + 12, BY + 10)
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, { coal = COAL })
		local tank = H.me_drive(s, fails, what, BX + 8.5, BY + 3.5, {}, "64k", true)
		if tank then
			for name, n in pairs({ ["heavy-oil"] = HEAVY, steam = STEAM }) do
				local got = remote.call(NET, "store_fluid_in_drive", tank, name, n)
				if got ~= n then fails[#fails + 1] = what .. ": only " .. tostring(got) .. " " .. name .. " went into the drive" end
			end
		end
		local m = me_place(s, fails, what, REFINERY, BX + 16.5, BY + 4.5)
		local eb = me_place(s, fails, what, "me-export-bus", BX + 16.5, BY + 7.5, NORTH)
		local ib = me_place(s, fails, what, "me-import-bus", BX + 16.5, BY + 1.5, SOUTH)
		if m then
			m.force.recipes[recipe].enabled = true
			m.set_recipe(recipe)
		end
		H.me_connect(fails, what, { ctrl, drive, tank, eb, ib })
		if ib then remote.call(IO, "set_bus_filters", ib, { "fluid/light-oil", "fluid/petroleum-gas" }) end
		storage.outbox880_scene = { ctrl = ctrl, m = m, eb = eb, ib = ib }
		storage.outbox880_recipe = recipe
		return fails
	end

	function T.tick()
		local tick = game.tick
		local st = storage.outbox880
		if tick < START or (st and st.done) then return end
		if not st then
			st = { problems = {}, phase = 1 }
			storage.outbox880 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local function finish(note)
			st.done = true
			me_report("OUTBOX", "no bus fills a machine's fluid output box (issue #880)", problems, note or "")
		end
		if not usable() then return finish("nothing to check: no oil refinery with coal liquefaction") end
		local sc = storage.outbox880_scene
		for _, k in ipairs({ "ctrl", "m", "eb", "ib" }) do
			if not (sc and sc[k] and sc[k].valid) then
				expect(false, "the entities were not built (" .. k .. ")")
				return finish()
			end
		end
		local m = sc.m
		local function fluid(name) return remote.call(NET, "fluid_count", sc.ctrl, name) end
		local hin, hout, sin = box(m, "input", "heavy-oil"), box(m, "output", "heavy-oil"), box(m, "input", "steam")
		local lout, gout = box(m, "output", "light-oil"), box(m, "output", "petroleum-gas")
		if not (hin and hout and sin and lout and gout) then
			expect(false, "the refinery's boxes were not found: " .. serpent.line({ hin, hout, sin, lout, gout }))
			return finish()
		end
		local function held()
			local out = {}
			for i = 1, m.fluids_count do
				local f = m.get_fluid(i)
				local p = m.get_fluid_box_prototype(i)
				if p and p.production_type == nil and p[1] then p = p[1] end
				if f then out[#out + 1] = (p and p.production_type or "?") .. " " .. f.name .. " " .. string.format("%.1f", f.amount) end
			end
			return table.concat(out, ", ")
		end

		if st.phase == 1 then
			--- one export visit by hand with the heavy oil input box full
			local cap = m.get_fluid_capacity(hin)
			m.set_fluid(hin, { name = "heavy-oil", amount = cap })
			local before = fluid("heavy-oil")
			remote.call(IO, "set_bus_filters", sc.eb, { "fluid/heavy-oil" })
			remote.call(IO, "step", sc.eb)
			local after = fluid("heavy-oil")
			st.phase1 = string.format("input box %d of %d, output box %.1f, network %.1f -> %.1f", amount(m, hin), cap, amount(m, hout),
				before, after)
			expect(amount(m, hout) < 0.001, "the export bus put heavy oil into the output box: " .. st.phase1 .. " (" .. held() .. ")")
			expect(math.abs(after - before) < 0.001, "an export into a full input box took heavy oil from the network: " .. st.phase1)
			expect(math.abs(amount(m, hin) - cap) < 0.001, "the input box changed: " .. st.phase1)
			--- one import visit with heavy oil in the output box: the import bus takes only light oil and petroleum gas
			m.set_fluid(hout, { name = "heavy-oil", amount = 50 })
			remote.call(IO, "step", sc.ib)
			expect(math.abs(amount(m, hout) - 50) < 0.001, "the import bus changed the heavy oil output box: " .. amount(m, hout))
			--- phase 2: the buses at work from empty boxes
			for i = 1, m.fluids_count do m.clear_fluid(i) end
			st.heavy0, st.steam0, st.light0, st.gas0 = fluid("heavy-oil"), fluid("steam"), fluid("light-oil"), fluid("petroleum-gas")
			st.done0, st.at, st.max_out, st.full_ticks = m.products_finished, tick, 0, 0
			remote.call(IO, "set_bus_filters", sc.eb, { "coal", "fluid/heavy-oil", "fluid/steam" })
			st.phase = 2
			return
		end
		local n = m.products_finished - st.done0
		local out = amount(m, hout)
		if out > st.max_out then st.max_out = out end
		expect(out <= HEAVY_OUT * n + 0.001, string.format("tick %d: the heavy oil output box holds %.1f after %d craft(s) (%s)", tick,
			out, n, held()))
		expect(out <= m.get_fluid_capacity(hout) + 0.001, string.format("tick %d: the heavy oil output box holds %.1f, above its "
			.. "capacity %.1f", tick, out, m.get_fluid_capacity(hout)))
		if #problems > 0 then return finish() end
		if n < CRAFTS then
			if tick > st.at + TIMEOUT then
				expect(false, string.format("only %d of %d crafts after %d ticks (status %s, %s)", n, CRAFTS, TIMEOUT,
					tostring(m.status), held()))
				finish()
			end
			return
		end
		--- the crafts' balance: one more craft has taken its ingredients when the refinery is crafting
		local started = n + ((m.crafting_progress or 0) > 0 and 1 or 0)
		local function sum(name, i, j)
			local v = fluid(name) + amount(m, i)
			if j then v = v + amount(m, j) end
			return v
		end
		local heavy = sum("heavy-oil", hin, hout)
		local want_heavy = st.heavy0 + HEAVY_OUT * n - HEAVY_IN * started
		expect(math.abs(heavy - want_heavy) < 0.01, string.format("heavy oil: %.2f in network and boxes, expected %.2f", heavy, want_heavy))
		local steam = sum("steam", sin)
		local want_steam = st.steam0 - STEAM_IN * started
		expect(math.abs(steam - want_steam) < 0.01, string.format("steam: %.2f, expected %.2f", steam, want_steam))
		local light = sum("light-oil", lout) - st.light0
		local gas = sum("petroleum-gas", gout) - st.gas0
		expect(math.abs(light - LIGHT_OUT * n) < 0.01 and math.abs(gas - GAS_OUT * n) < 0.01, string.format("light oil %.2f and petroleum "
			.. "gas %.2f after %d crafts, expected %d and %d", light, gas, n, LIGHT_OUT * n, GAS_OUT * n))
		expect(fluid("light-oil") - st.light0 > 0.001, "no light oil reached the network")
		expect(st.full_ticks == 0, "the refinery was at a full output for " .. st.full_ticks .. " ticks")
		return finish(string.format("%s; phase 1: %s; %d crafts after %d ticks, the heavy oil output box held at most %.1f (%s)",
			storage.outbox880_recipe, st.phase1, n, tick - st.at, st.max_out, held()))
	end

	--- every tick of phase 2: the refinery at a full output (the buses run in me-network's on_tick)
	function T.on_tick()
		local st = storage.outbox880
		if not (st and st.phase == 2 and not st.done) then return end
		local m = storage.outbox880_scene and storage.outbox880_scene.m
		if not (m and m.valid) then return end
		if m.status == defines.entity_status.full_output then st.full_ticks = (st.full_ticks or 0) + 1 end
	end

	function T.running(check) check(storage.outbox880 and storage.outbox880.done, "no bus fills a machine's fluid output box") end

	return T
end
