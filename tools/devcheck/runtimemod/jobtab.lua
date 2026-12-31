--- Runtime test of me-network issue #878: the ME Terminal's Crafting Jobs tab with many automation jobs. One network with 14
--- Crafting CPUs (a job starts only on a free one), a terminal and a pattern provider with a chest (processing pattern 1 iron
--- plate -> 1 iron gear wheel, so a running job waits for its outputs). A player job P1 and 12 automation jobs (an owner unit,
--- as a Level Maintainer's). Through a stand-in player with a GUI (the windows' own code):
---   * the groups in their order: "Needs attention" hidden (empty), "Player requests" P1, "Automation" the 12, collapsed
---     (more than 10) with its number in the heading; the list is oldest first;
---   * the fold button opens the group (the player's choice from then on): 12 rows, oldest first, each Cancel button for its
---     own job; a new automation job is added at the bottom and the rows that were there are the same elements (updated in
---     place, not drawn anew); Cancel on the fifth row cancels that job and no other, its row stays in its place;
---   * "Show finished jobs" off: the cancelled job is gone; "Show automation jobs" off: the group is hidden; both are kept
---     when the window is opened again, and so is the open group; on again, the rows are back;
---   * the groups of M.job_group for a failed job, one done short, one waiting for ingredients, an automation job waiting for a
---     CPU, a running and a done player job.
--- Loaded by control.lua: require("jobtab")(H) returns { setup, tick, running }.

local AC, TERM, GUI = "gregtorio-me-autocraft", "gregtorio-me-terminal", "gregtorio-me-gui"
local BX, BY = 440, -230                 -- (inside the cleared test area, TEST_RADIUS of control.lua; clear of the other tests)
local T0 = 900                          -- (late: its 14 waiting jobs would take turns with the timed jobs of feeding.lua)
local WHO = "jobtab878"
local GEAR, PLATE = "iron-gear-wheel", "iron-plate"
local AUTO = 12
local CPUS = AUTO + 2                    -- (P1, the 12 and one more automation job)
local OWNER = 99878000                   -- (owner units of no block: the jobs count as automation, no maintainer is woken)
local PATTERN = { kind = "processing", inputs = { { key = PLATE, amount = 1 } }, outputs = { { key = GEAR, amount = 1 } } }

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	function T.setup(s)
		local fails = {}
		local what = "jobs tab"
		power(s, fails, what, BX, BY)
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, { [PLATE] = 200 }, "16k")
		local term = me_place(s, fails, what, "me-terminal", BX + 12.5, BY - 2.5)
		local p = me_place(s, fails, what, "me-pattern-provider", BX + 14.5, BY + 10.5)
		me_place(s, fails, what, "iron-chest", BX + 14.5, BY + 11.5)
		if p then H.give_patterns(p, { PATTERN }, fails) end
		local members = { ctrl, drive, term, p }                       -- (the controller first: me_connect starts there)
		for i = 0, CPUS - 1 do members[#members + 1] = H.place_cpu(s, fails, what, BX + 11 + 3 * i, BY + 4) end
		H.me_connect(fails, what, members)
		storage.jobtab878_scene = { ctrl = ctrl, term = term }
		return fails
	end

	function T.tick()
		local tick = game.tick
		local st = storage.jobtab878
		if tick < T0 or (st and st.done) then return end
		local sc = storage.jobtab878_scene
		if not st then
			st = { problems = {}, ids = {} }
			storage.jobtab878 = st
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
			me_report("JOBTAB", "ME Terminal jobs tab with many jobs", problems, note or ("groups (attention, player, automation "
				.. "collapsed above 10), oldest first, a new job added at the bottom with the other rows kept, Cancel on its own job, "
				.. "the filters and the fold kept per player"))
		end
		local ctrl, term = sc and sc.ctrl, sc and sc.term
		if not (ctrl and ctrl.valid and term and term.valid) then
			expect(false, "the scene is missing")
			return finish()
		end
		local function start(owner)
			local id, why = remote.call(AC, "start", ctrl, GEAR, 1, owner)
			expect(id ~= nil, "a job did not start: " .. tostring(why))
			if id then st.ids[#st.ids + 1] = id end
			return id
		end
		local function refresh() return remote.call(GUI, "stand_in_select_tab", WHO, "fork_me_tabs", 3) end
		local function tab(mark)
			refresh()
			local t = remote.call(GUI, "stand_in_jobs", WHO, mark)
			local by = {}
			for _, g in ipairs(t and t.groups or {}) do by[g.name] = g end
			return t, by
		end
		local function copy(l)
			local out = {}
			for i, v in ipairs(l) do out[i] = v end
			return out
		end
		local function ids(g)
			local out = {}
			for i, r in ipairs(g and g.rows or {}) do out[i] = r.id end
			return out
		end

		if not st.phase then
			--- the groups of single jobs
			local function grp(j) return remote.call(TERM, "job_group", j) end
			expect(grp({ status = "failed" }) == "attention", "a failed job is not in Needs attention")
			expect(grp({ status = "done", reason = { "x" }, owner = 5 }) == "attention", "a job done short is not in Needs attention")
			expect(grp({ status = "running", wait = "ingredients", owner = 5 }) == "attention", "a job waiting for ingredients")
			expect(grp({ status = "running", wait = "making", owner = 5 }) == "automation" and grp({ status = "running", wait = "making" }) == "player",
				"a job that is making its ingredients (issue #916)")
			expect(grp({ status = "queued", owner = 5 }) == "automation", "an automation job waiting for a CPU is not in Automation")
			expect(grp({ status = "queued" }) == "attention", "a player's job waiting for a CPU is not in Needs attention")
			expect(grp({ status = "running", wait = "outputs" }) == "player", "a running player job is not in Player requests")
			expect(grp({ status = "done" }) == "player", "a player job done is not in Player requests")
			st.p1 = start(nil)
			st.auto = {}
			for i = 1, AUTO do st.auto[i] = start(OWNER + i) end
			st.phase, st.at = "gui", tick
			return
		end
		--- (each phase as soon as the jobs are where it needs them: 14 jobs that wait take turns with the other tests' jobs, so
		--- they are kept no longer than the checks need)
		local function status(id) local j = remote.call(AC, "job", id) or {} return j.status, j.closing end
		if tick > st.at + 600 then
			expect(false, "the test did not get past its phase " .. tostring(st.phase))
			return finish()
		end
		if st.phase == "gui" then
			for _, id in ipairs(st.ids) do if status(id) ~= "running" then return end end
			st.inv = game.create_inventory(10)
			remote.call(GUI, "stand_in", WHO, { main = st.inv, index = 9878, gui = true })
			local ok, err = pcall(remote.call, GUI, "stand_in_open_entity", WHO, term)
			expect(ok, "the terminal window did not open: " .. tostring(err))
			if not ok then return finish() end
			local all = remote.call(TERM, "jobs", term)
			local order = {}
			for i, j in ipairs(all) do order[i] = j.id end
			local sorted = copy(order)
			table.sort(sorted)
			expect(line(order) == line(sorted), "the jobs list is not oldest first: " .. line(order))
			local t, by = tab()
			expect(t ~= nil, "no jobs tab")
			if not t then return finish() end
			local names = {}
			for i, g in ipairs(t.groups) do names[i] = g.name end
			expect(line(names) == line({ "attention", "player", "automation" }), "the groups: " .. line(names))
			expect(t.show_auto == true and t.show_done == true, "the filters do not start on: " .. line({ t.show_auto, t.show_done }))
			expect(by.attention and not by.attention.visible, "Needs attention is shown with " .. line(ids(by.attention)))
			expect(line(ids(by.player)) == line({ st.p1 }), "Player requests: " .. line(ids(by.player)) .. ", not P1 " .. tostring(st.p1))
			local a = by.automation or {}
			expect(a.visible and not a.open and #a.rows == 0, "the Automation group of 12 is not collapsed: " .. line({ a.visible, a.open, #(a.rows or {}) }))
			expect(type(a.title) == "table" and a.title[1] == "fork-me-gui.jobs-group-automation" and a.title[2] == AUTO,
				"the Automation heading: " .. line(a.title))
			expect(a.fold == "fork-me-gui.jobs-expand", "the fold button: " .. tostring(a.fold))
			--- open it: the 12 rows, oldest first, each Cancel for its own job; marked to tell them later
			expect(remote.call(GUI, "stand_in_act", WHO, "term_jobs_fold") ~= false, "no fold button to click")
			t, by = tab(true)
			a = by.automation or {}
			expect(a.open and line(ids(a)) == line(st.auto), "the opened Automation group: " .. line({ a.open, ids(a) }) .. ", not " .. line(st.auto))
			for _, r in ipairs(a.rows or {}) do
				if r.cancel_id ~= r.id or not r.cancel then expect(false, "the row of job " .. r.id .. " cancels " .. tostring(r.cancel_id)) end
			end
			st.a13 = start(OWNER + 13)
			st.phase = "added"
			return
		end
		if st.phase == "added" then
			local _, by = tab()
			local a = by.automation or {}
			local want = copy(st.auto)
			want[#want + 1] = st.a13
			expect(line(ids(a)) == line(want), "after a new job: " .. line(ids(a)) .. ", not " .. line(want))
			local kept = true
			for i, r in ipairs(a.rows or {}) do
				if (i <= AUTO) ~= r.marked then kept = false end
			end
			expect(kept and #(a.rows or {}) == AUTO + 1, "the rows were drawn anew (or the new one is not new): " .. line(a.rows))
			--- Cancel on the fifth row
			st.victim = st.auto[5]
			if not st.victim then return finish() end
			expect(remote.call(GUI, "stand_in_slot_click", WHO, "job_cancel", "id", st.victim), "no Cancel button of job " .. st.victim)
			st.phase = "cancel"
			return
		end
		if st.phase == "cancel" then
			local vs, vc = status(st.victim)
			if not (vs == "cancelled" and not vc) then return end
			local _, by = tab()
			local a = by.automation or {}
			local want = copy(st.auto)
			want[#want + 1] = st.a13
			expect(line(ids(a)) == line(want), "after the cancel the rows moved: " .. line(ids(a)))
			local row = a.rows and a.rows[5] or {}
			expect(row.id == st.victim and row.cancel == false and row.marked, "the cancelled job's row: " .. line(row))
			for _, id in ipairs(want) do
				local j = remote.call(AC, "job", id) or {}
				if id == st.victim then
					expect(j.status == "cancelled", "the job whose Cancel was clicked is " .. tostring(j.status))
				else
					expect(j.status == "queued" or j.status == "running", "job " .. id .. " is " .. tostring(j.status) .. " after another's Cancel")
				end
			end
			--- the filters
			expect(remote.call(GUI, "stand_in_check", WHO, "fork_me_jobs_show_done", false), "no checkbox Show finished jobs")
			_, by = tab()
			a = by.automation or {}
			local left = {}
			for _, id in ipairs(want) do if id ~= st.victim then left[#left + 1] = id end end
			expect(line(ids(a)) == line(left), "Show finished jobs off: " .. line(ids(a)))
			expect(remote.call(GUI, "stand_in_check", WHO, "fork_me_jobs_show_auto", false), "no checkbox Show automation jobs")
			local t
			t, by = tab()
			expect(by.automation and not by.automation.visible, "Show automation jobs off: the group is shown")
			expect(line(ids(by.player)) == line({ st.p1 }), "Show automation jobs off: the player's jobs " .. line(ids(by.player)))
			--- kept for the player: a new window
			remote.call(GUI, "stand_in_close_window", WHO, false)
			local ok = pcall(remote.call, GUI, "stand_in_open_entity", WHO, term)
			t, by = tab()
			expect(ok and t and t.show_auto == false and t.show_done == false, "the filters were not kept: " .. line(t and { t.show_auto, t.show_done }))
			expect(by.automation and not by.automation.visible, "the filter was not kept: the Automation group is shown")
			remote.call(GUI, "stand_in_check", WHO, "fork_me_jobs_show_auto", true)
			remote.call(GUI, "stand_in_check", WHO, "fork_me_jobs_show_done", true)
			t, by = tab()
			a = by.automation or {}
			expect(a.visible and a.open and line(ids(a)) == line(want), "filters on again, the group kept open: "
				.. line({ a.visible, a.open, ids(a) }))
			return finish()
		end
	end

	function T.running(check) check(storage.jobtab878 and storage.jobtab878.done, "ME Terminal jobs tab with many jobs") end

	return T
end
