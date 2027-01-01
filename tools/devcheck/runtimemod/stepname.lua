--- Runtime test of me-network issue #962 (reported by Sunken): a waiting step of a crafting job is named after what the job needs
--- of it, not after a byproduct. One network; M with two recipes of 10 minutes, MAKE (1 iron plate -> 1 BYPRODUCT + 40 SOLUTION) and
--- MAIN (the same of copper, its main product MAIN_SOLUTION); a second machine with TOKEN from 40 SOLUTION and MAIN_TOKEN from 40
--- MAIN_SOLUTION; 1000 BYPRODUCT in storage.
---   * A (40 TOKEN, a player's) holds M: no step is planned for the byproduct, the step that waits for M is named SOLUTION, in
---     the terminal's tooltip too;
---   * B (5 BYPRODUCT) uses the same recipe: named BYPRODUCT;
---   * C (1 TOKEN) loses its plate and the network has none: the step that lacks an ingredient is named SOLUTION;
---   * D (1 TOKEN) waits for M; E (1 MAIN_TOKEN) too;
---   * jobs started before the change: E is named after the recipe's main product, D (no main product) after the first product;
---   * another request joins A, whose steps do not know what is wanted of them: they know it again, and have no `keys`;
---   * C and F (as D) fail: their reasons name SOLUTION.
--- A processing pattern's step: waitmachine.lua and waitlack.lua. Loaded by control.lua: require("stepname")(H) returns
--- { setup, tick, running }.

local AC, GUI, NET = "gregtorio-me-autocraft", "gregtorio-me-gui", "gregtorio-me-network"
local BX, BY = 1320, 120                 -- (outside the cleared test area: its own ground)
local T0 = 1000                          -- (late: its waiting jobs would take turns with the timed jobs of feeding.lua)
local WHO = "stepname962"
local P = "zz-devcheck-962-"
local BYPRODUCT, TOKEN, MAIN_TOKEN = P .. "byproduct", P .. "token", P .. "main-token"
local SOLUTION, MAIN_SOLUTION = "fluid/" .. P .. "solution", "fluid/" .. P .. "main-solution"
local PLATE, COPPER = "iron-plate", "copper-plate"
local FAIL_AFTER = 900                   -- (STALL_STEPS of fork-me-autocraft.lua)
local WAIT = 300

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	function T.setup(s)
		local fails = {}
		local what = "step name 962"
		local tiles = {}
		for x = BX - 4, BX + 40 do
			for y = BY - 8, BY + 20 do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		for _, e in pairs(s.find_entities_filtered{ area = { { BX - 4, BY - 8 }, { BX + 40, BY + 20 } }, force = { "neutral", "enemy" } }) do
			if e.type ~= "resource" then e.destroy() end
		end
		local function place(name, x, y) return me_place(s, fails, what, name, BX + x, BY + y) end
		local function provider(x, y, ...)
			local p = place("me-pattern-provider", x, y)
			local defs = {}
			for i, recipe in ipairs({ ... }) do defs[i] = { kind = "crafting", recipe = P .. recipe } end
			if p then H.give_patterns(p, defs, fails) end
			return p
		end
		power(s, fails, what, BX, BY)
		local ctrl = place("me-network-controller", 7, 0)
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, { [PLATE] = 100, [COPPER] = 10, [BYPRODUCT] = 1000 }, "16k")
		local term = place("me-terminal", 12.5, -2.5)
		place(P .. "machine", 14.5, 15.5)
		place(P .. "use-machine", 22.5, 15.5)
		local members = { ctrl, drive, term, provider(14.5, 13.5, "make", "main"), provider(22.5, 13.5, "token", "main-token") }
		for i = 0, 5 do members[#members + 1] = H.place_cpu(s, fails, what, BX + 11 + 3 * i, BY + 4) end
		H.me_connect(fails, what, members)
		storage.stepname962_scene = { ctrl = ctrl, term = term }
		return fails
	end

	--- does the LocalisedString `ls` hold `what` (a key, a name, a number) anywhere?
	local function has(ls, what)
		if ls == what then return true end
		if type(ls) ~= "table" then return false end
		for i = 1, #ls do if has(ls[i], what) then return true end end
		return false
	end

	function T.tick()
		local tick = game.tick
		local st = storage.stepname962
		if tick < T0 or (st and st.done) then return end
		local sc = storage.stepname962_scene
		if not st then
			st = { problems = {}, ids = {} }
			storage.stepname962 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local function line(t) return serpent.line(t, { comment = false }) end
		local function finish()
			st.done = true
			for _, id in pairs(st.ids) do pcall(remote.call, AC, "cancel", id) end
			pcall(remote.call, GUI, "stand_in_close_window", WHO, false)
			pcall(remote.call, GUI, "stand_in_forget", WHO)
			if st.inv and st.inv.valid then st.inv.destroy() end
			me_report("STEPNAME", "a waiting step is named after what the job needs of it (issue #962)", problems,
				"the fluid a job needs, not the byproduct the recipe lists first, for a machine, an ingredient and a failed job's reason, "
				.. "after another request joined; the byproduct when it is asked for; jobs started before the change")
		end
		if not (sc and sc.ctrl and sc.ctrl.valid and sc.term and sc.term.valid) then
			expect(false, "the scene is missing")
			return finish()
		end
		--- (owners: a second request of a player would join the first one's job)
		local function start(name, key, amount, owner)
			local id, why, missing = remote.call(AC, "start", sc.ctrl, key, amount, owner)
			expect(id ~= nil, name .. " did not start: " .. tostring(why) .. " " .. line(missing))
			st.ids[name] = id
			return id
		end
		local function job(name) return remote.call(AC, "job", st.ids[name]) or {} end
		local function details(name) return remote.call(AC, "wait_details", st.ids[name]) end
		--- the waiting step with the recipe `recipe`
		local function waiting(name, recipe)
			local steps = job(name).steps or {}
			for _, w in ipairs(details(name) or {}) do
				if steps[w.step] and steps[w.step].recipe == P .. recipe then return w end
			end
			return {}
		end
		local function named(name, recipe, key, when)
			local w = waiting(name, recipe)
			expect(w.key == key, name .. "'s step " .. when .. " is not named " .. key .. ": " .. line(w))
		end
		local function go(phase) st.phase, st.at = phase, tick end
		if tick > (st.at or tick) + WAIT then
			local seen = {}
			for name in pairs(st.ids) do
				local j = job(name)
				seen[name] = { status = j.status, wait = j.wait, leases = j.leases, reason = j.reason, waits = details(name) }
			end
			expect(false, "the test did not get past its phase " .. tostring(st.phase) .. ": " .. line(seen))
			return finish()
		end

		if not st.phase then
			--- (the game lists the item first, whatever the prototype's order: without that the test shows nothing)
			expect(prototypes.recipe[P .. "make"].products[1].name == BYPRODUCT, "the recipe's first product is not the byproduct")
			st.inv = game.create_inventory(10)
			remote.call(GUI, "stand_in", WHO, { main = st.inv, index = 9962, gui = true })
			if not start("A", TOKEN, 40) then return finish() end
			return go("held")
		elseif st.phase == "held" then
			if job("A").leases ~= 1 then return end
			if not (start("B", BYPRODUCT, 5, 99962001) and start("C", TOKEN, 1, 99962002) and start("D", TOKEN, 1, 99962003)
				and start("E", MAIN_TOKEN, 1, 99962004) and start("F", TOKEN, 1, 99962005)) then return finish() end
			remote.call(AC, "test_job", st.ids.C, nil, nil, nil, PLATE)
			remote.call(NET, "extract", sc.ctrl, PLATE, 1000, "normal")
			return go("waits")
		elseif st.phase == "waits" then
			for _, name in ipairs({ "A", "B", "D", "E", "F" }) do if job(name).wait ~= "machine" then return end end
			if job("C").wait ~= "ingredients" then return end
			local a = job("A")
			expect(#a.steps == 2, "A has a step for the byproduct: " .. line(a.steps))
			named("A", "make", SOLUTION, "waiting for a machine")
			named("B", "make", BYPRODUCT, "that makes the job's item")
			named("C", "make", SOLUTION, "waiting for an ingredient")
			named("D", "make", SOLUTION, "waiting for a machine")
			named("E", "main", MAIN_SOLUTION, "waiting for a machine")
			remote.call(GUI, "stand_in_open_entity", WHO, sc.term)
			remote.call(GUI, "stand_in_select_tab", WHO, "fork_me_tabs", 3)
			local tip
			for _, g in ipairs((remote.call(GUI, "stand_in_jobs", WHO) or {}).groups or {}) do
				for _, r in ipairs(g.rows) do if r.id == st.ids.A then tip = r.status_tip end end
			end
			remote.call(GUI, "stand_in_close_window", WHO, false)
			expect(has(tip, "[fluid=" .. P .. "solution] ") and not has(tip, "[item=" .. BYPRODUCT .. "] "), "A's tooltip: " .. line(tip))
			--- jobs started before the change
			for _, name in ipairs({ "A", "D", "E" }) do remote.call(AC, "test_job", st.ids[name], nil, nil, nil, nil, true) end
			named("D", "make", BYPRODUCT, "of an old job without a main product")
			named("E", "main", MAIN_SOLUTION, "of an old job with a main product")
			--- another request joins A (the network has no plates left: some come back for it)
			remote.call(NET, "insert", sc.ctrl, PLATE, 5, "normal")
			local id, why = remote.call(AC, "start", sc.ctrl, TOKEN, 5)
			expect(id == st.ids.A, "the second request did not join A: " .. line({ id, why }))
			named("A", "make", SOLUTION, "after a request joined the old job")
			for _, step in ipairs(job("A").steps) do expect(step.keys == nil, "a crafting step of A has keys: " .. line(step)) end
			remote.call(AC, "test_job", st.ids.C, FAIL_AFTER)
			remote.call(AC, "test_job", st.ids.F, FAIL_AFTER)
			return go("failed")
		elseif st.phase == "failed" then
			local c, f = job("C"), job("F")
			if c.status ~= "failed" or f.status ~= "failed" then return end
			for name, j in pairs({ C = c, F = f }) do
				expect(has(j.reason, name == "C" and "fork-me-craft.stalled-missing" or "fork-me-craft.stalled-machine")
					and has(j.reason, "Devcheck solution 962") and not has(j.reason, "Devcheck byproduct 962"), name .. "'s reason: " .. line(j.reason))
			end
			return finish()
		end
	end

	function T.running(check) check(storage.stepname962 and storage.stepname962.done, "what a waiting step is named after") end

	return T
end
