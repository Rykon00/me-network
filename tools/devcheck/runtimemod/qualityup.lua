--- Runtime test of me-network issue #842: products that a machine with quality modules makes in a higher quality than the
--- pattern names. One network with iron and copper plates, stone and two wood, five Crafting CPUs and five jobs at once;
--- the machines are assembling machines 3 with runtimemod's quality module of 100 % (data-final-fixes: every product one
--- quality up) and quick recipes of vanilla items:
---   * P, a processing pattern into a machine (1 iron plate -> 1 gear, its recipe named): the uncommon gears count for the
---     pattern's row (the job does not wait for outputs that never come), the job tops up the shortfall from the stock (the
---     test takes the module out then), ends done with 4 normal gears and the upgraded ones in the network;
---   * A, a processing pattern into a chest (1 stone -> 1 stone brick): the test plays the machine and puts the bricks into
---     the network, one of the first five uncommon; the network counts that key as awaited, the job takes it into its pool
---     (N.on_arrival), tops up one run and ends done with 5 normal bricks and the uncommon one in the network;
---   * F, a crafting pattern (1 iron plate -> 1 iron stick): the job tops up the sticks that came uncommon, ends with 4;
---   * C, a chain: copper cable in the machine with the module, electronic circuits (2 cables) in one without: the cables
---     come uncommon, the circuit step lacks them and the network has none, so the cable step gets more runs (the
---     intermediate's top-up); the job ends with its circuit;
---   * S, a crafting pattern (1 wood -> 1 wooden chest) with the module kept and no wood left for more runs: the job ends
---     done at once (not stalled, not failed) and says that it made 0 of 2, the 2 upgraded chests in the network.
--- Without the quality mod or the recipes: nothing to check.
--- Loaded by control.lua: require("qualityup")(H) returns { setup, tick, running }.

local NET, AC = "gregtorio-me-network", "gregtorio-me-autocraft"
local BX, BY = 300, -110                -- (inside the cleared test area, TEST_RADIUS of control.lua; clear of the other tests)
local START, TIMEOUT = 180, 1200
local MODULE = "zz-devcheck-quality-module"
local CASES = {
	P = { x = 14.5, item = "iron-gear-wheel", amount = 4, module = true, remove = true,
		pattern = { kind = "processing", inputs = { { key = "iron-plate", amount = 1 } }, outputs = { { key = "iron-gear-wheel", amount = 1 } },
			recipe = "zz-devcheck-qu-gear" } },
	F = { x = 19.5, item = "iron-stick", amount = 4, module = true, remove = true,
		pattern = { kind = "crafting", recipe = "zz-devcheck-qu-stick" } },
	C = { x = 24.5, item = "electronic-circuit", amount = 1, module = true, remove = true, by = "copper-cable",
		pattern = { kind = "crafting", recipe = "zz-devcheck-qu-cable" } },
	C2 = { x = 29.5, pattern = { kind = "crafting", recipe = "zz-devcheck-qu-circuit" } },
	S = { x = 34.5, item = "wooden-chest", amount = 2, module = true,
		pattern = { kind = "crafting", recipe = "zz-devcheck-qu-chest" } },
	A = { x = 39.5, item = "stone-brick", amount = 5, chest = true,
		pattern = { kind = "processing", inputs = { { key = "stone", amount = 1 } }, outputs = { { key = "stone-brick", amount = 1 } } } },
}
local ORDER = { "P", "F", "C", "S", "A" }
local RECIPES = { "zz-devcheck-qu-gear", "zz-devcheck-qu-stick", "zz-devcheck-qu-cable", "zz-devcheck-qu-circuit", "zz-devcheck-qu-chest" }

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	local function usable()
		if not (prototypes.item[MODULE] and prototypes.quality["uncommon"]) then return false end
		for _, r in ipairs(RECIPES) do if not prototypes.recipe[r] then return false end end
		return true
	end

	function T.setup(s)
		local fails = {}
		local what = "quality upgrades"
		if not usable() then return fails end
		local tiles = {}
		for x = BX - 4, BX + 44 do
			for y = BY - 4, BY + 16 do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		power(s, fails, what, BX, BY)
		me_place(s, fails, what, "substation", BX + 18, BY + 8)
		me_place(s, fails, what, "substation", BX + 34, BY + 8)
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local drive = me_drive(s, fails, what, BX + 8.5, BY - 0.5,
			{ ["iron-plate"] = 100, ["copper-plate"] = 50, stone = 20, wood = 2 }, "16k")
		local members = { ctrl, drive }
		for i = 0, 4 do members[#members + 1] = place_cpu(s, fails, what, BX + 11 + 3 * i, BY + 4) end
		local scene = { ctrl = ctrl }
		for name, c in pairs(CASES) do
			local p = me_place(s, fails, what, "me-pattern-provider", BX + c.x, BY + 10.5)
			members[#members + 1] = p
			if c.chest then
				scene[name .. "_chest"] = me_place(s, fails, what, "iron-chest", BX + c.x, BY + 11.5)
			else
				local m = me_place(s, fails, what, "assembling-machine-3", BX + c.x, BY + 12.5)
				scene[name .. "_machine"] = m
				if m and c.module then
					local inv = m.get_module_inventory()
					if not (inv and inv.insert{ name = MODULE, count = 1 } == 1) then fails[#fails + 1] = what .. ": no module in " .. name end
				end
			end
			if p then give_patterns(p, { c.pattern }, fails) end
		end
		if ctrl then
			ctrl.force.unlock_quality("uncommon")
			for _, r in ipairs(RECIPES) do ctrl.force.recipes[r].enabled = true end
		end
		me_connect(fails, what, members)
		storage.qualityup842_scene = scene
		return fails
	end

	function T.tick()
		local tick = game.tick
		local st = storage.qualityup842
		if tick < START or (st and st.done) then return end
		local scene = storage.qualityup842_scene
		if not st then
			st = { problems = {}, jobs = {}, ended = {} }
			storage.qualityup842 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local function finish(note, at)
			st.done = true
			for _, id in pairs(st.jobs) do pcall(remote.call, AC, "cancel", id) end
			me_report("QUALITYUP", "Products in a higher quality (quality modules)", problems, note or ("a processing pattern into a "
				.. "machine and into a chest, a crafting pattern and an intermediate: the upgraded products count, the shortfall is "
				.. "topped up from the stock, the jobs end with their amount; without stock the job ends done and says so (tick "
				.. tostring(at) .. ")"))
		end
		if not usable() then return finish("no quality mod or no test recipes: nothing to check") end
		local ctrl = scene and scene.ctrl
		if not (ctrl and ctrl.valid) then expect(false, "the scene is missing") return finish() end
		local function count(name, q) return remote.call(NET, "count", ctrl, name, q or "normal") end
		local function higher(name)
			local n = 0
			for q, p in pairs(prototypes.quality) do
				if q ~= "quality-unknown" and p.level > 0 then n = n + count(name, q) end
			end
			return n
		end
		local function line(t) return serpent.line(t) end

		if not st.started then
			st.started = tick
			for _, name in ipairs(ORDER) do
				local c = CASES[name]
				local id, why = remote.call(AC, "start", ctrl, c.item, c.amount)
				expect(id ~= nil, name .. ": the job did not start: " .. tostring(why))
				st.jobs[name] = id
			end
			return
		end

		--- A: the test is the machine behind the chest; the first five bricks come back with one uncommon among them
		local chest = scene.A_chest
		local inv = chest and chest.valid and chest.get_inventory(defines.inventory.chest)
		local stone = inv and inv.get_item_count("stone") or 0
		if stone > 0 then
			inv.remove{ name = "stone", count = stone }
			if not st.a_first then
				st.a_first = true
				local awaited = remote.call(AC, "awaiting", ctrl, "stone-brick@uncommon")
				expect(awaited == stone, "A: the network awaits " .. tostring(awaited) .. " uncommon bricks for the row, not " .. stone)
				if stone > 1 then remote.call(NET, "insert", ctrl, "stone-brick", stone - 1) end
				local took = remote.call(NET, "insert", ctrl, "stone-brick", 1, "uncommon")
				local j = remote.call(AC, "job", st.jobs.A) or {}
				expect(took == 1 and j.pool and j.pool["stone-brick@uncommon"] == 1 and j.upgraded == 1,
					"A: the job did not take the uncommon brick into its pool: " .. line({ took, j.pool, j.upgraded }))
			else
				remote.call(NET, "insert", ctrl, "stone-brick", stone)
			end
		end

		for _, name in ipairs(ORDER) do
			local c = CASES[name]
			if not st.ended[name] then
				local j = remote.call(AC, "job", st.jobs[name]) or {}
				if c.remove and not st[name .. "_removed"] and (j.topups or 0) >= 1 then
					--- the shortfall of the upgraded products is topped up: without the module the next runs come normal
					st[name .. "_removed"] = true
					expect((j.upgraded or 0) >= c.amount, name .. ": the first runs all came upgraded: " .. line({ j.upgraded, j.topups }))
					local m = scene[name .. "_machine"]
					if m and m.valid then m.get_module_inventory().clear() end
				end
				if j.status == "done" or j.status == "failed" or j.status == "cancelled" or not j.status then
					st.ended[name] = j.status or "gone"
					local by = c.by or c.item
					if name == "S" then
						expect(j.status == "done", "S: the job without stock did not end done: " .. line({ j.status, j.reason }))
						expect(type(j.reason) == "table" and j.reason[1] == "fork-me-craft.reason-short-upgraded",
							"S: the job's end does not say its shortfall: " .. line(j.reason))
						expect(count(c.item) == 0 and higher(c.item) == c.amount, "S: chests in the network: normal " .. count(c.item)
							.. ", upgraded " .. higher(c.item))
						expect((j.upgraded or 0) == c.amount and (j.topups or 0) == 0, "S: upgraded and top-ups: " .. line({ j.upgraded, j.topups }))
						expect(tick - st.started < 900, "S: the job took " .. (tick - st.started) .. " ticks (it should end at once)")
					else
						expect(j.status == "done" and j.reason == nil, name .. ": the job ended " .. line({ j.status, j.reason, j.wait }))
						expect(count(c.item) == c.amount, name .. ": " .. count(c.item) .. " normal " .. c.item .. ", not " .. c.amount)
						expect(higher(by) >= 1 and higher(by) == (j.upgraded or 0), name .. ": upgraded " .. by .. " in the network: "
							.. higher(by) .. ", counted " .. tostring(j.upgraded))
						expect((j.topups or 0) >= 1, name .. ": no top-up: " .. tostring(j.topups))
					end
				elseif tick > st.started + TIMEOUT then
					st.ended[name] = "timeout"
					expect(false, name .. ": the job did not end: " .. line({ j.status, j.wait, j.done, j.total, j.topups, j.upgraded, j.pool }))
				end
			end
		end
		for _, name in ipairs(ORDER) do if not st.ended[name] then return end end
		expect(count("wood") == 0 and count("stone") == 20 - 6, "stock after the jobs: wood " .. count("wood") .. ", stone " .. count("stone"))
		return finish(nil, tick)
	end

	function T.running(check) check(storage.qualityup842 and storage.qualityup842.done, "Products in a higher quality (quality modules)") end

	return T
end
