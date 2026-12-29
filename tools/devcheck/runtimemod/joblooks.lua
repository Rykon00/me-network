--- Runtime test of me-network issue #915 (reported by Sunken): looking at a machine that is still working uses up nothing of
--- what a job may hand out in a step. One network, a Crafting CPU without co-processors (6 operations per step), 40 providers in a row with the
--- same crafting pattern and 80 machines next to them, each takes one craft (10 minutes) at a time:
---   * a job of 90 crafts gives work to all 80 machines, not to the first 6;
---   * while its operations run out before the steps are done, the job says so (`cpu-limit`); it says "machine" only with a step
---     and its machine noted, never the text without a machine;
---   * with every machine busy it waits for the machine, 80 of 80 busy (issue #904);
---   * the machine that got its work last (so the job's last lease, behind more leases than a visit looks at) finishes first: it is
---     collected at one of the next visits, not after the ones before it.
--- Loaded by control.lua: require("joblooks")(H) returns { setup, tick, running }.

local AC = "gregtorio-me-autocraft"
local BX, BY = 1240, 30                  -- (outside the cleared test area: its own ground)
local T0 = 760                           -- (late: it would take turns with the timed jobs of feeding.lua)
local ITEM, RECIPE, MACHINE = "zz-devcheck-915-item", "zz-devcheck-915-recipe", "zz-devcheck-915-machine"
local PROVIDERS = 40
local MACHINES = 2 * PROVIDERS           -- (more than M.MIN_LOOKS of fork-me-autocraft.lua)
local CRAFTS = MACHINES + 10
local COLLECTED = 6 * 20                 -- ticks: the visits of two rounds over the leases, and some for other jobs' turns
local WAIT = 400

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	function T.setup(s)
		local fails = {}
		local what = "job looks 915"
		local tiles = {}
		for x = BX - 4, BX + 50 do
			for y = BY - 8, BY + 20 do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		for _, e in pairs(s.find_entities_filtered{ area = { { BX - 4, BY - 8 }, { BX + 50, BY + 20 } }, force = { "neutral", "enemy" } }) do
			if e.type ~= "resource" then e.destroy() end
		end
		local function place(name, x, y) return me_place(s, fails, what, name, BX + x, BY + y) end
		power(s, fails, what, BX, BY)
		local ctrl = place("me-network-controller", 7, 0)
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, { ["iron-plate"] = CRAFTS }, "16k")
		local members = { ctrl, drive, H.place_cpu(s, fails, what, BX + 12, BY + 4) }
		local machines = {}
		for i = 1, PROVIDERS do
			for _, dy in ipairs({ -1, 1 }) do machines[#machines + 1] = place(MACHINE, 3.5 + i, 13.5 + dy) end
			local p = place("me-pattern-provider", 3.5 + i, 13.5)
			if p then H.give_patterns(p, { { kind = "crafting", recipe = RECIPE } }, fails) end
			members[#members + 1] = p
		end
		H.me_connect(fails, what, members)
		storage.joblooks915_scene = { ctrl = ctrl, machines = machines }
		return fails
	end

	function T.tick()
		local tick = game.tick
		local st = storage.joblooks915
		if tick < T0 or (st and st.done) then return end
		local sc = storage.joblooks915_scene
		if not st then
			st = { problems = {}, waits = {}, started = {} }
			storage.joblooks915 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local function line(t) return serpent.line(t, { comment = false }) end
		local function finish(note)
			st.done = true
			if st.id then pcall(remote.call, AC, "cancel", st.id) end
			for _, m in pairs(sc and sc.machines or {}) do if m.valid then m.destroy{ raise_destroy = true } end end
			me_report("JOBLOOKS", "machines that are working use up nothing of a job's step (issue #915)", problems, note)
		end
		if not (sc and sc.ctrl and sc.ctrl.valid and #sc.machines == MACHINES) then
			expect(false, "the scene is missing")
			return finish()
		end
		if not st.phase then
			local why
			st.id, why = remote.call(AC, "start", sc.ctrl, ITEM, CRAFTS, 99915001)
			expect(st.id ~= nil, "the job did not start: " .. tostring(why))
			if not st.id then return finish() end
			st.phase, st.at = "fill", tick
			return
		end
		local j = remote.call(AC, "job", st.id) or {}
		local w = remote.call(AC, "wait_details", st.id)
		if j.wait then st.waits[j.wait] = true end
		if j.wait == "machine" and not w and not st.nameless then
			st.nameless = true
			expect(false, "it waits for a machine and names none, with " .. tostring(j.leases) .. " of " .. MACHINES .. " machines at work")
		end
		expect(j.ops == 6, "not a CPU without co-processors: " .. tostring(j.ops))
		if tick > st.at + WAIT or j.status ~= "running" or #problems > 5 then
			expect(false, "the test did not get past its phase " .. st.phase .. ": " .. tostring(j.leases) .. " of " .. MACHINES
				.. " machines have work, " .. line({ status = j.status, wait = j.wait, done = j.done, reason = j.reason }))
			return finish()
		end
		if st.phase == "fill" then
			for i, m in ipairs(sc.machines) do
				if m.crafting_progress > 0 and not st.started[i] then st.started[i], st.last = true, i end
			end
			if table_size(st.started) < MACHINES then return end
			st.filled = tick - st.at
			st.phase, st.at = "busy", tick
		elseif st.phase == "busy" then
			if j.wait ~= "machine" then return end
			w = w and w[1] or {}
			expect(w.total == MACHINES and w.busy == MACHINES and w.left == CRAFTS - MACHINES and #(w.machines or {}) == 1,
				"not every machine is named as busy: " .. line(w))
			expect(st.waits["cpu-limit"], "it never said that its CPU is at its limit: " .. line(st.waits))
			expect(j.done == 0, "crafts were done already: " .. tostring(j.done))
			sc.machines[st.last].crafting_progress = 0.99999
			st.phase, st.at = "last", tick
		elseif st.phase == "last" then
			if j.done < 1 and tick <= st.at + COLLECTED then return end
			expect(j.done >= 1, "the machine that got its work last is done, and was not collected within " .. COLLECTED .. " ticks")
			return finish("a CPU without co-processors gave work to " .. MACHINES .. " machines in " .. st.filled
				.. " ticks, and collected the last one " .. (tick - st.at) .. " ticks after it was done")
		end
	end

	function T.running(check) check(storage.joblooks915 and storage.joblooks915.done, "a job with more machines than operations") end

	return T
end
