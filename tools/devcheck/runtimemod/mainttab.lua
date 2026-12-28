--- Runtime test of me-network issue #902: the ME Terminal's Level Maintainers tab. A network with one Crafting CPU, a terminal, a
--- wireless access point, a provider with a chest and no machine (a job waits for its outputs) and nine level maintainers:
---   1 gears (a job runs) and iron plates (stocked)    2 copper cable (its copper plate is missing) and uncommon coal (no pattern)
---   3 switched off by its circuit condition           4 without a resource
---   5 water (a fluid below its target)                6 "craft what the circuit asks" with pipe = 40 on its wire
---   7 iron sticks (the CPU is taken)                  8 gears again (waits for the job of 1)     9 iron plates (page 2)
--- and a second network with a terminal, a maintainer of gears and no Crafting CPU. Through a stand-in player with a GUI (the
--- windows' own code):
---   * the list: the order, the pages, the numbers of the head line, the stock, target, batch, status and reason of the rows, the
---     quality; the other network's maintainer is not listed, and its own terminal lists only it ("no-cpu");
---   * editing: an amount typed (5k) is not rewritten by the refresh and counts; the batch; a resource through the picker (the item
---     in the hand); a row added and cleared; an amount from the circuit cannot be typed;
---   * the search by resource, "Only below target" (kept per player; a row that reaches its target stays until the list is asked anew);
---   * Open and Back return to the tab, in the terminal and in the Wireless ME Terminal;
---   * a refresh keeps the elements; an action on a maintainer that is gone, or of another network, does nothing;
---   * a failed job leaves its reason until the target is reached, also after a move; no status of the last check without power.
--- Loaded by control.lua: require("mainttab")(H) returns { setup, tick, running }.

local AC, CI, NET, GUI, TERM = "gregtorio-me-autocraft", "gregtorio-me-circuit", "gregtorio-me-network", "gregtorio-me-gui", "gregtorio-me-terminal"
local BX, BY = 1240, -30                 -- (outside the cleared test area: its own ground)
local T0 = 800                           -- (late: feeding.lua's timed part is sensitive to long-lived jobs)
local WHO = "mainttab902"
local GEAR, PLATE, STICK, CABLE, COPPER = "iron-gear-wheel", "iron-plate", "iron-stick", "copper-cable", "copper-plate"
local WATER, COAL_Q = "fluid/water", "coal@uncommon"
local TAB = 5

local function pattern(input, output)
	return { kind = "processing", inputs = { { key = input, amount = 1 } }, outputs = { { key = output, amount = 1 } } }
end

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	function T.setup(s)
		local fails = {}
		local what = "level maintainers tab"
		local tiles = {}
		for x = BX - 4, BX + 40 do
			for y = BY - 8, BY + 44 do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		for _, e in pairs(s.find_entities_filtered{ area = { { BX - 4, BY - 8 }, { BX + 40, BY + 44 } }, force = { "neutral", "enemy" } }) do
			if e.type ~= "resource" then e.destroy() end
		end
		local sc = { m = {} }
		sc.eei = power(s, fails, what, BX, BY)
		sc.ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		sc.drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, { [PLATE] = 100 }, "16k")
		sc.fluids = H.me_drive(s, fails, what, BX + 10.5, BY - 2.5, {}, "16k", true)
		sc.term = me_place(s, fails, what, "me-terminal", BX + 12.5, BY - 2.5)
		sc.ap = me_place(s, fails, what, "me-wireless-access-point", BX + 16.5, BY - 2.5)
		sc.cpu = H.place_cpu(s, fails, what, BX + 11, BY + 4)
		sc.p = me_place(s, fails, what, "me-pattern-provider", BX + 18.5, BY + 3.5)
		me_place(s, fails, what, "iron-chest", BX + 18.5, BY + 4.5)
		if sc.p then H.give_patterns(sc.p, { pattern(PLATE, GEAR), pattern(PLATE, STICK), pattern(COPPER, CABLE) }, fails) end
		local members = { sc.ctrl, sc.drive, sc.fluids, sc.term, sc.ap, sc.cpu, sc.p }
		for i = 1, 9 do
			sc.m[i] = me_place(s, fails, what, "me-level-maintainer", BX + 6.5 + 2 * i, BY + 9.5)
			members[#members + 1] = sc.m[i]
		end
		sc.cc = me_place(s, fails, what, "constant-combinator", BX + 18.5, BY + 11.5)
		H.me_connect(fails, what, members)
		--- the other network
		local oy = BY + 28
		power(s, fails, what, BX, oy)
		local octrl = me_place(s, fails, what, "me-network-controller", BX + 7, oy)
		local odrive = H.me_drive(s, fails, what, BX + 8.5, oy - 0.5, { [PLATE] = 10 }, "16k")
		sc.oterm = me_place(s, fails, what, "me-terminal", BX + 12.5, oy - 2.5)
		sc.op = me_place(s, fails, what, "me-pattern-provider", BX + 14.5, oy + 3.5)
		me_place(s, fails, what, "iron-chest", BX + 14.5, oy + 4.5)
		if sc.op then H.give_patterns(sc.op, { pattern(PLATE, GEAR) }, fails) end
		sc.om = me_place(s, fails, what, "me-level-maintainer", BX + 10.5, oy + 5.5)
		H.me_connect(fails, what, { octrl, odrive, sc.oterm, sc.op, sc.om })
		storage.mainttab902_scene = sc
		return fails
	end

	function T.tick()
		local tick = game.tick
		local st = storage.mainttab902
		if tick < T0 or (st and st.done) then return end
		local sc = storage.mainttab902_scene
		if not st then
			st = { problems = {} }
			storage.mainttab902 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end return ok end
		local function line(t) return serpent.line(t, { comment = false }) end
		local function finish()
			st.done = true
			pcall(remote.call, GUI, "stand_in_close_window", WHO, false)
			pcall(remote.call, GUI, "stand_in_forget", WHO)
			for _, m in pairs(sc and sc.m or {}) do
				if m.valid then
					for _, r in pairs(remote.call(CI, "get_maintainer", m).rows) do if r.job then pcall(remote.call, AC, "cancel", r.job) end end
					remote.call(CI, "set_circuit_all", m, false)
					for i = 1, 5 do remote.call(CI, "set_maintainer", m, false, 0, false, i, 0) end
				end
			end
			if sc and sc.om and sc.om.valid then remote.call(CI, "set_maintainer", sc.om, false) end
			if st.job then pcall(remote.call, AC, "cancel", st.job) end
			if st.inv and st.inv.valid then st.inv.destroy() end
			me_report("MAINTTAB", "ME Terminal level maintainers tab (issue #902)", problems,
				"nine maintainers on two pages with their numbers and reasons; amounts, batch, resource, a row added and cleared; search, "
				.. "Only below target; Open and Back, wireless too; a gone one and another network's refused; a failed job's reason "
				.. "until the target is reached; no power")
		end
		local all = sc and sc.cc and sc.om and sc.oterm and #sc.m == 9
		if not expect(all, "the scene is missing") then return finish() end
		local m = sc.m
		local u = {}
		for i = 1, 9 do u[i] = st.units and st.units[i] or m[i].valid and m[i].unit_number end
		local function set(i, ...) remote.call(CI, "set_maintainer", m[i], ...) end
		local function get(i) return remote.call(CI, "get_maintainer", m[i]) end
		local function tab(mark)
			remote.call(GUI, "stand_in_select_tab", WHO, "fork_me_tabs", TAB)
			local v = remote.call(GUI, "stand_in_maintainers", WHO, mark) or { boxes = {}, missing = true }
			local by = {}
			for _, b in ipairs(v.boxes) do
				by[b.unit] = { box = b }
				for _, r in ipairs(b.rows) do by[b.unit][r.id] = r end
			end
			return v, by
		end
		local function row(by, i, id) return by[u[i]] and by[u[i]][id] or {} end
		local function says(value, key) return line(value):find("fork-me-" .. key, 1, true) ~= nil end
		--- a row's short status and its full reason
		local function reason(by, i, id, short, full)
			local r = row(by, i, id)
			expect(says(r.status, "maint-tab.short-" .. short) and says(r.tip, full), "maintainer " .. i .. " row " .. id .. " is not \"" .. short
				.. "\" with " .. full .. ": " .. line({ r.status, r.tip }))
		end
		local function units_of(v)
			local out = {}
			for i, b in ipairs(v.boxes) do for k = 1, 9 do if u[k] == b.unit then out[i] = k end end end
			return table.concat(out, ",")
		end
		local function numbers(v) return line({ v.info[2], v.info[3], v.info[4], v.page[2], v.page[3] }) end
		local function window() return remote.call(GUI, "stand_in_window", WHO) end
		local function click(act, field, value, button) return remote.call(GUI, "stand_in_slot_click", WHO, act, field, value, button) end
		local function type_in(act, text, confirm, ref) return remote.call(GUI, "stand_in_type", WHO, act, text, confirm, "ref", ref, true) end
		if tick > (st.at or tick) + 240 then
			expect(false, "the test did not get past its phase " .. tostring(st.phase) .. ": " .. line({ get(1).rows[1], get(8).rows[1], get(2).rows, get(6).crows, get(7).rows[1], st.job and remote.call(AC, "job", st.job) }))
			return finish()
		end

		if not st.phase then
			st.units = u
			local got = remote.call(NET, "store_fluid_in_drive", sc.fluids, "water", 400)
			expect(got == 400, "water into the drive: " .. tostring(got))
			set(1, PLATE, 10, false, 2, 0)
			set(2, CABLE, 8, false, 1, 0)
			set(2, COAL_Q, 3, false, 2, 2)
			set(3, "coal", 5, false, 1, 0)
			remote.call(CI, "set_condition", m[3], true, { type = "virtual", name = "signal-A" }, ">", 0)
			set(5, WATER, 1000, false, 1, 0)
			local cb = sc.cc.get_or_create_control_behavior()
			local section = cb.get_section(1) or cb.add_section()
			section.set_slot(1, { value = { type = "item", name = "pipe", quality = "normal" }, min = 40 })
			local red = defines.wire_connector_id.circuit_red
			sc.cc.get_wire_connector(red, true).connect_to(m[6].get_wire_connector(red, true))
			sc.cc.get_wire_connector(red, true).connect_to(m[3].get_wire_connector(red, true))
			remote.call(CI, "set_circuit_all", m[6], true)
			set(9, PLATE, 500, false, 1, 0)
			remote.call(CI, "set_maintainer", sc.om, GEAR, 5, false, 1, 0)
			st.inv = game.create_inventory(20)
			remote.call(GUI, "stand_in", WHO, { main = st.inv, index = 9902, gui = true, cursor = st.inv[20] })
			st.phase, st.at = "free", tick
			return
		end
		local function ready(e, i) local r = remote.call(CI, "get_maintainer", e).rows[i or 1] return r.status and r.status ~= "waiting" end
		if st.phase == "free" then                               -- (what lacks an ingredient is said while the CPU is free)
			if not ready(m[2]) then return end
			expect(get(2).rows[1].status == "missing", "cable with a free CPU: " .. line(get(2).rows[1]))
			set(1, GEAR, 5, false, 1, 0)
			st.phase, st.at = "first", tick
			return
		end
		if st.phase == "first" then                              -- (the job of 1 runs: now those that wait for it and for its CPU)
			local r = get(1).rows[1]
			if r.status ~= "running" then return end
			st.job = r.job
			set(7, STICK, 4, false, 1, 0)
			set(8, GEAR, 2, false, 1, 0)
			st.phase, st.at = "list", tick
			return
		end
		if st.phase == "list" then
			if not (ready(m[2]) and ready(m[2], 2) and ready(m[5]) and ready(m[7]) and ready(m[8]) and ready(m[9]) and ready(sc.om)
				and get(6).crows[1] and get(6).crows[1].status) or tick < st.at + 30 then return end
			remote.call(GUI, "stand_in_open_entity", WHO, sc.term)
			local v, by = tab(true)
			if not expect(not v.missing, "the terminal has no Level Maintainers tab") then return finish() end
			expect(units_of(v) == "1,2,3,4,5,6,7,8", "page 1 lists " .. units_of(v))
			--- 10 resources: 1 gears and plates, 2 cable and coal, 3, 5, 6 pipe, 7, 8, 9; all but 1's plates below
			expect(numbers(v) == line({ 9, 10, 9, 1, 2 }), "maintainers, resources, below, page, pages: " .. numbers(v))
			local r = row(by, 1, 1)
			expect(r.sprite == "item/" .. GEAR and r.target == "5" and tostring(r.stock) == "0" and r.field, "the row of gears: " .. line(r))
			reason(by, 1, 1, "job", "maint-tab.tip-job")
			expect(r.status[2] == st.job, "the job's number: " .. line({ r.status[2], st.job }))
			reason(by, 1, 2, "stocked", "circuit.maintainer-stocked")
			expect(tostring(row(by, 1, 2).stock):find("^%d+$") ~= nil, "the stock of plates: " .. line(row(by, 1, 2).stock))
			reason(by, 2, 1, "missing", "circuit.maintainer-missing")
			expect(line(row(by, 2, 1).tip):find(COPPER, 1, true), "what cable lacks: " .. line(row(by, 2, 1).tip))
			reason(by, 2, 2, "no-pattern", "circuit.maintainer-no-pattern")
			r = row(by, 2, 2)
			expect(r.batch == "2" and line(r.quality):find("uncommon", 1, true), "uncommon coal: " .. line(r))
			reason(by, 3, 1, "disabled", "circuit.maintainer-disabled")
			expect(says(by[u[3]].box.note, "maint-tab.short-disabled"), "the note of the one switched off: " .. line(by[u[3]].box.note))
			expect(#by[u[4]].box.rows == 0 and says(by[u[4]].box.note, "maint-tab.note-empty") and by[u[4]].box.add,
				"the empty maintainer: " .. line(by[u[4]].box))
			reason(by, 5, 1, "no-pattern", "circuit.maintainer-no-pattern")
			expect(tostring(row(by, 5, 1).stock) == "400" and row(by, 5, 1).sprite == WATER, "the row of water: " .. line(row(by, 5, 1)))
			r = row(by, 6, "c/pipe")
			expect(tostring(r.target) == "40" and not r.field and not r.clear and not by[u[6]].box.add, "the signal's row: " .. line(r))
			reason(by, 6, "c/pipe", "no-pattern", "circuit.maintainer-no-pattern")
			r = row(by, 7, 1)
			expect(says(r.status, "maint-tab.short-no-") and says(r.tip, "maint-tab.tip-cpus") and says(r.tip, "circuit.maintainer-no-"),
				"iron sticks without a free CPU: " .. line({ r.status, r.tip }))
			reason(by, 8, 1, "other-job", "maint-tab.tip-other-job")
			expect(row(by, 8, 1).status[2] == st.job, "the other job's number: " .. line(row(by, 8, 1).status))
			--- the elements stay
			v = tab()
			for _, b in ipairs(v.boxes) do
				expect(b.marked, "a box was made anew by a refresh: " .. b.unit)
				for _, x in ipairs(b.rows) do expect(x.marked, "a row was made anew by a refresh: " .. b.unit .. " " .. x.id) end
			end
			--- pages
			remote.call(GUI, "stand_in_act", WHO, "mt_page", "next")
			v, by = tab()
			expect(units_of(v) == "9" and v.page[2] == 2, "page 2: " .. units_of(v) .. " " .. line(v.page))
			remote.call(GUI, "stand_in_act", WHO, "mt_page", "back")
			tab(true)
			--- typing: 5k is not rewritten by the refresh, counts at once, and Enter shows what was set
			local ref = u[1] .. ":2"
			local t = type_in("mt_amount", "5k", false, ref)
			expect(t and t.refreshed == "5k", "the refresh rewrote the typed amount: " .. line(t))
			expect(get(1).rows[2].amount == 5000, "5k typed: " .. line(get(1).rows[2]))
			v, by = tab()
			expect(row(by, 1, 2).target == "5k" and row(by, 1, 2).marked and says(row(by, 1, 2).status, "maint-tab.short-pending"),
				"the row while it is typed in: " .. line(row(by, 1, 2)))
			type_in("mt_amount", "4*3", true, ref)
			expect(get(1).rows[2].amount == 12, "4*3 and Enter: " .. line(get(1).rows[2]))
			type_in("mt_batch", "64", true, ref)
			expect(get(1).rows[2].batch == 64, "the batch: " .. line(get(1).rows[2]))
			v, by = tab()
			expect(row(by, 1, 2).target == "12" and row(by, 1, 2).batch == "64", "the row after Enter: " .. line(row(by, 1, 2)))
			--- a row added with the item in the hand, its resource changed, cleared
			st.inv[20].set_stack{ name = "stone", count = 1 }
			expect(click("mt_add", "unit", u[4]), "no + button")
			expect(get(4).rows[1].key == "stone" and get(4).rows[1].amount == 0, "a row added: " .. line(get(4).rows[1]))
			v, by = tab()
			expect(row(by, 4, 1).sprite == "item/stone", "the added row is not listed: " .. line(by[u[4]].box))
			st.inv[20].set_stack{ name = "coal", count = 1 }
			click("mt_target", "ref", u[4] .. ":1")
			expect(get(4).rows[1].key == "coal", "another resource: " .. line(get(4).rows[1]))
			expect(window() == "terminal", "after the picker the window is " .. tostring(window()))
			set(4, nil, nil, true, 1)                              -- (the amount from the circuit)
			v, by = tab()
			expect(row(by, 4, 1).field == false and not type_in("mt_amount", "7", true, u[4] .. ":1"), "an amount from the circuit can be typed: "
				.. line(row(by, 4, 1)))
			type_in("mt_batch", "9", true, u[4] .. ":1")
			expect(get(4).rows[1].batch == 9 and get(4).rows[1].circuit, "its batch: " .. line(get(4).rows[1]))
			click("mt_clear", "ref", u[4] .. ":1")
			expect(get(4).rows[1].key == nil, "the row was not cleared: " .. line(get(4).rows[1]))
			st.inv[20].clear()
			click("mt_add", "unit", u[4])
			expect(remote.call(GUI, "stand_in_picker", WHO) == "mt_target", "an empty hand does not open the picker")
			--- the search and the filter
			local function search(text) remote.call(GUI, "stand_in_type", WHO, "term_search", text, false) end
			search("gear")
			v = tab()
			expect(units_of(v) == "1,8" and #v.boxes[1].rows == 1, "the search for gear: " .. units_of(v))
			search("xyzzy")
			v = tab()
			expect(#v.boxes == 0 and v.none, "a search without a match: " .. units_of(v))
			search("")
			set(1, nil, 1, false, 2, 0)
			expect(remote.call(GUI, "stand_in_check", WHO, "fork_me_mt_below", true), "no checkbox Only below target")
			v, by = tab()
			expect(units_of(v) == "1,2,3,5,6,7,8,9" and row(by, 1, 2).id == nil and v.below, "only below target: " .. units_of(v))
			set(9, nil, 1, false, 1)
			v = tab()
			expect(units_of(v) == "1,2,3,5,6,7,8,9", "a row that reaches its target left the list: " .. units_of(v))
			--- Open and Back, the filter kept
			expect(click("mt_open", "unit", u[2]), "no Open button")
			local name, unit = window()
			expect(name == "maintainer" and unit == u[2], "Open: " .. tostring(name) .. " " .. tostring(unit))
			remote.call(GUI, "stand_in_act", WHO, "back")
			name, unit = window()
			v = remote.call(GUI, "stand_in_maintainers", WHO) or { boxes = {} }
			expect(name == "terminal" and unit == sc.term.unit_number and v.below, "Back: " .. tostring(name) .. " " .. line(v.below))
			expect(units_of(v) == "1,2,3,5,6,7,8", "the tab after Back: " .. units_of(v))
			remote.call(GUI, "stand_in_check", WHO, "fork_me_mt_below", false)
			set(9, nil, 500, false, 1)
			--- the Wireless ME Terminal: the terminal window on the access point
			remote.call(GUI, "stand_in_close_window", WHO, false)
			expect(remote.call(GUI, "stand_in_open_named", WHO, "terminal", sc.ap), "the wireless window did not open")
			v = tab()
			expect(units_of(v) == "1,2,3,4,5,6,7,8", "the wireless terminal lists " .. units_of(v))
			click("mt_open", "unit", u[1])
			expect(window() == "maintainer", "Open in the wireless terminal: " .. tostring(window()))
			remote.call(GUI, "stand_in_act", WHO, "back")
			name, unit = window()
			expect(name == "terminal" and unit == sc.ap.unit_number, "Back in the wireless terminal: " .. tostring(name) .. " " .. tostring(unit))
			remote.call(GUI, "stand_in_close_window", WHO, false)
			--- the other network
			remote.call(GUI, "stand_in_open_entity", WHO, sc.oterm)
			v = tab()
			local o = v.boxes[1] and v.boxes[1].rows[1] or {}
			expect(#v.boxes == 1 and v.boxes[1].unit == sc.om.unit_number, "the other network's terminal: " .. line(v.boxes))
			expect(says(o.status, "maint-tab.short-no-cpu") and says(o.tip, "circuit.maintainer-no-cpu"), "without a CPU: " .. line({ o.status, o.tip }))
			remote.call(GUI, "stand_in_close_window", WHO, false)
			--- issue #911: the lists fit the screen (1080p at 100 % and at 150 % UI scale: 720 GUI pixels)
			local small = WHO .. "s"
			for scale, height in pairs({ [1] = 360, [1.5] = 340 }) do
				remote.call(GUI, "stand_in", small, { main = st.inv, index = 9903, gui = true, screen = { height = 1080, scale = scale } })
				remote.call(GUI, "stand_in_open_entity", small, sc.term)
				for _, list in ipairs({ "fork_me_mt_list", "fork_me_jobs", "fork_me_cells" }) do
					local h = remote.call(GUI, "stand_in_scroll_height", small, list)
					expect(h == height, "the height of " .. list .. " at scale " .. scale .. ": " .. tostring(h) .. ", expected " .. height)
				end
				remote.call(GUI, "stand_in_close_window", small, false)
				remote.call(GUI, "stand_in_forget", small)
			end
			--- a maintainer that is gone, clicked before the next refresh
			remote.call(GUI, "stand_in_open_entity", WHO, sc.term)
			tab()
			remote.call(GUI, "stand_in_act", WHO, "mt_page", "next")
			tab()
			m[9].destroy{ raise_destroy = true }
			local texts = #remote.call(GUI, "stand_in_texts", WHO)
			click("mt_open", "unit", u[9])
			expect(window() == "terminal" and #remote.call(GUI, "stand_in_texts", WHO) == texts + 1, "Open on a maintainer that is gone")
			v = tab()
			expect(units_of(v) == "1,2,3,4,5,6,7,8" and v.info[2] == 8, "after it is gone: " .. units_of(v) .. " " .. line(v.info))
			--- the job of 1 fails for want of progress
			expect(remote.call(AC, "test_job", st.job, 1e6), "the job of gears is gone")
			st.phase, st.at = "failed", tick
			return
		end
		if st.phase == "failed" then
			local r = get(1).rows[1]
			local r8 = get(8).rows[1]
			local who = r.fail and r or r8.fail and r8
			if not who then return end
			local i = who == r and 1 or 8
			expect(who.fail.job == st.job and who.fail.why ~= nil, "what the row keeps of the failed job: " .. line(who.fail))
			local v, by = tab()
			local x = row(by, i, 1)
			st.i = i
			expect(says(x.tip, "maint-tab.last-failed-now"), "the tooltip after a failed job: " .. line(x.tip))
			--- without power no status of the last check is shown
			sc.eei.power_production, sc.eei.electric_buffer_size, sc.eei.energy = 0, 0, 0
			st.phase, st.at = "dark", tick
			return
		end
		if st.phase == "dark" then
			local net, why = remote.call(TERM, "problem", sc.term)
			if not (net or why) then return end
			local v, by = tab()
			expect(units_of(v) == "1,2,3,4,5,6,7,8", "without power the tab lists " .. units_of(v))
			reason(by, 1, 2, "no-power", "net.status-no-power")
			sc.eei.electric_buffer_size, sc.eei.power_production, sc.eei.energy = 1e7, 1e6, 1e7
			st.phase, st.at = "light", tick
			return
		end
		if st.phase == "light" then
			if remote.call(TERM, "problem", sc.term) then return end
			--- another mod moves it (a clone, the original destroyed in the same tick): the reason goes along
			local i = st.i
			local clone = m[i].clone{ position = { BX + 6.5 + 2 * i, BY + 13.5 } }
			local had = get(i).rows[1].fail
			m[i].destroy{ raise_destroy = true }
			m[i], st.units[i] = clone, clone.unit_number
			local fails = {}
			H.me_connect(fails, "level maintainers tab", { sc.ctrl, clone })
			expect(#fails == 0, "the moved maintainer: " .. line(fails))
			local now = get(i).rows[1].fail
			expect(had and now and now.job == had.job, "the reason after a move: " .. line({ had, now }))
			remote.call(NET, "store_in_drive", sc.drive, GEAR, 20)
			st.phase, st.at = "reached", tick
			return
		end
		if st.phase == "reached" then
			if get(1).rows[1].fail or get(8).rows[1].fail then return end
			--- (a job started anew still runs until its amount is there)
			local v, by = tab()
			local x = row(by, st.i, 1)
			expect(tostring(x.stock) == "20" and not says(x.tip, "maint-tab.last-failed"), "after the target is reached: " .. line(x))
			return finish()
		end
	end

	function T.running(check) check(storage.mainttab902 and storage.mainttab902.done, "ME Terminal level maintainers tab") end

	return T
end
