--- Runtime test of me-network issue #906: a crafting job does not fail as "no progress" while its machines are working, or while
--- the machine it waits for works for another job; a job that is really stuck still fails. Two providers, each with a machine of
--- crafting speed 1 and a recipe of a minute; both start, then the second one loses its power in the middle of a craft:
---   * A (8 crafts, handed over one at a time since issue #929) holds the first machine, B (1 craft of the same) waits for it: both are still running well past the step
---     at which they failed before, and no craft was finished in between (one craft takes longer than the test watches);
---   * C (8 crafts) holds the machine that lost its power, D (1 craft of the same) waits for it: both fail, though the machine
---     still shows the progress of its unfinished craft.
--- The steps without progress are set near the limit by the remote test_job, so the test needs no 18 000 ticks.
--- Loaded by control.lua: require("workprogress")(H) returns { setup, tick, running }.

local AC = "gregtorio-me-autocraft"
local BX, BY = 1180, -20                 -- (outside the cleared test area: its own ground)
local T0 = 750                           -- (late: its waiting jobs would take turns with the timed jobs of feeding.lua)
local FAIL_AFTER = 900                   -- (STALL_STEPS of fork-me-autocraft.lua)
local NEAR = FAIL_AFTER - 16             -- (more than one look at the machines, M.WORK_CHECK steps apart, before the limit)
local STEP = 20                          -- (a job's step at most every 20 ticks)
local PAST = 22 * STEP                   -- five steps past the one at which a job without progress fails
local WAIT = 700

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	function T.setup(s)
		local fails = {}
		local what = "working machines 906"
		local tiles = {}
		for x = BX - 4, BX + 44 do
			for y = BY - 8, BY + 20 do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		for _, e in pairs(s.find_entities_filtered{ area = { { BX - 4, BY - 8 }, { BX + 44, BY + 20 } }, force = { "neutral", "enemy" } }) do
			if e.type ~= "resource" then e.destroy() end
		end
		local function place(name, x, y) return me_place(s, fails, what, name, BX + x, BY + y) end
		power(s, fails, what, BX, BY)
		place("substation", 11, 12)
		local pole = place("substation", 27, 12)                         -- (the second machine's alone)
		local ctrl = place("me-network-controller", 7, 0)
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, { ["iron-plate"] = 100 }, "16k")
		local on = place("zz-devcheck-906-machine", 14.5, 15.5)
		local off = place("zz-devcheck-906-machine", 32.5, 15.5)
		local p1, p2 = place("me-pattern-provider", 14.5, 13.5), place("me-pattern-provider", 32.5, 13.5)
		if p1 then H.give_patterns(p1, { { kind = "crafting", recipe = "zz-devcheck-906-on" } }, fails) end
		if p2 then H.give_patterns(p2, { { kind = "crafting", recipe = "zz-devcheck-906-off" } }, fails) end
		local members = { ctrl, drive, p1, p2 }
		for i = 0, 3 do members[#members + 1] = H.place_cpu(s, fails, what, BX + 11 + 3 * i, BY + 4) end
		H.me_connect(fails, what, members)
		storage.workprogress906_scene = { ctrl = ctrl, on = on, off = off, pole = pole }
		return fails
	end

	function T.tick()
		local tick = game.tick
		local st = storage.workprogress906
		if tick < T0 or (st and st.done) then return end
		local sc = storage.workprogress906_scene
		if not st then
			st = { problems = {}, ids = {} }
			storage.workprogress906 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local function line(t) return serpent.line(t, { comment = false }) end
		local function job(name) return remote.call(AC, "job", st.ids[name]) or {} end
		local function seen(name)
			local j = job(name)
			return name .. " " .. line({ status = j.status, closing = j.closing, wait = j.wait, leases = j.leases, done = j.done, reason = j.reason })
		end
		local function stuck(name) local j = job(name) return j.closing == "failed" or j.status == "failed" end
		local function finish()
			st.done = true
			for _, id in pairs(st.ids) do pcall(remote.call, AC, "cancel", id) end
			me_report("WORKPROGRESS", "a job whose machines are working does not fail for want of progress (issue #906)", problems,
				"a long batch and a job that waits for its machine go on; with a machine that lost its power both fail")
		end
		if not (sc and sc.ctrl and sc.ctrl.valid and sc.on and sc.on.valid and sc.off and sc.off.valid) then
			expect(false, "the scene is missing")
			return finish()
		end
		local function start(name, key, amount, owner)
			local id, why = remote.call(AC, "start", sc.ctrl, key, amount, owner)
			expect(id ~= nil, name .. " did not start: " .. tostring(why))
			st.ids[name] = id
			return id
		end
		if tick > (st.at or tick) + WAIT then
			expect(false, "the test did not get past its phase " .. st.phase .. ": " .. seen("A") .. ", " .. seen("B") .. ", " .. seen("C") .. ", " .. seen("D"))
			return finish()
		end
		if not st.phase then
			--- (owners: a second request of a player would join the first one's job)
			if not (start("A", "iron-gear-wheel", 8, 99906001) and start("C", "copper-cable", 8, 99906002)) then return finish() end
			st.phase, st.at = "held", tick
		elseif st.phase == "held" then
			if job("A").leases ~= 1 or job("C").leases ~= 1 then return end
			if not (start("B", "iron-gear-wheel", 1, 99906003) and start("D", "copper-cable", 1, 99906004)) then return finish() end
			st.phase, st.at = "waits", tick
		elseif st.phase == "waits" then
			if job("B").wait ~= "machine" or job("D").wait ~= "machine" or sc.on.crafting_progress <= 0
				or sc.off.crafting_progress <= 0 then return end
			sc.pole.destroy()
			st.phase, st.at = "dark", tick
		elseif st.phase == "dark" then
			if tick < st.at + 2 * STEP then return end                   -- (what the machine had buffered is used up)
			for _, id in pairs(st.ids) do remote.call(AC, "test_job", id, NEAR) end
			st.frozen = sc.off.crafting_progress
			st.phase, st.at = "watch", tick
		elseif st.phase == "watch" then
			if tick < st.at + PAST then return end
			expect(sc.on.products_finished == 0 and sc.on.crafting_progress > 0, "the powered machine finished a craft meanwhile (the test shows nothing)")
			--- (issue #929: of its 8 crafts of a minute it holds one or two, for the rest it waits for its own busy machine)
			expect(job("A").status == "running" and not job("A").closing and job("A").wait == "machine" and job("A").leases == 1,
				"its machine is working: " .. seen("A"))
			expect(job("B").status == "running" and not job("B").closing and job("B").wait == "machine", "the machine works for A: " .. seen("B"))
			expect(stuck("C"), "its machine has no power, yet it goes on: " .. seen("C"))
			expect(stuck("D"), "the machine it waits for has no power, yet it goes on: " .. seen("D"))
			expect(st.frozen > 0, "the machine without power was not in the middle of a craft: " .. st.frozen)
			return finish()
		end
	end

	function T.running(check) check(storage.workprogress906 and storage.workprogress906.done, "jobs whose machines are working") end

	return T
end
