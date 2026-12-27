--- Runtime test of me-network issue #897: which boxes of a crafting machine are outputs is asked of the machine as it stands,
--- never remembered per machine type. The boxes follow the recipe: box 2 of a chemical plant is the product's with one fluid
--- ingredient (sulfuric acid, lubricant) and the second ingredient's with two (sulfur), and the same holds for box 2 of an oil
--- refinery (basic and advanced oil processing). A kind remembered per entity name and index made an export bus leave out the
--- second ingredient of every such machine once a bus had filled one with a single fluid ingredient, and put fluid into the
--- output box in the other order (issue #880 again).
--- What was remembered depended on the first machine visited since the load, and other scenes have chemical plants and
--- refineries with buses. So every case has a machine type of its own (copies of the game's two, runtimemod's data-final-fixes),
--- which no bus visits before this scene does, by hand and in a known order; the recipes have the shape of the game's:
---   "one": water into light oil (chemical plant), crude oil into petroleum gas (refinery);
---   "two": water and petroleum gas into an iron plate (chemical plant), water and crude oil into heavy oil, light oil and
---          petroleum gas (refinery).
--- Checked, for both machines:
---   * "one" first, then "two": every ingredient box of the second machine fills, its output boxes stay empty;
---   * "two" first, then "one": the same, with the bus of "one" offering the product as well;
---   * one machine switched from "one" to "two" and back;
---   * after "one" also the other two callers of T.insert_fluid: a Crafting Card's delivery and an ME P2P Tunnel bring the
---     second ingredient of a "two";
---   * every machine crafts with its bus at work, and no output box holds more than the crafts made.
--- Loaded by control.lua: require("boxkind")(H) returns { setup, tick, running }.

local NET, IO, P2P = "gregtorio-me-network", "gregtorio-me-io", "gregtorio-me-p2p"
local BX, BY = 1120, 10
local START, TIMEOUT = 150, 900
local FREQ = 7020
local STOCK = 25000
local FLUIDS = { "water", "petroleum-gas", "crude-oil", "light-oil" }
local PRE = "zz-devcheck-897-"
local NORTH, SOUTH = { direction = defines.direction.north }, { direction = defines.direction.south }

--- per machine family: the filters of a bus for each recipe ("one" with its product, which must not go in)
local FILTERS = {
	plant = { one = { "fluid/light-oil", "fluid/water" }, two = { "fluid/petroleum-gas", "fluid/water" } },
	refinery = { one = { "fluid/petroleum-gas", "fluid/crude-oil" }, two = { "fluid/crude-oil", "fluid/water" } },
}
--- the machines, west to east: the family, the case (the machine type's last letter) and the recipe at the start; the buses
--- are visited in this order
local LIST = {
	{ "plant", "a", "one" }, { "plant", "a", "two" }, { "plant", "a", "two", card = true }, { "plant", "a", "two", p2p = true },
	{ "plant", "b", "two" }, { "plant", "b", "one" },
	{ "plant", "c", "one", switch = true },
	{ "refinery", "a", "one" }, { "refinery", "a", "two" },
	{ "refinery", "b", "two" }, { "refinery", "b", "one" },
	{ "refinery", "c", "one", switch = true },
}

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	local function usable()
		for _, d in ipairs(LIST) do
			if not (prototypes.entity[PRE .. d[1] .. "-" .. d[2]] and prototypes.recipe[PRE .. d[1] .. "-" .. d[3]]) then return false end
		end
		return true
	end

	--- the boxes of `m` as they are now: a list of { kind, filter, amount, capacity }
	local function boxes(m)
		local out = {}
		for i = 1, m.fluids_count do
			local p = m.get_fluid_box_prototype(i)
			if p and p.production_type == nil and p[1] then p = p[1] end
			local flt, f = m.get_fluid_filter(i), m.get_fluid(i)
			out[i] = { kind = p and p.production_type or "?", filter = flt and flt.name or "-", amount = f and f.amount or 0,
				capacity = m.get_fluid_capacity(i) }
		end
		return out
	end
	local function text(m)
		local out = {}
		for i, b in ipairs(boxes(m)) do out[i] = string.format("%s %s %.0f/%.0f", b.kind, b.filter, b.amount, b.capacity) end
		return table.concat(out, ", ")
	end

	function T.setup(s)
		local fails = {}
		local what = "boxkind"
		if not usable() then return fails end
		local width = 18 + 8 * #LIST
		for x = BX - 6, BX + width + 31, 32 do s.request_to_generate_chunks({ x, BY + 4 }, 1) end
		s.force_generate_chunk_requests()
		local tiles = {}
		for x = BX - 4, BX + width do
			for y = BY - 6, BY + 18 do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		power(s, fails, what, BX, BY)
		for x = BX + 12, BX + width - 6, 12 do power(s, fails, what, x, BY + 12) end
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local members = { ctrl }
		for i = 1, 2 do
			local d = H.me_drive(s, fails, what, BX + 8.5, BY - 4.5 + 4 * i, {}, "64k", true)
			members[#members + 1] = d
			for k = 2 * i - 1, 2 * i do
				local got = d and remote.call(NET, "store_fluid_in_drive", d, FLUIDS[k], STOCK)
				if got ~= STOCK then fails[#fails + 1] = what .. ": only " .. tostring(got) .. " " .. FLUIDS[k] .. " went into the drive" end
			end
		end
		local sc = { ctrl = ctrl, m = {}, bus = {} }
		for i, d in ipairs(LIST) do
			local x = BX + 8.5 + 8 * i
			local half = d[1] == "refinery" and 3 or 2
			local m = me_place(s, fails, what, PRE .. d[1] .. "-" .. d[2], x, BY + 4.5)
			if m then
				local r = PRE .. d[1] .. "-" .. d[3]
				m.force.recipes[r].enabled = true
				m.set_recipe(r)
			end
			sc.m[i] = m
			local b = me_place(s, fails, what, "me-export-bus", x, BY + 4.5 + half, NORTH)
			sc.bus[i] = b
			members[#members + 1] = b
			if d.p2p then
				sc.tin = me_place(s, fails, what, "me-fluid-p2p-tunnel", BX + 12.5, BY - 3.5, NORTH)
				sc.tout = me_place(s, fails, what, "me-fluid-p2p-tunnel", x, BY + 4.5 - half, SOUTH)
				members[#members + 1] = sc.tin
				members[#members + 1] = sc.tout
			end
		end
		H.me_connect(fails, what, members)
		storage.boxkind897_scene = sc
		return fails
	end

	function T.tick()
		local tick = game.tick
		local st = storage.boxkind897
		if tick < START or (st and st.done) then return end
		if not st then
			st = { problems = {}, phase = 1 }
			storage.boxkind897 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local function finish(note)
			st.done = true
			me_report("BOXKIND", "a bus asks the machine which boxes are outputs, by its recipe (issue #897)", problems, note or "")
		end
		if not usable() then return finish("nothing to check: no chemical plant and oil refinery with the fluids") end
		local sc = storage.boxkind897_scene
		local built = sc and sc.ctrl and sc.ctrl.valid and sc.tin and sc.tin.valid and sc.tout and sc.tout.valid
		for i = 1, #LIST do
			if not (built and sc.m[i] and sc.m[i].valid and sc.bus[i] and sc.bus[i].valid) then
				expect(false, "the entities were not built (" .. i .. ")")
				return finish()
			end
		end

		if st.phase == 1 then
			--- the scene's premise: box 2 is an output with "one" and an input with "two"
			for i, d in ipairs(LIST) do
				local b = boxes(sc.m[i])[2]
				expect(b and b.kind == (d[3] == "one" and "output" or "input"), string.format("%s %s: box 2 is not what the scene counts "
					.. "on (%s)", d[1], d[3], text(sc.m[i])))
			end
			if #problems > 0 then return finish() end
			--- right after visits (nothing crafted yet): every input box full, no output box touched
			local function filled(m, label)
				for _, b in ipairs(boxes(m)) do
					if b.kind == "output" then expect(b.amount < 0.001, label .. ": fluid in the output box of " .. b.filter .. " (" .. text(m) .. ")")
					else expect(b.amount > b.capacity - 0.01, label .. ": the input box of " .. b.filter .. " did not fill (" .. text(m) .. ")") end
				end
			end
			local function visit(i, recipe)
				remote.call(IO, "set_bus_filters", sc.bus[i], FILTERS[LIST[i][1]][recipe])
				for _ = 1, 2 do remote.call(IO, "step", sc.bus[i]) end
			end
			for i, d in ipairs(LIST) do
				local m = sc.m[i]
				local label = string.format("%s %s (type %s, no. %d)", d[1], d[3], d[2], i)
				if d.card then
					for _, f in ipairs({ "petroleum-gas", "water" }) do
						local took = remote.call(IO, "deliver", sc.bus[i], "fluid/" .. f, 1000)
						expect((took or 0) > 0, label .. ": a Crafting Card's delivery of " .. f .. " was not taken")
					end
					filled(m, label .. " by a Crafting Card")
					visit(i, d[3])
				elseif d.p2p then
					remote.call(IO, "set_bus_filters", sc.bus[i], { "fluid/water" })
					expect(remote.call(P2P, "set", sc.tin, FREQ, false) and remote.call(P2P, "set", sc.tout, FREQ, true), "the tunnels' frequency")
					local tank = remote.call(P2P, "part", sc.tin)
					expect(tank and tank.valid and tank.insert_fluid{ name = "petroleum-gas", amount = 100 } > 99, "no fluid in the input tunnel")
				else
					visit(i, d[3])
					filled(m, label)
					if d.switch then
						for _, recipe in ipairs({ "two", "one" }) do
							for k = 1, m.fluids_count do m.clear_fluid(k) end
							local r = PRE .. d[1] .. "-" .. recipe
							m.force.recipes[r].enabled = true
							m.set_recipe(r)
							visit(i, recipe)
							filled(m, label .. " switched to " .. recipe)
						end
					end
				end
			end
			st.done0 = {}
			for i = 1, #LIST do st.done0[i] = sc.m[i].products_finished end
			st.at, st.phase = tick, 2
			if #problems > 0 then return finish() end
			return
		end

		--- phase 2: the buses (and the tunnel) at work
		local least = math.huge
		for i, d in ipairs(LIST) do
			local m = sc.m[i]
			local n = m.products_finished - st.done0[i]
			if n < least then least = n end
			for _, p in pairs(m.get_recipe().products) do
				for _, b in ipairs(boxes(m)) do
					if p.type == "fluid" and b.kind == "output" and b.filter == p.name then
						expect(b.amount <= p.amount * n + 0.01, string.format("%s %s (no. %d): %.1f in the output box of %s after %d crafts", d[1], d[3],
							i, b.amount, p.name, n))
					end
				end
			end
		end
		if #problems > 0 then return finish() end
		if least < 1 then
			if tick > st.at + TIMEOUT then
				for i, d in ipairs(LIST) do
					local m = sc.m[i]
					expect(m.products_finished > st.done0[i], string.format("%s %s (type %s, no. %d%s) made nothing in %d ticks (%s)", d[1], d[3],
						d[2], i, d.p2p and ", gas by an ME P2P Tunnel" or "", TIMEOUT, text(m)))
				end
				finish()
			end
			return
		end
		return finish(string.format("%d machines, both orders, a recipe switched and back, a Crafting Card, an ME P2P Tunnel; all craft "
			.. "after %d ticks", #LIST, tick - st.at))
	end

	function T.running(check) check(storage.boxkind897 and storage.boxkind897.done, "a bus asks the machine which boxes are outputs") end

	return T
end
