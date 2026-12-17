--- Runtime test of me-network issue #861: a crafting pattern of a recipe with two fluid products of different amounts, at
--- a machine with more output boxes than the recipe has fluid products. The engine sizes each output box by its own
--- product (issue #821), so the box of the smaller product and the unused boxes are smaller than the larger product; the
--- pattern check compared every output box with the largest product and refused the machine ("No usable fluid box"), and
--- the batch limits divided every box by it as well. The real case is Gregtorio's Bio Diesel with Ethanol (5400 bio diesel
--- and 900 glycerol) in an HV Large Chemical Reactor (four output boxes). One network with water in a fluid drive, iron
--- plates, two Crafting CPUs and the four-in, four-out machine of runtimemod's data.lua next to a pattern provider,
--- without a recipe; its crafting pattern (data-final-fixes.lua): 900 water + 1 iron plate -> 5400 crude oil + 900 heavy oil.
--- Checked: the pattern is accepted; a job of RUNS crafts' crude oil ends; once the recipe is set, the heavy oil's box holds
--- less than the crude oil of one craft (else the test would not show the issue); the water used, the crude oil and the
--- heavy oil made are exact; nothing is left in the machine.
--- Without the recipe (another mod took the vanilla items or fluids): nothing to check.
--- Loaded by control.lua: require("fluidpair")(H) returns { setup, tick, running }.

local NET, AC = "gregtorio-me-network", "gregtorio-me-autocraft"
local BX, BY = 1000, -100
local START, TIMEOUT = 150, 900
local MACHINE, RECIPE = "zz-devcheck-861-reactor", "zz-devcheck-861-pair"
local BIG, SMALL, WATER_PER = 5400, 900, 900
local RUNS = 6
local WATER = RUNS * WATER_PER + 300

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	local function usable()
		return prototypes.recipe[RECIPE] and prototypes.entity[MACHINE] and true
	end

	function T.setup(s)
		local fails = {}
		local what = "fluidpair"
		if not usable() then return fails end
		local tiles = {}
		for x = BX - 4, BX + 20 do
			for y = BY - 8, BY + 14 do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		power(s, fails, what, BX, BY)
		me_place(s, fails, what, "substation", BX + 10, BY + 9)
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local drive = me_drive(s, fails, what, BX + 8.5, BY - 0.5, { ["iron-plate"] = RUNS })
		local tank = me_drive(s, fails, what, BX + 8.5, BY + 3.5, {}, "64k", true)
		if tank then
			local got = remote.call(NET, "store_fluid_in_drive", tank, "water", WATER)
			if got ~= WATER then fails[#fails + 1] = what .. ": only " .. tostring(got) .. " water went into the drive" end
		end
		local cpu1 = place_cpu(s, fails, what, BX + 11, BY)
		local cpu2 = place_cpu(s, fails, what, BX + 11, BY + 4)
		local pa = me_place(s, fails, what, "me-pattern-provider", BX + 14.5, BY + 5.5)
		local m = me_place(s, fails, what, MACHINE, BX + 14.5, BY + 7.5)
		if pa then give_patterns(pa, { { kind = "crafting", recipe = RECIPE } }, fails) end
		me_connect(fails, what, { ctrl, drive, tank, cpu1, cpu2, pa })
		storage.fluidpair861_scene = { ctrl = ctrl, m = m, pa = pa }
		return fails
	end

	function T.tick()
		local tick = game.tick
		local st = storage.fluidpair861
		if tick < START or (st and st.done) then return end
		if not st then
			st = { problems = {}, phase = "start" }
			storage.fluidpair861 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local function finish(note)
			st.done = true
			me_report("FLUIDPAIR", "two fluid products of different amounts (issue #861)", problems, note or "")
		end
		if not usable() then return finish("nothing to check: no machine or recipe of the test") end
		local sc = storage.fluidpair861_scene
		if not (sc and sc.ctrl and sc.ctrl.valid and sc.m and sc.m.valid and sc.pa and sc.pa.valid) then
			expect(false, "entities missing")
			return finish()
		end
		local function count(name) return remote.call(NET, "count", sc.ctrl, name) end
		local function fluid(name) return remote.call(NET, "fluid_count", sc.ctrl, name) end

		if st.phase == "start" then
			expect(not sc.m.get_recipe(), "the machine has a recipe before the job")
			local info = remote.call(AC, "provider_info", sc.pa)
			local sl = info and info.slots[1] or {}
			expect(sl.ok and not sl.reason, "the pattern with two fluid products is refused: " .. serpent.line({ sl.ok, sl.reason }))
			expect(math.abs(fluid("water") - WATER) < 0.01, "the stock: " .. fluid("water") .. " water")
			local id, why = remote.call(AC, "start", sc.ctrl, "fluid/crude-oil", RUNS * BIG)
			expect(id ~= nil, "the job did not start: " .. tostring(why))
			if not id then return finish() end
			st.job, st.at, st.phase = id, tick, "run"
			return
		end
		if st.phase ~= "run" then return end
		--- the sizes the engine gave the output boxes once the recipe is set: the heavy oil's box must be smaller than one
		--- craft's crude oil, or the test would pass without the fix
		if sc.m.get_recipe() and not st.small_box then
			local m = sc.m
			for i = 1, m.fluids_count do
				local p = m.get_fluid_box_prototype(i)
				if p and p.production_type == nil and p[1] then p = p[1] end
				local f = m.get_fluid_filter(i)
				if p and p.production_type == "output" and f and f.name == "heavy-oil" then
					st.small_box = m.has_fluid_segment(i) and m.get_fluid_segment_capacity(i) or m.get_fluid_capacity(i)
				end
			end
			st.small_box = st.small_box or -1
		end
		local j = remote.call(AC, "job", st.job) or {}
		if j.status == "failed" or j.status == "cancelled" or tick > st.at + TIMEOUT then
			expect(false, "job " .. tostring(st.job) .. ": " .. serpent.line({ j.status, j.reason, j.done, j.total, j.wait, j.problem },
				{ comment = false }))
			return finish()
		end
		if j.status ~= "done" then return end
		expect(st.small_box and st.small_box > 0 and st.small_box < BIG, "the heavy oil's output box (filter heavy-oil) holds "
			.. tostring(st.small_box) .. ", the test needs less than " .. BIG)
		expect(math.abs(fluid("water") - (WATER - RUNS * WATER_PER)) < 0.01 and count("iron-plate") == 0, "after the job: "
			.. fluid("water") .. " water, expected " .. (WATER - RUNS * WATER_PER) .. "; " .. count("iron-plate") .. " iron plates")
		expect(math.abs(fluid("crude-oil") - RUNS * BIG) < 0.01, "crude oil after the job: " .. fluid("crude-oil") .. ", expected "
			.. RUNS * BIG)
		expect(math.abs(fluid("heavy-oil") - RUNS * SMALL) < 0.01, "heavy oil after the job: " .. fluid("heavy-oil") .. ", expected "
			.. RUNS * SMALL)
		local left = 0
		for _, n in pairs(sc.m.get_fluid_contents()) do left = left + n end
		expect(left < 0.01, "fluid left in the machine: " .. left)
		return finish(string.format("a crafting pattern of %d crude oil and %d heavy oil accepted at a machine with four output "
			.. "boxes (the heavy oil's holds %d); %d crafts made, every amount exact", BIG, SMALL, st.small_box or -1, RUNS))
	end

	function T.running(check) check(storage.fluidpair861 and storage.fluidpair861.done, "two fluid products of different amounts") end

	return T
end
