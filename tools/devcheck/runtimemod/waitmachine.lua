--- Runtime test of me-network issue #904 (reported by Sunken): which step of a crafting job waits for a free machine, and which
--- machine. One network whose pattern machines have no power, so what they are given is never made:
---   * F1 (devcheck family, "tier") at two providers and F2 (the family's "steam" machine) at one of them, the crafting pattern
---     plate -> gear in both; an ME Molecular Assembler with ingot -> rod; a chest with the processing pattern gear + rod ->
---     iron chest; M3 (a machine of no family) with the processing pattern plate -> cable written by hand; the reactor of
---     fluidpair.lua with its recipe.
---   * J0 (40 gears) holds F1 and F2. J1 (3 iron chests) makes its rods and waits for a machine for its gears: the status names
---     the family (not the assembler, not the tiers), the tooltip the gears, the 3 crafts, 2 machines (F1 counted once), all
---     busy; in the terminal (one line, the machine's icon first) and in the Crafting CPU window.
---   * the same job without the new fields (an older save): the text as it was, no error.
---   * after 900 steps without progress J1 fails: its reason names family and gear, its details are kept under Needs attention;
---     a failed job without the details shows its reason alone.
---   * J3 (40 cables) holds M3 and names it (no recipe: the machine's own name); J4 (1 cable) waits for it, M3 is removed: J4
---     says that there is no machine and why, and names the product.
---   * before that J4 has refused M3 (by hand): the tooltip has one machine that cannot be used and the reason, not "all busy".
---   * J5 (crude oil): pipes are built at the reactor after the start: once the provider's scan no longer counts the machine, the
---     reason is the provider's.
---   * the name of a machine whose family is registered by recipe categories (Gregtorio's form).
--- Loaded by control.lua: require("waitmachine")(H) returns { setup, tick, running }.

local AC, TERM, GUI, NET = "gregtorio-me-autocraft", "gregtorio-me-terminal", "gregtorio-me-gui", "gregtorio-me-network"
local BX, BY = 1180, -60                 -- (outside the cleared test area: its own ground)
local T0 = 1000                          -- (late: its waiting jobs would take turns with the timed jobs of feeding.lua)
local WHO = "waitmachine904"
local PLATE, GEAR, ROD, INGOT = "iron-plate", "iron-gear-wheel", "iron-stick", "iron-ingot"
local CHEST, CABLE = "iron-chest", "copper-cable"
local ROD_RECIPE = "iron-rod-crafting-table"   -- (Gregtorio's, or runtimemod's stand-in: 1 iron ingot -> 1 iron rod)
local FAMILY_RECIPE, PAIR = "zz-devcheck-family-recipe", "zz-devcheck-861-pair"
local FAIL_AFTER = 900                   -- (STALL_STEPS of fork-me-autocraft.lua)
local WAIT = 600

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	local function reactor() return prototypes.recipe[PAIR] ~= nil and prototypes.entity["zz-devcheck-861-reactor"] ~= nil end

	function T.setup(s)
		local fails = {}
		local what = "waiting machine 904"
		local tiles = {}
		for x = BX - 4, BX + 44 do
			for y = BY - 8, BY + 20 do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		for _, e in pairs(s.find_entities_filtered{ area = { { BX - 4, BY - 8 }, { BX + 44, BY + 20 } }, force = { "neutral", "enemy" } }) do
			if e.type ~= "resource" then e.destroy() end
		end
		local function place(name, x, y) return me_place(s, fails, what, name, BX + x, BY + y) end
		local function provider(x, y, ...)
			local p = place("me-pattern-provider", x, y)
			if p then H.give_patterns(p, { ... }, fails) end
			return p
		end
		power(s, fails, what, BX, BY)
		local ctrl = place("me-network-controller", 7, 0)
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, { [PLATE] = 400, [INGOT] = 20 }, "16k")
		local tank = H.me_drive(s, fails, what, BX + 8.5, BY + 3.5, {}, "64k", true)
		if tank then remote.call(NET, "store_fluid_in_drive", tank, "water", 5000) end
		local term = place("me-terminal", 12.5, -2.5)
		local gears = { kind = "crafting", recipe = FAMILY_RECIPE }
		place("zz-devcheck-family-tier", 15.5, 15.5)
		place("zz-devcheck-family-steam", 18.5, 12.5)
		local pa, pb = provider(14.5, 13.5, gears), provider(16.5, 13.5, gears)
		local m = place("me-molecular-assembler", 24.5, 14.5)
		if m then m.force.recipes[ROD_RECIPE].enabled = true end
		local pc = provider(24.5, 13.5, { kind = "crafting", recipe = ROD_RECIPE })
		place("iron-chest", 27.5, 14.5)
		local pd = provider(27.5, 13.5, { kind = "processing", inputs = { { key = GEAR, amount = 1 }, { key = ROD, amount = 1 } },
			outputs = { { key = CHEST, amount = 1 } } })
		local m3 = place("zz-devcheck-family-other", 31.5, 15.5)
		if m3 then m3.set_recipe(FAMILY_RECIPE) end
		local pe = provider(31.5, 13.5, { kind = "processing", inputs = { { key = PLATE, amount = 1 } }, outputs = { { key = CABLE, amount = 1 } } })
		local pf
		if reactor() then
			place("zz-devcheck-861-reactor", 38.5, 13.5)
			pf = provider(36.5, 14.5, { kind = "crafting", recipe = PAIR })
		end
		local members = { ctrl, drive, tank, term, pa, pb, pc, pd, pe }
		if pf then members[#members + 1] = pf end
		local cpus = {}
		for i = 0, 4 do
			cpus[i + 1] = H.place_cpu(s, fails, what, BX + 11 + 3 * i, BY + 4)
			members[#members + 1] = cpus[i + 1]
		end
		H.me_connect(fails, what, members)
		storage.waitmachine904_scene = { ctrl = ctrl, term = term, m3 = m3, cpus = cpus, surface = s.index }
		return fails
	end

	--- does the LocalisedString `ls` hold `what` (a key, a name, a number) anywhere?
	local function has(ls, what)
		if ls == what then return true end
		if type(ls) ~= "table" then return false end
		for i = 1, #ls do if has(ls[i], what) then return true end end
		return false
	end
	--- the text (rich text icons) of the first plain parts of a LocalisedString
	local function starts_with(ls, text)
		while type(ls) == "table" do
			local k = ls[1] == "" and 2 or nil
			while k and ls[k] == "" do k = k + 1 end
			if not k then return false end
			ls = ls[k]
		end
		return type(ls) == "string" and ls:sub(1, #text) == text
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
		local st = storage.waitmachine904
		if tick < T0 or (st and st.done) then return end
		local sc = storage.waitmachine904_scene
		if not st then
			st = { problems = {}, ids = {} }
			storage.waitmachine904 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local function line(t) return serpent.line(t, { comment = false }) end
		local function finish(note)
			st.done = true
			for _, id in pairs(st.ids) do pcall(remote.call, AC, "cancel", id) end
			pcall(remote.call, GUI, "stand_in_close_window", WHO, false)
			pcall(remote.call, GUI, "stand_in_forget", WHO)
			if st.inv and st.inv.valid then st.inv.destroy() end
			me_report("WAITMACHINE", "which step waits for a free machine, and which machine (issue #904)", problems, note
				or ("the family of the busy machines and the product in the status and its tooltip, in the terminal and the CPU "
				.. "window, kept by the failed job; no machine left, a pattern without a recipe, a refused machine and an older "
				.. "save's job"))
		end
		if not (sc and sc.ctrl and sc.ctrl.valid and sc.term and sc.term.valid) then
			expect(false, "the scene is missing")
			return finish()
		end
		local function start(key, amount, owner)
			local id, why, missing = remote.call(AC, "start", sc.ctrl, key, amount, owner)
			expect(id ~= nil, "a job of " .. key .. " did not start: " .. tostring(why) .. " " .. line(missing))
			if id then st.ids[#st.ids + 1] = id end
			return id
		end
		local function job(id) return remote.call(AC, "job", id) or {} end
		local function details(id) return remote.call(AC, "wait_details", id) end
		local function row(id)
			remote.call(GUI, "stand_in_select_tab", WHO, "fork_me_tabs", 3)
			local t = remote.call(GUI, "stand_in_jobs", WHO)
			for _, g in ipairs(t and t.groups or {}) do
				for _, r in ipairs(g.rows) do if r.id == id then return r, g.name end end
			end
			return {}, "none"
		end
		if tick > (st.at or tick) + WAIT then
			expect(false, "the test did not get past its phase " .. tostring(st.phase) .. ": " .. line({ job(st.j1), job(st.j4), job(st.j5) }))
			return finish()
		end

		if not st.phase then
			local l = remote.call(AC, "machine_label", "zz-devcheck-catfam-steam-machine", "zz-devcheck-catfam-recipe")
			expect(has(l.name, "Devcheck category family") and l.entity == "zz-devcheck-catfam-lv-machine",
				"a family by categories: " .. line(l))
			st.j0, st.j3 = start(GEAR, 40), start(CABLE, 40)
			st.inv = game.create_inventory(10)
			remote.call(GUI, "stand_in", WHO, { main = st.inv, index = 9904, gui = true })
			st.phase, st.at = "held", tick
			return
		end
		if st.phase == "held" then
			if not (st.j0 and st.j3) then return finish() end
			if job(st.j0).leases ~= 2 or job(st.j3).leases ~= 1 then return end
			st.j1, st.j4 = start(CHEST, 3), start(CABLE, 1, 99904000)       -- (an owner: a player's request would join J3)
			if not (st.j1 and st.j4) then return finish() end
			st.phase, st.at = "waits", tick
			return
		end
		if st.phase == "waits" then
			--- J1 has its rods and waits for the gears; J3 and J4 wait for M3
			local j1 = job(st.j1)
			if not (j1.done == 3 and j1.wait == "machine" and job(st.j3).wait == "machine" and job(st.j4).wait == "machine") then return end
			local w = details(st.j1)
			expect(w and #w == 1 and w.more == 0, "not one waiting step: " .. line(w))
			w = w and w[1] or {}
			expect(w.key == GEAR and w.left == 3, "not the step of 3 gears: " .. line(w))
			expect(w.total == 2 and w.busy == 2 and w.rejected == 0 and w.chests == 0, "not 2 machines, both busy: " .. line(w))
			expect(#(w.machines or {}) == 1 and has(w.machines[1].name, "Devcheck family"), "not the family's name alone: " .. line(w.machines))
			local ok, err = pcall(remote.call, GUI, "stand_in_open_entity", WHO, sc.term)
			expect(ok, "the terminal window did not open: " .. tostring(err))
			if not ok then return finish() end
			local function check(r, where)
				--- (issue #907: the row names the machine right after its icon, the tooltip has the full text)
				local short = part(r.status, "fork-me-craft.row-wait-machine")
				expect(short and has(short[2], "Devcheck family"), where .. ": the status: " .. line(r.status))
				expect(has(part(r.status_tip, "fork-me-craft.wait-machine-named"), "Devcheck family"), where .. ": the tooltip's first line: " .. line(r.status_tip))
				expect(starts_with(r.status, "[entity=zz-devcheck-family-"), where .. ": the status does not start with the machine's icon: " .. line(r.status))
				expect(not has(r.status_tip, "entity-name.me-molecular-assembler"),
					where .. ": the tooltip names the assembler of the other step: " .. line(r.status_tip))
				local s1, s2 = part(r.status_tip, "fork-me-craft.wait-step"), part(r.status_tip, "fork-me-craft.wait-step-all-busy")
				expect(s1 and s1[3] == 3 and has(s1, "[item=" .. GEAR .. "] "), where .. ": the tooltip's step: " .. line(s1))
				expect(s2 and s2[3] == 2 and has(s2, "Devcheck family"), where .. ": the tooltip's machines: " .. line(s2))
			end
			local r, g = row(st.j1)
			expect(g == "player", "J1 is under " .. g)
			check(r, "terminal")
			--- the pattern without a recipe: the machine that is there
			r = row(st.j3)
			expect(has(r.status, "entity-name.zz-devcheck-family-other"), "J3's status does not name its machine: " .. line(r.status))
			--- an older save's job: the text as it was
			remote.call(AC, "test_job", st.j1, nil, true)
			r = row(st.j1)
			expect(line(r.status) == line({ "fork-me-craft.wait-machine" }) and line(r.status_tip) == line(r.status),
				"a job without the new fields: " .. line({ r.status, r.status_tip }))
			remote.call(GUI, "stand_in_close_window", WHO, false)
			st.phase, st.at = "cpu", tick
			return
		end
		if st.phase == "cpu" then
			if not details(st.j1) then return end                 -- (its next visit notes the step again)
			local found
			for _, cpu in ipairs(sc.cpus) do
				remote.call(GUI, "stand_in_open_entity", WHO, cpu)
				for _, r in ipairs(remote.call(GUI, "stand_in_job_rows", WHO, "fork_me_ccpu_job") or {}) do if r.id == st.j1 then found = r end end
				remote.call(GUI, "stand_in_close_window", WHO, false)
				if found then break end
			end
			expect(found ~= nil and found.one_line, "no Crafting CPU window shows J1 in one line: " .. line(found))
			expect(found and has(found.status, "Devcheck family") and part(found.status_tip, "fork-me-craft.wait-step-all-busy") ~= nil,
				"the Crafting CPU window's row: " .. line(found))
			remote.call(AC, "test_job", st.j1, FAIL_AFTER)
			--- J4 has refused M3
			remote.call(AC, "test_job", st.j4, nil, nil, "fluid-pipes")
			local w = (details(st.j4) or {})[1] or {}
			expect(w.total == 1 and w.rejected == 1 and w.busy == 0 and w.why == "fluid-pipes", "J4 with M3 refused: " .. line(w))
			remote.call(GUI, "stand_in_open_entity", WHO, sc.term)
			local r = row(st.j4)
			local s = part(r.status_tip, "fork-me-craft.wait-step-rejected")
			expect(s and s[2] == 1 and has(s, "fork-me-pattern.status-fluid-pipes") and not has(r.status_tip, "fork-me-craft.wait-step-all-busy"),
				"the tooltip with M3 refused: " .. line(r.status_tip))
			remote.call(GUI, "stand_in_close_window", WHO, false)
			sc.m3.destroy{ raise_destroy = true }
			st.phase, st.at = "failed", tick
			return
		end
		if st.phase == "failed" then
			local j1 = job(st.j1)
			local w4 = details(st.j4)
			if j1.status ~= "failed" or not w4 then return end
			local why = part(j1.reason, "fork-me-craft.stalled-machine")
			expect(why and has(why[2], "Devcheck family") and line(why[3]) == line(prototypes.item[GEAR].localised_name),
				"the failed job's reason: " .. line(j1.reason))
			remote.call(GUI, "stand_in_open_entity", WHO, sc.term)
			local r, g = row(st.j1)
			expect(g == "attention", "the failed job is under " .. g)
			expect(starts_with(r.status, "[entity=zz-devcheck-family-") and has(part(r.status, "fork-me-craft.row-failed-machine"), "Devcheck family")
				and has(r.status_tip, "fork-me-craft.stalled-machine"), "the failed job's status: " .. line({ r.status, r.status_tip }))
			local s2 = part(r.status_tip, "fork-me-craft.wait-step-all-busy")
			expect(has(r.status_tip, "fork-me-craft.wait-when-failed") and s2 and s2[3] == 2, "the failed job's tooltip: " .. line(r.status_tip))
			--- J4: no machine is left
			local w = w4[1] or {}
			expect(#w4 == 1 and w.key == CABLE and w.left == 1 and w.total == 0 and w.why == "no-machine" and #w.machines == 0, "J4 without its machine: " .. line(w4))
			r = row(st.j4)
			local s4 = part(r.status, "fork-me-craft.row-wait-machine-for") and part(r.status_tip, "fork-me-craft.wait-machine-for")
			expect(s4 ~= nil and part(r.status_tip, "fork-me-craft.wait-step-none") ~= nil and has(r.status_tip, "fork-me-pattern.status-no-machine"),
				"J4's row without a machine: " .. line({ r.status, r.status_tip }))
			--- a failed job of an older save: its reason alone
			remote.call(AC, "test_job", st.j1, nil, true)
			r = row(st.j1)
			expect(type(r.status) == "table" and r.status[1] == "fork-me-craft.status-failed" and line(r.status) == line(r.status_tip),
				"a failed job without details: " .. line({ r.status, r.status_tip }))
			if not reactor() then return finish("the refused machine not checked: no reactor recipe") end
			remote.call(AC, "cancel", st.j4)
			st.j5 = start("fluid/crude-oil", 5400)
			if not st.j5 then return finish() end
			for _, p in ipairs({ { 37.5, 11.5 }, { 38.5, 11.5 }, { 39.5, 11.5 }, { 36.5, 13.5 } }) do
				local e = game.get_surface(sc.surface).create_entity{ name = "pipe", position = { BX + p[1], BY + p[2] }, force = "player" }
				expect(e ~= nil, "no pipe at " .. line(p))
			end
			st.phase, st.at = "refused", tick
			return
		end
		if st.phase == "refused" then
			local w = (details(st.j5) or {})[1]
			if not w then return end
			if w.total > 0 then return end
			expect(w.why == "fluid-pipes" and #w.machines == 1 and w.machines[1].entity == "zz-devcheck-861-reactor",
				"the reactor no longer counted by its provider: " .. line(w))
			return finish()
		end
	end

	function T.running(check) check(storage.waitmachine904 and storage.waitmachine904.done, "which machine a job waits for") end

	return T
end
