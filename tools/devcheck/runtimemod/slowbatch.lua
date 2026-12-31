--- Runtime test of me-network issue #929: a hand-over of a slow recipe is limited by time (M.BATCH_SECONDS of fork-me-autocraft.lua),
--- so a job uses every free machine instead of giving 16 crafts to each of a few. One network, Crafting CPUs without
--- co-processors (6 operations per step, issue #915), recipes of 9.15 s a craft where nothing else is said:
---   * 60 crafts at 9 free machines, as a crafting pattern, as a processing pattern and with a fluid ingredient: all 9 work at the
---     same time, the job takes about 7 crafts' time (the optimum; 16 at a time it was 16), and the amounts are exact;
---   * 9 crafts of 30 s at 9 free machines: one each, no second one to a machine while others stand free;
---   * a second job of 10 crafts at the machines of the first one, started while all of them work for that: it gets machines and ends;
---   * where a working machine is not topped up the hand-over stays 16: a provider with a lock mode (one hand-over per release; the
---     rest after the next one), an ingredient with data, a machine whose recipe is not known (a furnace, a pattern by hand);
---   * a processing pattern whose run is a quarter of a craft of 30 s: a hand-over is a whole craft, not a single run.
--- The machines' progress is pushed on each tick, so that a craft takes FAST ticks (the crafting speed the mod reads stays 1).
--- Loaded by control.lua: require("slowbatch")(H) returns { setup, tick, on_tick, running }.

local NET, AC = "gregtorio-me-network", "gregtorio-me-autocraft"
local BX, BY = 1320, 0                   -- (outside the cleared test area: its own ground)
local T0 = 760                           -- (late: it would take turns with the timed jobs of feeding.lua)
local P = "zz-devcheck-929-"
local MACHINES, CRAFTS, SECOND = 9, 60, 10
local FAST = 45                          -- ticks per craft
local LONG = 200                         -- the same for the 30 s recipe: the 9 machines get theirs in two steps, early in the craft
local SPARE = 60                         -- ticks over the optimum: the job's steps (6 operations each) and its end
local STOCK, WATER = 100, 10000
--- the groups of machines: `y` the providers' row, `n` machines, `craft` the ticks a craft takes here
local GROUPS = {
	{ id = "crafting", y = 13.5, n = MACHINES, craft = FAST },
	{ id = "processing", y = 17.5, n = MACHINES, craft = FAST, processing = true },
	{ id = "fluid", y = 24.5, n = MACHINES, craft = FAST, big = true },
	{ id = "long", y = 30.5, n = MACHINES, craft = LONG, processing = true, crafts = MACHINES },
	{ id = "locked", y = 13.5, x = 14, n = 1, craft = 15, processing = true },
	{ id = "tagged", y = 13.5, x = 18, n = 1, processing = true, raw = "zz-devcheck-tagged-wall" },
	{ id = "part", y = 17.5, x = 14, n = 1, craft = 30, processing = true },
	{ id = "furnace", y = 17.5, x = 18, n = 1, big = true, processing = true },
}

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}
	local function line(t) return serpent.line(t, { comment = false }) end
	local function raw_of(g) return g.raw or P .. g.id .. "-raw" end
	local function out_of(g) return P .. g.id end

	function T.setup(s)
		local fails = {}
		local what = "slow batch 929"
		local tiles = {}
		for x = BX - 4, BX + 40 do
			for y = BY - 8, BY + 36 do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		for _, e in pairs(s.find_entities_filtered{ area = { { BX - 4, BY - 8 }, { BX + 40, BY + 36 } }, force = { "neutral", "enemy" } }) do
			if e.type ~= "resource" then e.destroy() end
		end
		local function place(name, x, y) return me_place(s, fails, what, name, BX + x, BY + y) end
		power(s, fails, what, BX, BY)
		local ctrl = place("me-network-controller", 7, 0)
		local stock = {}
		for _, g in ipairs(GROUPS) do stock[raw_of(g)] = STOCK end
		local tank = H.me_drive(s, fails, what, BX + 10.5, BY - 0.5, {}, "16k", true)
		local got = tank and remote.call(NET, "store_fluid_in_drive", tank, "water", WATER) or 0
		if got ~= WATER then fails[#fails + 1] = what .. ": only " .. got .. " water in the drive" end
		local members = { ctrl, H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, stock, "16k"), tank }
		for i = 1, #GROUPS + 1 do members[#members + 1] = place("me-256k-crafting-storage", 6.5 + 2 * i, 4.5) end
		local groups = {}
		for _, g in ipairs(GROUPS) do
			local list, prov = {}, nil
			local name = P .. (g.id == "furnace" and "furnace-machine" or g.big and "fluid-machine" or "machine")
			for i = 1, math.ceil(g.n / 2) do
				local x = (g.x or 3) + (g.big and 4 or 1) * i + 0.5       -- (room for cables between the big ones)
				local reach = g.id == "furnace" and 1.5 or g.big and 2 or 1
				list[#list + 1] = place(name, g.id == "furnace" and x + 0.5 or x, g.y - reach)
				if #list < g.n then list[#list + 1] = place(name, x, g.y + reach) end
				prov = place("me-pattern-provider", x, g.y)
				if prov then
					local def = { kind = "crafting", recipe = P .. g.id }
					if g.processing then
						def = { kind = "processing", inputs = { { key = raw_of(g), amount = 1 } }, outputs = { { key = out_of(g), amount = 1 } } }
					end
					H.give_patterns(prov, { def }, fails)
				end
				members[#members + 1] = prov
			end
			for _, m in ipairs(list) do if g.processing and g.id ~= "furnace" and m then m.set_recipe(P .. g.id) end end
			groups[g.id] = { machines = list, prov = prov }
		end
		if groups.locked.prov then remote.call(AC, "set_lock", groups.locked.prov, "pulse") end
		H.me_connect(fails, what, members)
		storage.slowbatch929_scene = { ctrl = ctrl, groups = groups }
		return fails
	end

	--- crafts (or runs) of a machine's ingredient: what lies in it and the craft it works on
	local function held(m, raw)
		local inv = m.get_inventory(m.type == "furnace" and defines.inventory.furnace_source or defines.inventory.crafter_input)
		return inv.get_item_count(raw) + (m.crafting_progress > 0 and 1 or 0)
	end

	--- every tick: the clock, every machine that works is pushed on
	function T.on_tick()
		local st, sc = storage.slowbatch929, storage.slowbatch929_scene
		if not (st and st.at and not st.done and sc) then return end
		for _, g in ipairs(GROUPS) do
			for _, m in ipairs(g.craft and sc.groups[g.id].machines or {}) do
				local p = m.valid and m.crafting_progress or 0
				if p > 0 then m.crafting_progress = math.min(0.99999, p + 1 / g.craft) end
			end
		end
	end

	--- every 10 ticks
	function T.tick()
		local tick = game.tick
		local st = storage.slowbatch929
		if tick < T0 or (st and st.done) then return end
		local sc = storage.slowbatch929_scene
		if not st then
			st = { problems = {}, jobs = {}, took = {} }
			storage.slowbatch929 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local function finish(note)
			st.done = true
			for _, j in pairs(st.jobs) do pcall(remote.call, AC, "cancel", j.id) end
			for _, g in pairs(sc and sc.groups or {}) do
				for _, m in pairs(g.machines) do if m.valid then m.destroy{ raise_destroy = true } end end
			end
			me_report("SLOWBATCH", "slow recipes use every free machine (issue #929)", problems, note)
		end
		if not (sc and sc.ctrl and sc.ctrl.valid) then
			expect(false, "the scene is missing")
			return finish()
		end
		local function count(key) return remote.call(NET, "count", sc.ctrl, key) end
		local function start(name, item, amount, owner)
			local id, why = remote.call(AC, "start", sc.ctrl, item, amount, owner)
			expect(id ~= nil, name .. ": the job did not start: " .. tostring(why))
			st.jobs[name] = { id = id, at = tick }
		end
		if not st.at then
			st.at = tick
			for i, g in ipairs(GROUPS) do start(g.id, out_of(g), g.n > 1 and (g.crafts or CRAFTS) or g.id == "part" and 8 or 20, 99929000 + i) end
			if #problems > 0 then finish() end
			return
		end
		local late = tick > st.at + 560
		local open = 0
		for _, g in ipairs(GROUPS) do
			local job = st.jobs[g.id]
			local list = sc.groups[g.id].machines
			local j = remote.call(AC, "job", job.id) or {}
			local function over() return line({ status = j.status, wait = j.wait, done = j.done, total = j.total, leases = j.leases, reason = j.reason }) end
			if job.ended then                                       -- (checked already)
			elseif g.n > 1 then
				open = open + 1
				expect(job.ops or j.ops == 6, g.id .. ": not a CPU without co-processors: " .. tostring(j.ops))
				job.ops = true
				local busy = 0
				for _, m in ipairs(list) do if m.crafting_progress > 0 then busy = busy + 1 end end
				job.most = math.max(job.most or 0, busy)
				if busy == MACHINES then job.all = job.all or tick - job.at end
				if g.id == "crafting" and job.all and not st.jobs.second then
					start("second", out_of(g), SECOND, 99929100)
				end
				if j.status == "done" or late then
					job.ended = true
					local n = g.crafts or CRAFTS
					--- (issue #935: the second job gets its share of the machines of the first group)
					local took, best = tick - job.at, math.ceil((n + (g.id == "crafting" and SECOND or 0)) / MACHINES) * g.craft
					st.took[#st.took + 1] = g.id .. " " .. took
					expect(j.status == "done", g.id .. ": the job did not end: " .. over())
					expect(job.most == MACHINES, g.id .. ": at most " .. job.most .. " of " .. MACHINES .. " machines worked at the same time")
					expect(took <= best + SPARE, g.id .. ": " .. n .. " crafts took " .. took .. " ticks, the optimum is " .. best)
				end
			elseif g.id == "part" then
				open = open + 1
				if j.status == "done" or late then
					job.ended = true
					expect(j.status == "done", "a run that is a quarter of a craft: the job did not end: " .. over())
					expect(count(out_of(g)) == 8 and count(raw_of(g)) == STOCK - 8, "a run that is a quarter of a craft: " .. count(out_of(g))
						.. " made, " .. count(raw_of(g)) .. " left")
				end
			elseif g.id == "locked" then
				open = open + 1
				local m = list[1]
				if not job.first then
					job.first = held(m, raw_of(g))
					if job.first == 0 then job.first = nil else
						expect(job.first == 16, "a provider with a lock: a hand-over of " .. job.first .. ", 16 expected")
					end
				elseif not job.released and m.products_finished >= 16 and m.crafting_progress == 0 and j.done == 16 and j.wait then
					expect(j.wait == "locked" and held(m, raw_of(g)) == 0, "a provider with a lock: after its 16 the job waits for the release: " .. over())
					remote.call(AC, "unlock", sc.groups.locked.prov)
					job.released = tick
				end
				if j.status == "done" or late then
					job.ended = true
					expect(j.status == "done" and job.released, "a provider with a lock: the job did not end: " .. over())
					expect(count(out_of(g)) == 20 and count(raw_of(g)) == STOCK - 20, "a provider with a lock: " .. count(out_of(g)) .. " made, "
						.. count(raw_of(g)) .. " left")
				end
			else
				local n = held(list[1], raw_of(g))
				if n > 0 or late then
					job.ended = true
					expect(n == 16, g.id .. ": a hand-over of " .. n .. ", 16 expected: " .. over())
					remote.call(AC, "cancel", job.id)
				else
					open = open + 1
				end
			end
		end
		local second = st.jobs.second
		if second and not second.ended then
			local j = remote.call(AC, "job", second.id) or {}
			if not second.first and (j.leases or 0) > 0 then second.first = tick - second.at end
			if j.status == "done" or late then
				second.ended = true
				expect(j.status == "done" and second.first, "the second job at the same machines did not end: "
					.. line({ status = j.status, wait = j.wait, done = j.done, first = second.first }))
				second.took = tick - second.at
			else
				open = open + 1
			end
		end
		if open > 0 then return end
		for _, g in ipairs(GROUPS) do
			if g.n > 1 then
				local n = (g.crafts or CRAFTS) + (g.id == "crafting" and SECOND or 0)
				expect(count(out_of(g)) == n and count(raw_of(g)) == STOCK - n, g.id .. ": " .. count(out_of(g)) .. " of " .. n
					.. " products and " .. count(raw_of(g)) .. " ingredients in the network")
			end
		end
		expect(count("fluid/water") == WATER - 50 * CRAFTS, "water left: " .. count("fluid/water") .. ", " .. WATER - 50 * CRAFTS .. " expected")
		return finish(MACHINES .. " machines at once, " .. CRAFTS .. " crafts of " .. FAST .. " ticks (long: " .. MACHINES .. " of " .. LONG .. ") in " .. table.concat(st.took, ", ")
			.. " ticks (optimum " .. math.ceil(CRAFTS / MACHINES) * FAST .. ", long " .. LONG .. "); a second job got a machine after " .. tostring(second and second.first)
			.. " and ended after " .. tostring(second and second.took) .. " ticks; 16 at once at a lock, an ingredient with data, an unknown recipe")
	end

	function T.running(check) check(storage.slowbatch929 and storage.slowbatch929.done, "slow recipes at every free machine") end

	return T
end
