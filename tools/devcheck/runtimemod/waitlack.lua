--- Runtime test of me-network issue #916 (asked for by Sunken): which ingredients a crafting job waits for, and whether it is
--- making them itself. One network; one machine M with a recipe of 10 minutes (joblooks.lua's: 1 iron plate -> 1 ITEM, one craft
--- at a time); processing patterns into a chest each, so nothing comes back: CHEST from 1 ITEM and 1 copper plate, CABLE from
--- 2 ITEM; a second machine with a recipe of 50 water -> 1 GEAR.
---   * A (1 chest) loses its copper plate, the network has more: it waits for what it is making and the rest is in storage (wait
---     "making"), under Player requests; the row names ITEM, the tooltip both ingredients and where they come from;
---   * B (1 chest) waits for M, which works for A: its status names the machine (issue #904), not the ingredient;
---   * the network's copper goes: nobody makes copper plates, A is under Needs attention and names them first;
---   * C (1 cable) gets M: it has 1 ITEM and M makes the second one when the first is taken away: once M is done it has 1 of 2 and
---     nobody makes more: Needs attention, with the amounts; without the new fields (an older save) the text as it was; after
---     900 steps without progress it fails, its reason names the ingredient and what it is for, and it keeps the details;
---   * F (1 gear) loses its water: a fluid ingredient, by its name, the amounts with one decimal.
--- Loaded by control.lua: require("waitlack")(H) returns { setup, tick, running }.

local AC, GUI, NET = "gregtorio-me-autocraft", "gregtorio-me-gui", "gregtorio-me-network"
local BX, BY = 1240, 80                  -- (outside the cleared test area: its own ground)
local T0 = 760                           -- (late: its jobs would take turns with the timed jobs of feeding.lua)
local WHO = "waitlack916"
local ITEM, RECIPE, MACHINE = "zz-devcheck-915-item", "zz-devcheck-915-recipe", "zz-devcheck-915-machine"
local PLATE, COPPER, CHEST, CABLE, GEAR, WATER = "iron-plate", "copper-plate", "iron-chest", "copper-cable", "iron-gear-wheel", "fluid/water"
local FAIL_AFTER = 900                   -- (STALL_STEPS of fork-me-autocraft.lua)
local WAIT = 300

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	function T.setup(s)
		local fails = {}
		local what = "waiting ingredients 916"
		local tiles = {}
		for x = BX - 4, BX + 40 do
			for y = BY - 8, BY + 20 do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		for _, e in pairs(s.find_entities_filtered{ area = { { BX - 4, BY - 8 }, { BX + 40, BY + 20 } }, force = { "neutral", "enemy" } }) do
			if e.type ~= "resource" then e.destroy() end
		end
		local function place(name, x, y) return me_place(s, fails, what, name, BX + x, BY + y) end
		local function provider(x, y, def)
			local p = place("me-pattern-provider", x, y)
			if p then H.give_patterns(p, { def }, fails) end
			return p
		end
		local function to_chest(x, inputs, out)
			place("iron-chest", x, 14.5)
			return provider(x, 13.5, { kind = "processing", inputs = inputs, outputs = { { key = out, amount = 1 } } })
		end
		power(s, fails, what, BX, BY)
		local ctrl = place("me-network-controller", 7, 0)
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, { [PLATE] = 20, [COPPER] = 6 }, "16k")
		local tank = H.me_drive(s, fails, what, BX + 8.5, BY + 3.5, {}, "64k", true)
		if tank then remote.call(NET, "store_fluid_in_drive", tank, "water", 60) end
		local term = place("me-terminal", 12.5, -2.5)
		local m = place(MACHINE, 14.5, 14.5)
		local members = { ctrl, drive, tank, term, provider(14.5, 13.5, { kind = "crafting", recipe = RECIPE }),
			to_chest(18.5, { { key = ITEM, amount = 1 }, { key = COPPER, amount = 1 } }, CHEST),
			to_chest(21.5, { { key = ITEM, amount = 2 } }, CABLE) }
		place("zz-devcheck-916-machine", 26.5, 15.5)
		members[#members + 1] = provider(26.5, 13.5, { kind = "crafting", recipe = "zz-devcheck-916-recipe" })
		local cpus = {}
		for i = 0, 3 do
			cpus[i + 1] = H.place_cpu(s, fails, what, BX + 11 + 3 * i, BY + 4)
			members[#members + 1] = cpus[i + 1]
		end
		H.me_connect(fails, what, members)
		storage.waitlack916_scene = { ctrl = ctrl, term = term, m = m, cpus = cpus }
		return fails
	end

	--- does the LocalisedString `ls` hold `what` (a key, a name, a number) anywhere?
	local function has(ls, what)
		if ls == what then return true end
		if type(ls) ~= "table" then return false end
		for i = 1, #ls do if has(ls[i], what) then return true end end
		return false
	end
	--- the first LocalisedString in `ls` with the locale key `key`
	local function part(ls, key)
		if type(ls) ~= "table" then return nil end
		if ls[1] == key then return ls end
		for i = 2, #ls do
			local p = part(ls[i], key)
			if p then return p end
		end
		return nil
	end

	function T.tick()
		local tick = game.tick
		local st = storage.waitlack916
		if tick < T0 or (st and st.done) then return end
		local sc = storage.waitlack916_scene
		if not st then
			st = { problems = {}, ids = {} }
			storage.waitlack916 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local function line(t) return serpent.line(t, { comment = false }) end
		local function same(a, b) return line(a) == line(b) end
		local function name_of(item) return prototypes.item[item].localised_name end
		local function finish()
			st.done = true
			for _, id in pairs(st.ids) do pcall(remote.call, AC, "cancel", id) end
			if sc and sc.m and sc.m.valid then sc.m.destroy{ raise_destroy = true } end
			pcall(remote.call, GUI, "stand_in_close_window", WHO, false)
			pcall(remote.call, GUI, "stand_in_forget", WHO)
			if st.inv and st.inv.valid then st.inv.destroy() end
			me_report("WAITLACK", "which ingredients a job waits for, and whether it is making them (issue #916)", problems,
				"what the job makes and what the network has is no lack, the machine goes before the ingredient, a real lack is under "
				.. "Needs attention with its amounts, in the terminal and the CPU window, kept by the failed job; a fluid, an older save's job")
		end
		if not (sc and sc.ctrl and sc.ctrl.valid and sc.term and sc.term.valid and sc.m and (sc.m.valid or st.phase)) then
			expect(false, "the scene is missing")
			return finish()
		end
		--- (owners: a second request of a player would join the first one's job)
		local function start(name, key, owner, take)
			local id, why, missing = remote.call(AC, "start", sc.ctrl, key, 1, owner)
			expect(id ~= nil, name .. " did not start: " .. tostring(why) .. " " .. line(missing))
			st.ids[name] = id
			if id and take then remote.call(AC, "test_job", id, nil, nil, nil, take) end
			return id
		end
		local function job(name) return remote.call(AC, "job", st.ids[name]) or {} end
		local function details(name) return remote.call(AC, "wait_details", st.ids[name]) end
		local function rows()
			local out = {}
			remote.call(GUI, "stand_in_open_entity", WHO, sc.term)
			remote.call(GUI, "stand_in_select_tab", WHO, "fork_me_tabs", 3)
			local t = remote.call(GUI, "stand_in_jobs", WHO)
			for _, g in ipairs(t and t.groups or {}) do
				for _, r in ipairs(g.rows) do
					for name, id in pairs(st.ids) do if r.id == id then out[name] = { group = g.name, status = r.status, tip = r.status_tip } end end
				end
			end
			remote.call(GUI, "stand_in_close_window", WHO, false)
			return function(name) return out[name] or { group = "none" } end
		end
		if tick > (st.at or tick) + WAIT then
			local seen = {}
			for name in pairs(st.ids) do
				local j = job(name)
				seen[name] = { status = j.status, wait = j.wait, done = j.done, leases = j.leases, pool = j.pool, waits = details(name) }
			end
			expect(false, "the test did not get past its phase " .. tostring(st.phase) .. ": " .. line(seen))
			return finish()
		end
		local function go(phase) st.phase, st.at = phase, tick end

		if not st.phase then
			st.inv = game.create_inventory(10)
			remote.call(GUI, "stand_in", WHO, { main = st.inv, index = 9916, gui = true })
			if not (start("A", CHEST, nil, COPPER) and start("F", GEAR, 99916002, WATER)) then return finish() end
			return go("held")
		elseif st.phase == "held" then
			if job("A").leases ~= 1 then return end
			if not start("B", CHEST, 99916001) then return finish() end
			return go("making")
		elseif st.phase == "making" then
			if job("A").wait ~= "making" or job("B").wait ~= "machine" or job("F").wait ~= "ingredients" then return end
			local w = details("A") or {}
			local s1 = w[1] or {}
			expect(w.lacks and #w == 1 and w.more == 0 and s1.key == CHEST and s1.left == 1 and #s1 == 2 and s1.more == 0, "A's waiting step: " .. line(w))
			local a, b = s1[1] or {}, s1[2] or {}
			expect(a.key == ITEM and a.from == "made" and a.need == 1 and a.have == 0, "A's first ingredient: " .. line(a))
			--- (6, one each taken by A and B)
			expect(b.key == COPPER and b.from == "stock" and b.need == 1 and b.have == 0 and b.stock == 4, "A's second ingredient: " .. line(b))
			local row = rows()
			local r = row("A")
			expect(r.group == "player", "A is under " .. r.group)
			expect(same(part(r.status, "fork-me-craft.row-lack-made"), { "fork-me-craft.row-lack-made", name_of(ITEM) })
				and has(r.status, "[item=" .. ITEM .. "] "), "A's row: " .. line(r.status))
			expect(part(r.tip, "fork-me-craft.wait-lack-made") and part(r.tip, "fork-me-craft.wait-step-made") and part(r.tip, "fork-me-craft.wait-step-stock"),
				"A's tooltip: " .. line(r.tip))
			expect(has(r.tip, "[font=default-bold]") and has(r.tip, "[/font]"), "A's tooltip: the step's line is not bold: " .. line(r.tip))   -- (issue #928)
			r = row("B")
			expect(r.group == "automation" and part(r.status, "fork-me-craft.row-wait-machine") and has(r.status, "entity-name." .. MACHINE)
				and not has(r.tip, "fork-me-craft.wait-step-made"), "B's row does not name the machine: " .. line(r))
			--- the fluid: 60, 50 and the margin taken for F and lost, F took the rest
			local f = (details("F") or {})[1] or {}
			local l = f[1] or {}
			expect(#f == 1 and l.key == WATER and l.from == "missing" and l.need == 50 and l.have > 9 and l.have < 10.5 and l.stock < 0.1, "F's ingredient: " .. line(f))
			r = row("F")
			local s2 = part(r.tip, "fork-me-craft.wait-step-missing")
			expect(r.group == "attention" and has(part(r.status, "fork-me-craft.row-lack-missing"), "fluid-name.water") and has(r.status, "[fluid=water] "),
				"F's row: " .. line(r))
			expect(s2 and s2[3] == "50.0" and s2[4] == string.format("%.1f", math.floor(l.have * 10) / 10), "F's tooltip: " .. line(s2))
			st.copper = remote.call(NET, "extract", sc.ctrl, COPPER, 1000, "normal")
			expect(st.copper == 4, "the network's copper: " .. tostring(st.copper))
			return go("lack")
		elseif st.phase == "lack" then
			if job("A").wait ~= "ingredients" then return end
			local s1 = (details("A") or {})[1] or {}
			expect(#s1 == 2 and s1[1].key == COPPER and s1[1].from == "missing" and s1[2].key == ITEM and s1[2].from == "made", "A without copper: " .. line(s1))
			local r = rows()("A")
			expect(r.group == "attention" and has(part(r.status, "fork-me-craft.row-lack-missing"), name_of(COPPER)[1]), "A's row without copper: " .. line(r))
			remote.call(AC, "cancel", st.ids.A)
			remote.call(AC, "cancel", st.ids.B)
			sc.m.crafting_progress = 0.99999
			return go("free")
		elseif st.phase == "free" then
			if job("A").status ~= "cancelled" or job("B").status ~= "cancelled" then return end
			--- (what A made goes: C must make its own)
			remote.call(NET, "extract", sc.ctrl, ITEM, 1000, "normal")
			if not start("C", CABLE, 99916003) then return finish() end
			return go("first")
		elseif st.phase == "first" then
			if job("C").leases ~= 1 then return end
			sc.m.crafting_progress = 0.99999
			return go("second")
		elseif st.phase == "second" then
			local j = job("C")
			if j.done ~= 1 or j.leases ~= 1 then return end
			remote.call(AC, "test_job", st.ids.C, nil, nil, nil, ITEM)
			sc.m.crafting_progress = 0.99999
			return go("short")
		elseif st.phase == "short" then
			local j = job("C")
			if j.done ~= 2 or j.wait ~= "ingredients" then return end
			local w = details("C") or {}
			local l = (w[1] or {})[1] or {}
			expect(#w == 1 and w[1].key == CABLE and l.key == ITEM and l.from == "missing" and l.need == 2 and l.have == 1 and l.stock == 0, "C's ingredient: " .. line(w))
			local r = rows()("C")
			local s1 = part(r.tip, "fork-me-craft.wait-step-missing")
			expect(r.group == "attention" and s1 and s1[3] == "2" and s1[4] == "1" and s1[5] == "0", "C's row: " .. line(r))
			local found
			for _, cpu in ipairs(sc.cpus) do
				remote.call(GUI, "stand_in_open_entity", WHO, cpu)
				for _, x in ipairs(remote.call(GUI, "stand_in_job_rows", WHO, "fork_me_ccpu_job") or {}) do if x.id == st.ids.C then found = x end end
				remote.call(GUI, "stand_in_close_window", WHO, false)
				if found then break end
			end
			expect(found and found.one_line and part(found.status, "fork-me-craft.row-lack-missing") and part(found.status_tip, "fork-me-craft.wait-step-missing"),
				"the Crafting CPU window's row: " .. line(found))
			--- an older save's job: the text as it was
			remote.call(AC, "test_job", st.ids.C, nil, true)
			r = rows()("C")
			expect(r.group == "attention" and same(r.status, { "fork-me-craft.wait-ingredients" }) and same(r.tip, r.status), "a job without the new fields: " .. line(r))
			return go("again")
		elseif st.phase == "again" then
			if not details("C") then return end                      -- (its next visit notes the step again)
			remote.call(AC, "test_job", st.ids.C, FAIL_AFTER)
			return go("failed")
		elseif st.phase == "failed" then
			local j = job("C")
			if j.status ~= "failed" then return end
			expect(same(part(j.reason, "fork-me-craft.stalled-missing"), { "fork-me-craft.stalled-missing", name_of(ITEM), name_of(CABLE) }),
				"the failed job's reason: " .. line(j.reason))
			local r = rows()("C")
			expect(r.group == "attention" and has(part(r.status, "fork-me-craft.row-failed-missing"), name_of(ITEM)[1]) and has(r.tip, "fork-me-craft.stalled-missing")
				and has(r.tip, "fork-me-craft.wait-when-failed-lack") and part(r.tip, "fork-me-craft.wait-step-missing"), "the failed job's row: " .. line(r))
			remote.call(AC, "test_job", st.ids.C, nil, true)
			r = rows()("C")
			expect(type(r.status) == "table" and r.status[1] == "fork-me-craft.status-failed" and same(r.status, r.tip), "a failed job without details: " .. line(r))
			return finish()
		end
	end

	function T.running(check) check(storage.waitlack916 and storage.waitlack916.done, "which ingredients a job waits for") end

	return T
end
