--- Runtime test of me-network issue #917 (reported by Sunken): processing patterns with a fluid ingredient at a furnace. Since
--- Gregtorio #560 the machines of its ore line are furnaces with one input fluid box, and a provider refused each of them for
--- such a pattern ("No usable fluid box"). One network with an ore and the fluids of runtimemod's data.lua, three Crafting
--- CPUs and furnaces of data.lua, each at a pattern provider of its own:
---   * C, a stand-in of Gregtorio's Industrial Centrifuge: 1000 air -> 390 nitrogen + 100 oxygen in 8 ticks, its box holds one
---     craft. The pattern names its recipe. A job of AIR_RUNS crafts ends with exact amounts, both products come out of the
---     unconnected output boxes, and it takes less than one job step (20 ticks) per craft: the machine is fed while it works.
---   * W, a stand-in of an ore washer: 1 ore + 100 water -> 1 dust. The pattern is written by hand (no recipe). Another fluid lies
---     in its box (oxygen, 500, as from a pipe that is gone): it goes into the network, the job runs, every amount is exact.
---   * a second job at W is cancelled while it crafts: the ore, the water and the dust add up.
---   * refused: C's pattern at a machine with a pipe on its input box ("fluid-pipes"); two fluid ingredients, more fluid than the
---     box, a furnace without fluid boxes, a furnace whose only fluid box is its fuel's (steam), all "fluid-box"; a crafting
---     pattern ("furnace"). Accepted: a pipe on an output box only (the products come back elsewhere).
---   * with Gregtorio: Basic Air Centrifuging in an Industrial Centrifuge (IV) and a washing recipe in an Ore Washer (IV).
--- Loaded by control.lua: require("furnacefluid")(H) returns { setup, tick, running }.

