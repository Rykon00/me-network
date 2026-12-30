--- Runtime test of me-network Task-Ingame #885 (issue #878, the Crafting Jobs tab), the points JOBTAB leaves: one network with
--- three Crafting CPUs, a terminal, a wireless access point, a pattern provider with a chest (processing pattern 1 iron plate
--- -> 1 iron gear wheel: a job that waits for its outputs) and a second provider with an ME Molecular Assembler (crafting pattern
--- of iron rods from iron ingots). A player job F of RODS rods (crafted), a player job P of 1 gear and an automation job A of 1
--- gear. Through a stand-in player with a GUI (the windows' own code):
---   * progress: F's row in Player requests is the same element at two reads and its progress bar has grown (rows are updated in
---     place while the jobs progress);
---   * another order joins P (issue #947): its row stays the same element and shows the sum;
---   * the per-player switches: "Show finished jobs" off and the Automation group folded in the ME Terminal are the same in the
---     Wireless ME Terminal's window (the terminal window on the access point, as the wireless item opens it), and "Show
---     automation jobs" off there is kept in the ME Terminal again;
---   * the Crafting CPU window: one of the CPUs shows F's row with its progress and a Cancel button for F;
---   * a failed job: the assembler is taken away, F fails ("machine lost") and is shown under "Needs attention", also with "Show
---     finished jobs" off, and no longer under Player requests.
--- Loaded by control.lua: require("jobtab2")(H) returns { setup, tick, running }.

local AC, TERM, GUI = "gregtorio-me-autocraft", "gregtorio-me-terminal", "gregtorio-me-gui"
local BX, BY = 1180, -100                -- (outside the cleared test area: its own ground)
local T0 = 700
local WHO = "jobtab885"
local GEAR, PLATE, ROD, INGOT = "iron-gear-wheel", "iron-plate", "iron-stick", "iron-ingot"
local ROD_RECIPE = "iron-rod-crafting-table"   -- (Gregtorio's, or runtimemod's stand-in: 1 iron ingot -> 1 iron rod)
local RODS = 40
local OWNER = 99885000                   -- (an owner unit of no block: the job counts as automation)
local PATTERN = { kind = "processing", inputs = { { key = PLATE, amount = 1 } }, outputs = { { key = GEAR, amount = 1 } } }

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	function T.setup(s)
		local fails = {}
		local what = "jobs tab 885"
		local tiles = {}
		for x = BX - 4, BX + 30 do
			for y = BY - 8, BY + 16 do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		for _, e in pairs(s.find_entities_filtered{ area = { { BX - 4, BY - 8 }, { BX + 30, BY + 16 } }, force = { "neutral", "enemy" } }) do
			if e.type ~= "resource" then e.destroy() end
		end
		power(s, fails, what, BX, BY)
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, { [PLATE] = 20, [INGOT] = RODS + 10 }, "16k")
		local term = me_place(s, fails, what, "me-terminal", BX + 12.5, BY - 2.5)
		local ap = me_place(s, fails, what, "me-wireless-access-point", BX + 16.5, BY - 2.5)
		local p = me_place(s, fails, what, "me-pattern-provider", BX + 14.5, BY + 10.5)
		me_place(s, fails, what, "iron-chest", BX + 14.5, BY + 11.5)
		if p then H.give_patterns(p, { PATTERN }, fails) end
		local p2 = me_place(s, fails, what, "me-pattern-provider", BX + 20.5, BY + 10.5)
		local m = me_place(s, fails, what, "me-molecular-assembler", BX + 20.5, BY + 9.5)
		if m then
			m.force.recipes[ROD_RECIPE].enabled = true
			m.get_module_inventory().insert{ name = "me-acceleration-card", count = 2 }
		end
		if p2 then H.give_patterns(p2, { { kind = "crafting", recipe = ROD_RECIPE } }, fails) end
		local members = { ctrl, drive, term, ap, p, p2 }
		for i = 0, 2 do members[#members + 1] = H.place_cpu(s, fails, what, BX + 11 + 3 * i, BY + 4) end
		H.me_connect(fails, what, members)
		storage.jobtab885_scene = { ctrl = ctrl, term = term, ap = ap, m = m, cpus = { members[7], members[8], members[9] } }
		return fails
	end

	function T.tick()
		local tick = game.tick
		local st = storage.jobtab885
		if tick < T0 or (st and st.done) then return end
		local sc = storage.jobtab885_scene
		if not st then
			st = { problems = {}, ids = {} }
			storage.jobtab885 = st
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
			me_report("JOBTAB2", "ME Terminal jobs tab: progress, switches across windows, CPU window, a failed job", problems,
				note or ("a crafted job's row grows in place, an order that joins a job grows its amount; Show finished jobs, Show automation jobs and the fold are the same in "
				.. "the terminal and the wireless terminal; the CPU window shows the job with Cancel; a failed job is under Needs "
				.. "attention, also with Show finished jobs off"))
		end
		local ctrl, term, ap, m = sc and sc.ctrl, sc and sc.term, sc and sc.ap, sc and sc.m
		if not (ctrl and ctrl.valid and term and term.valid and ap and ap.valid and (st.phase == "failed" or (m and m.valid))) then
			expect(false, "the scene is missing")
			return finish()
		end
		local function start(key, amount, owner)
			local id, why = remote.call(AC, "start", ctrl, key, amount, owner)
			expect(id ~= nil, "a job of " .. key .. " did not start: " .. tostring(why))
			if id then st.ids[#st.ids + 1] = id end
			return id
		end
		local function tab(mark)
			remote.call(GUI, "stand_in_select_tab", WHO, "fork_me_tabs", 3)
			local t = remote.call(GUI, "stand_in_jobs", WHO, mark)
			local by = {}
			for _, g in ipairs(t and t.groups or {}) do by[g.name] = g end
			return t, by
		end
		local function row_of(g, id)
			for _, r in ipairs(g and g.rows or {}) do if r.id == id then return r end end
			return nil
		end
		local function ids(g)
			local out = {}
			for i, r in ipairs(g and g.rows or {}) do out[i] = r.id end
			return out
		end
		local function job(id) return remote.call(AC, "job", id) or {} end
		if tick > (st.at or tick) + 600 then
			expect(false, "the test did not get past its phase " .. tostring(st.phase) .. ": " .. line(job(st.f)))
			return finish()
		end

		if not st.phase then
			st.f = start(ROD, RODS, nil)
			st.p = start(GEAR, 1, nil)
			st.a = start(GEAR, 1, OWNER)
			if not (st.f and st.p and st.a) then return finish() end
			st.inv = game.create_inventory(10)
			remote.call(GUI, "stand_in", WHO, { main = st.inv, index = 9885, gui = true })
			st.phase, st.at = "progress", tick
			return
		end
		if st.phase == "progress" then
			--- F has crafted some: open the terminal, read F's row and mark it
			local fj = job(st.f)
			if not (fj.status == "running" and (fj.done or 0) >= 1) then return end
			local ok, err = pcall(remote.call, GUI, "stand_in_open_entity", WHO, term)
			expect(ok, "the terminal window did not open: " .. tostring(err))
			if not ok then return finish() end
			local _, by = tab(true)
			local r = row_of(by.player, st.f)
			expect(r ~= nil, "F is not under Player requests: " .. line(ids(by.player)))
			st.v1, st.d1 = r and r.value or 0, fj.done
			st.phase, st.at, st.read = "progress2", tick, tick
			return
		end
		if st.phase == "progress2" then
			local fj = job(st.f)
			if tick < st.read + 60 or ((fj.done or 0) <= st.d1 and fj.status == "running") then return end
			expect(start(GEAR, 2, nil) == st.p, "an order of 2 gears did not join P")
			local _, by = tab()
			local pr = row_of(by.player, st.p) or {}
			expect(pr.marked and pr.amount == 3 and type(pr.name) == "table" and pr.name[2] == "3" and line(pr.name_tip) == line(pr.name),
				"P's row after 2 gears joined its 1: " .. line(pr))
			local r = row_of(by.player, st.f) or {}
			expect(r.marked, "F's row was drawn anew while it progressed: " .. line(r))
			expect((r.value or 0) > st.v1, "F's progress bar did not grow: " .. line({ st.v1, r.value, st.d1, fj.done, fj.total }))
			--- the switches in the terminal: Show finished jobs off, the Automation group folded
			expect(remote.call(GUI, "stand_in_check", WHO, "fork_me_jobs_show_done", false), "no checkbox Show finished jobs")
			local t
			t, by = tab()
			local a = by.automation or {}
			expect(a.visible and a.open and line(ids(a)) == line({ st.a }), "the Automation group of 1: " .. line({ a.visible, a.open, ids(a) }))
			expect(remote.call(GUI, "stand_in_act", WHO, "term_jobs_fold") ~= false, "no fold button to click")
			t, by = tab()
			a = by.automation or {}
			expect(a.visible and not a.open, "the fold did not close the Automation group: " .. line({ a.visible, a.open }))
			--- the Wireless ME Terminal: the terminal window on the access point
			remote.call(GUI, "stand_in_close_window", WHO, false)
			local opened = remote.call(GUI, "stand_in_open_named", WHO, "terminal", ap)
			expect(opened, "the wireless terminal window did not open")
			t, by = tab()
			a = by.automation or {}
			expect(t and t.show_done == false and t.show_auto == true, "the wireless terminal's switches: " .. line(t and { t.show_auto, t.show_done }))
			expect(a.visible and not a.open, "the wireless terminal's Automation group is not folded: " .. line({ a.visible, a.open }))
			expect(row_of(by.player, st.f) ~= nil, "the wireless terminal does not show F: " .. line(ids(by.player)))
			expect(remote.call(GUI, "stand_in_check", WHO, "fork_me_jobs_show_auto", false), "no checkbox Show automation jobs (wireless)")
			remote.call(GUI, "stand_in_close_window", WHO, false)
			pcall(remote.call, GUI, "stand_in_open_entity", WHO, term)
			t, by = tab()
			expect(t and t.show_auto == false and t.show_done == false, "the terminal after the wireless one: " .. line(t and { t.show_auto, t.show_done }))
			expect(by.automation and not by.automation.visible, "the terminal shows the Automation group after Show automation jobs off")
			remote.call(GUI, "stand_in_check", WHO, "fork_me_jobs_show_auto", true)
			remote.call(GUI, "stand_in_act", WHO, "term_jobs_fold")
			--- the Crafting CPU window of the CPU that runs F
			remote.call(GUI, "stand_in_close_window", WHO, false)
			local found
			for _, cpu in ipairs(sc.cpus or {}) do
				if cpu and cpu.valid then
					local ok, err = pcall(remote.call, GUI, "stand_in_open_entity", WHO, cpu)
					expect(ok, "the Crafting CPU window did not open: " .. tostring(err))
					local rok, rows = pcall(remote.call, GUI, "stand_in_job_rows", WHO, "fork_me_ccpu_job")
					expect(rok, "the Crafting CPU window's rows: " .. tostring(rows))
					if not rok then rows = {} end
					for _, cr in ipairs(rows) do if cr.id == st.f then found = cr end end
					remote.call(GUI, "stand_in_close_window", WHO, false)
				end
				if found then break end
			end
			expect(found and found.cancel and found.cancel_id == st.f and (found.value or 0) > 0,
				"no Crafting CPU window shows F with progress and Cancel: " .. line(found))
			--- issue #887: one line per row (a wrapped status or name made rows three or four lines high), the full text
			--- in the tooltip
			--- (issue #907: while it waits for a machine the row has a short text, and the tooltip the full one with the steps)
			local short = found and line(found.status):find("fork-me-craft.row-wait-machine", 1, true)
			expect(found and found.one_line and found.name_tip and (short and line(found.status_tip):find("fork-me-craft.wait-machine-", 1, true)
				or not short and line(found.status_tip) == line(found.status)),
				"F's row is not one line with the full status as its tooltip: " .. line(found))
			--- F fails: its machine is taken away
			sc.m.destroy{ raise_destroy = true }
			st.phase, st.at = "failed", tick
			return
		end
		if st.phase == "failed" then
			local fj = job(st.f)
			if fj.status ~= "failed" then
				if fj.status == "done" or fj.status == "cancelled" then
					expect(false, "F did not fail without its machine: " .. line({ fj.status, fj.reason }))
					return finish()
				end
				return
			end
			pcall(remote.call, GUI, "stand_in_open_entity", WHO, term)
			local t, by = tab()
			expect(t and t.show_done == false, "Show finished jobs is no longer off: " .. line(t and t.show_done))
			local att = by.attention or {}
			expect(att.visible and row_of(att, st.f) ~= nil, "the failed job is not under Needs attention with Show finished jobs off: "
				.. line({ att.visible, ids(att) }))
			expect(row_of(by.player, st.f) == nil, "the failed job is still under Player requests: " .. line(ids(by.player)))
			remote.call(GUI, "stand_in_check", WHO, "fork_me_jobs_show_done", true)
			t, by = tab()
			att = by.attention or {}
			expect(att.visible and row_of(att, st.f) ~= nil, "the failed job is not under Needs attention: " .. line({ att.visible, ids(att) }))
			return finish()
		end
	end

	function T.running(check) check(storage.jobtab885 and storage.jobtab885.done, "ME Terminal jobs tab: progress, switches, CPU window, failed job") end

	return T
end