local NET, AC = "gregtorio-me-network", "gregtorio-me-autocraft"
local BX, BY = 1180, 40                  -- (outside the cleared test area: its own ground)
local START, TIMEOUT = 700, 500         -- (late: its jobs would take turns with the timed jobs of feeding.lua)
local P = "zz-devcheck-917-"
local AIR, NITROGEN, OXYGEN, WATER = "fluid/" .. P .. "air", "fluid/" .. P .. "nitrogen", "fluid/" .. P .. "oxygen", "fluid/" .. P .. "water"
local ORE, DUST = P .. "ore", P .. "dust"
local AIR_RUNS, WASH_RUNS, STRAY = 12, 40, 500
local AIR_STOCK, WATER_STOCK, ORE_STOCK = 20000, 10000, 100
local GT = { { machine = "iv-industrial-centrifuge", recipe = "basic-air-centrifuging", runs = 6 },
	{ machine = "iv-ore-washer", recipe = "crushed-platinum-washing", runs = 6 } }

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	local function row(key, amount) return { key = key, amount = amount } end
	local function processing(inputs, outputs, recipe) return { kind = "processing", recipe = recipe, inputs = inputs, outputs = outputs } end
	local function key_of(i) return i.type == "fluid" and "fluid/" .. i.name or i.name end

	--- a processing pattern of a whole recipe
	local function recipe_pattern(name)
		local r = prototypes.recipe[name]
		local def = processing({}, {}, name)
		for _, i in pairs(r.ingredients) do def.inputs[#def.inputs + 1] = row(key_of(i), i.amount) end
		for _, p in pairs(r.products) do
			if p.amount and (p.probability or 1) == 1 then def.outputs[#def.outputs + 1] = row(key_of(p), p.amount) end
		end
		return def
	end

	function T.setup(s)
		local fails = {}
		local what = "furnace fluids 917"
		local tiles = {}
		for x = BX - 4, BX + 62 do
			for y = BY - 8, BY + 36 do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		for _, e in pairs(s.find_entities_filtered{ area = { { BX - 4, BY - 8 }, { BX + 62, BY + 36 } }, force = { "neutral", "enemy" } }) do
			if e.type ~= "resource" then e.destroy() end
		end
		local function place(name, x, y, extra) return me_place(s, fails, what, name, BX + x, BY + y, extra) end
		local members = {}
		local function provider(x, y, ...)
			local p = place("me-pattern-provider", x, y)
			if p then H.give_patterns(p, { ... }, fails) end
			members[#members + 1] = p
			return p
		end
		power(s, fails, what, BX, BY)
		local ctrl = place("me-network-controller", 7, 0)
		local items = { [ORE] = ORE_STOCK }
		local fluids = { [P .. "air"] = AIR_STOCK, [P .. "water"] = WATER_STOCK }
		local gt = {}
		for _, g in ipairs(GT) do
			if prototypes.entity[g.machine] and prototypes.recipe[g.recipe] then
				gt[#gt + 1] = { machine = g.machine, recipe = g.recipe, runs = g.runs, def = recipe_pattern(g.recipe) }
				for _, i in pairs(prototypes.recipe[g.recipe].ingredients) do
					local t = i.type == "fluid" and fluids or items
					t[i.name] = (t[i.name] or 0) + i.amount * g.runs + (i.type == "fluid" and 100 or 0)
				end
			end
		end
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, items)
		local tank = H.me_drive(s, fails, what, BX + 8.5, BY + 3.5, {}, "64k", true)
		if tank then
			for name, n in pairs(fluids) do
				local got = remote.call(NET, "store_fluid_in_drive", tank, name, n)
				if got ~= n then fails[#fails + 1] = what .. ": only " .. tostring(got) .. " " .. name .. " went into the drive" end
			end
		end
		members[1], members[2], members[3] = ctrl, drive, tank
		for i = 0, 4 do members[#members + 1] = H.place_cpu(s, fails, what, BX + 12 + 3 * i, BY + 4) end

		--- (a machine's centre is at x, BY + 15.5, its provider above it, its input box's pipe connection at x - 1 above, those
		--- of the output boxes at x - 1 and x + 1 below)
		local air = processing({ row(AIR, 1000) }, { row(NITROGEN, 390), row(OXYGEN, 100) }, P .. "air")
		local c = place(P .. "centrifuge", 15.5, 15.5)
		local pc = provider(15.5, 13.5, air)
		local w = place(P .. "washer", 21.5, 15.5)
		if w then w.set_fluid(1, { name = P .. "oxygen", amount = STRAY }) end
		local pw = provider(21.5, 13.5, processing({ row(ORE, 1), row(WATER, 100) }, { row(DUST, 1) }))
		local expected = {}
		local function look(name, x, want, def, pipe_y)
			place(name, x, 15.5)
			if pipe_y then place("pipe", x - 1, pipe_y) end
			expected[#expected + 1] = { p = provider(x, 13.5, table.unpack(def)), want = want }
		end
		--- (made of a fluid no other pattern makes, so no job takes them)
		local other = { row("fluid/" .. P .. "other", 1) }
		look(P .. "centrifuge", 27.5, { "fluid-pipes" }, { processing({ row(AIR, 1000) }, other) }, 13.5)
		look(P .. "centrifuge", 33.5, { "fluid-box", "fluid-box", "furnace" }, { processing({ row(AIR, 100), row(WATER, 100) }, other),
			processing({ row(AIR, 1001) }, other), { kind = "crafting", recipe = P .. "air" } })
		look(P .. "dry", 39.5, { "fluid-box" }, { processing({ row(AIR, 100) }, other) })
		look(P .. "steam", 45.5, { "fluid-box" }, { processing({ row("fluid/steam", 10) }, other) })
		look(P .. "centrifuge", 51.5, { true }, { processing({ row(AIR, 1000) }, other) }, 17.5)

		if gt[1] then
			local eei = place("electric-energy-interface", 14, 28)
			if eei then eei.electric_buffer_size = 1e11 eei.power_production = 1e10 eei.energy = 1e11 end
			place("substation", 20, 22)
			place("substation", 32, 22)
			for i, g in ipairs(gt) do
				local proto = prototypes.entity[g.machine]
				local x, h = 14 + 12 * i, proto.tile_height
				g.e = place(g.machine, x + (proto.tile_width % 2) / 2, 25 + h / 2)
				if g.e then g.e.force.recipes[g.recipe].enabled = true end
				g.p = provider(x + 0.5, 24.5, g.def)
			end
		end
		H.me_connect(fails, what, members)
		storage.furnacefluid917_scene = { ctrl = ctrl, c = c, w = w, pc = pc, pw = pw, expected = expected, gt = gt }
		return fails
	end

	function T.tick()
		local tick = game.tick
		local st = storage.furnacefluid917
		if tick < START or (st and st.done) then return end
		if not st then
			st = { problems = {}, jobs = {} }
			storage.furnacefluid917 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local function finish(note)
			st.done = true
			me_report("FURNACEFLUID", "processing patterns with a fluid at a furnace (issue #917)", problems, note or "")
		end
		local sc = storage.furnacefluid917_scene
		for _, k in ipairs({ "ctrl", "c", "w", "pc", "pw" }) do
			if not (sc and sc[k] and sc[k].valid) then
				expect(false, "entities missing: " .. k)
				return finish()
			end
		end
		local function count(key)
			local f = key:match("^fluid/(.+)$")
			if f then return remote.call(NET, "fluid_count", sc.ctrl, f) end
			return remote.call(NET, "count", sc.ctrl, key)
		end
		local function near(a, b) return math.abs(a - b) < 0.02 end
		local function start(name, key, n)
			local id, why = remote.call(AC, "start", sc.ctrl, key, n)
			expect(id ~= nil, "the job " .. name .. " did not start: " .. serpent.line(why, { comment = false }))
			if id then st.jobs[#st.jobs + 1] = { id = id, name = name, at = tick } end
			return id
		end

		if not st.phase then
			local function status(p, slot)
				local info = remote.call(AC, "provider_info", p)
				return info and info.slots[slot] or {}
			end
			local list = { { p = sc.pc, want = { true } }, { p = sc.pw, want = { true } } }
			for _, e in ipairs(sc.expected) do list[#list + 1] = e end
			for _, g in ipairs(sc.gt) do list[#list + 1] = { p = g.p, want = { true } } end
			for i, e in ipairs(list) do
				for slot, want in ipairs(e.want) do
					local sl = status(e.p, slot)
					local is
					if sl.ok then is = true else is = sl.reason end
					expect(is == want, "provider " .. i .. ", pattern " .. slot .. ": " .. tostring(is) .. ", expected " .. tostring(want))
				end
			end
			start("air", NITROGEN, AIR_RUNS * 390)
			start("wash", DUST, WASH_RUNS)
			for _, g in ipairs(sc.gt) do
				g.before = count(g.def.outputs[1].key)
				start(g.recipe, g.def.outputs[1].key, g.def.outputs[1].amount * g.runs)
			end
			st.phase = "run"
			if #problems > 0 then return finish() end
			return
		end

		if st.phase == "cancel" and tick >= st.cancel_at and not st.cancelled then
			st.crafting = sc.w.is_crafting()
			remote.call(AC, "cancel", st.jobs[#st.jobs].id)
			st.cancelled = true
		end
		local open = 0
		for _, job in ipairs(st.jobs) do
			if not job.took then
				local j = remote.call(AC, "job", job.id) or {}
				if j.status == "done" or (st.cancelled and j.status == "cancelled") then
					job.took = tick - job.at
				elseif j.status == "failed" or j.status == "cancelled" or tick > job.at + TIMEOUT then
					expect(false, "job " .. job.name .. ": " .. serpent.line({ j.status, j.reason, j.done, j.total, j.wait, j.problem },
						{ comment = false }))
					return finish()
				else
					open = open + 1
				end
			end
		end
		if open > 0 then return end
		if st.phase == "run" then
			local function amount(key, want) expect(near(count(key), want), key .. ": " .. count(key) .. ", expected " .. want) end
			amount(AIR, AIR_STOCK - AIR_RUNS * 1000)
			amount(NITROGEN, AIR_RUNS * 390)
			amount(OXYGEN, AIR_RUNS * 100 + STRAY)
			amount(WATER, WATER_STOCK - WASH_RUNS * 100)
			amount(ORE, ORE_STOCK - WASH_RUNS)
			amount(DUST, WASH_RUNS)
			expect(st.jobs[1].took < AIR_RUNS * 20, "the air job took " .. st.jobs[1].took .. " ticks for " .. AIR_RUNS
				.. " crafts of 8 ticks: the furnace is fed once per job step only")
			for _, g in ipairs(sc.gt) do
				for _, o in ipairs(g.def.outputs) do
					expect(count(o.key) + 0.02 >= o.amount * g.runs, g.recipe .. ": " .. count(o.key) .. " " .. o.key)
				end
				expect(g.e.products_finished == g.runs, g.recipe .. ": " .. g.e.products_finished .. " crafts, expected " .. g.runs)
			end
			for _, e in ipairs({ sc.c, sc.w }) do
				local left = 0
				for _, n in pairs(e.get_fluid_contents()) do left = left + n end
				expect(left < 0.01, "fluid left in " .. e.name .. ": " .. left)
			end
			if #problems > 0 then return finish() end
			start("cancelled", DUST, WASH_RUNS)
			st.phase, st.cancel_at = "cancel", tick + 70
			return
		end
		local made = count(DUST) - WASH_RUNS
		expect(st.crafting, "the washer was not crafting when its job was cancelled")
		expect(made > 0 and made < WASH_RUNS, made .. " dust made before the cancel")
		expect(count(ORE) == ORE_STOCK - WASH_RUNS - made, "ore after the cancel: " .. count(ORE) .. ", " .. made .. " dust made")
		expect(near(count(WATER), WATER_STOCK - (WASH_RUNS + made) * 100), "water after the cancel: " .. count(WATER) .. ", " .. made
			.. " dust made")
		local gt = ""
		for i, g in ipairs(sc.gt) do gt = gt .. ", " .. g.recipe .. " x" .. g.runs .. " in " .. st.jobs[2 + i].took .. " ticks" end
		return finish(string.format("%d crafts of a fluid into two in %d ticks, %d of an item and a fluid in %d, a cancelled job, "
			.. "every amount exact; pipes, two fluids, a small box, no box and a fuel box refused%s", AIR_RUNS, st.jobs[1].took,
			WASH_RUNS, st.jobs[2].took, gt))
	end

	function T.running(check) check(storage.furnacefluid917 and storage.furnacefluid917.done, "processing patterns with a fluid at a furnace") end

	return T
end
