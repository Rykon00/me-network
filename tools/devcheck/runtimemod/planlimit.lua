--- Runtime test of me-network issue #932: a lack does not make a crafting plan explode, the plan names the real lack, and a
--- plan that is stopped at the node limit says so. One network with processing patterns only (chests as machines), each scene
--- with items of its own:
---   * chain: a machine from a chain of 9 items with two patterns each, an item with a pattern and a controller of which one
---     is in storage. Without the chain's raw material the plan lacks that alone, with it the plan is ok (on main before the
---     fix: 3028 nodes, the raw material not in the list, the controller and what has a pattern in it);
---   * part: the same with a stock that covers a part of the need; an item whose first pattern's stock is too small takes the
---     second pattern and nothing of the first;
---   * loop: the second pattern of each item of a chain leads back to the item before it;
---   * shared: each item of a chain takes from one stock that is enough for each of them and not for all;
---   * loop only: two items from each other: the red slot's tooltip says so;
---   * limit: a tree of single patterns with more nodes than the limit: `too_complex` in the plan and the preview, what is in
---     storage and what has a pattern is not missing, what was not reached is `unplanned`; the plan line, the slots' tooltips,
---     the message of the Craft button, a level maintainer's status, the Level Maintainers tab, a Crafting Card, and an ME
---     Circuit Interface that sends the real lack alone.
--- Loaded by control.lua: require("planlimit")(H) returns { setup, tick, running }.

local NET, AC, TERM, GUI, C38, IO = "gregtorio-me-network", "gregtorio-me-autocraft", "gregtorio-me-terminal", "gregtorio-me-gui",
	"gregtorio-me-circuit", "gregtorio-me-io"
local BX, BY = 440, 160               -- (inside the cleared test area, TEST_RADIUS of control.lua; clear of the other tests)
local START, TIMEOUT = 720, 1400
local WHO = "planlimit932"
local LIMIT = 3000
local PROVIDERS = 16
local TREE = 11                       -- (levels of the limit scene: about 3 * 2^11 nodes)

return function(H)
	local me_place, me_report = H.me_place, H.me_report
	local T = {}
	local function line(t) return serpent.line(t, { comment = false }) end

	--- the scenes' items (any that stack), their patterns and their stock, the same in every run
	local function scene()
		local names, used = {}, 0
		for name, p in pairs(prototypes.item) do
			if p.type == "item" and not p.hidden and p.stack_size >= 10 and not p.place_as_equipment_result
				and p.get_spoil_ticks() == 0 and not name:find("^me%-") and not name:find("^zz%-") then names[#names + 1] = name end
		end
		table.sort(names)
		local function new()
			used = used + 1
			return names[used]
		end
		local pats, stock = {}, {}
		local function pat(out, inputs, yield)
			local list = {}
			for i = 1, #inputs, 2 do list[#list + 1] = { key = inputs[i], amount = inputs[i + 1] } end
			pats[#pats + 1] = { kind = "processing", inputs = list, outputs = { { key = out, amount = yield or 1 } } }
		end
		local S = {}
		do  -- chain
			local c = { top = new(), raw = new(), base = new(), easy = new(), controller = new(), part = new() }
			S.chain = c
			stock[c.raw], stock[c.controller] = 1000, 1
			local l = {}
			for i = 1, 9 do l[i] = new() end
			pat(c.top, { l[1], 1, c.raw, 1, c.easy, 1, c.controller, 1 })
			pat(c.easy, { c.raw, 1 })
			pat(c.controller, { c.part, 1 })
			for i = 1, 9 do
				local below = l[i + 1] or c.base
				pat(l[i], { below, 1, c.raw, 1 })
				pat(l[i], { below, 1, c.raw, 2 })
			end
		end
		do  -- part
			local c = { top = new(), base = new(), either = new(), few = new(), many = new() }
			S.part = c
			stock[c.base], stock[c.few], stock[c.many] = 3, 3, 10
			local above = c.top
			for i = 1, 8 do
				local below = i == 8 and c.base or new()
				pat(above, { below, 1 })
				pat(above, { below, 2 })
				above = below
			end
			pat(c.either, { c.few, 1 })
			pat(c.either, { c.many, 1 })
		end
		do  -- loop among the alternatives
			local c = { base = new() }
			S.loop = c
			local l = {}
			for i = 1, 9 do l[i] = new() end
			c.top = l[1]
			for i = 1, 9 do
				pat(l[i], { l[i + 1] or c.base, 1 })
				if i > 1 then pat(l[i], { l[i - 1], 1 }) end
			end
		end
		do  -- shared
			local c = { scarce = new() }
			S.shared = c
			stock[c.scarce] = 5
			local l = {}
			for i = 1, 10 do l[i] = new() end
			c.top = l[1]
			for i = 1, 10 do
				if l[i + 1] then
					pat(l[i], { l[i + 1], 1, c.scarce, 1 })
					pat(l[i], { l[i + 1], 1, c.scarce, 2 })
				else pat(l[i], { c.scarce, 1 }) end
			end
		end
		do  -- loop only
			local c = { a = new(), b = new() }
			S.only = c
			pat(c.a, { c.b, 1 })
			pat(c.b, { c.a, 1 })
		end
		do  -- limit
			local c = { top = new(), raw = new(), lack = new(), easy = new(), controller = new(), part = new() }
			S.limit = c
			stock[c.raw], stock[c.controller] = 200000, 1
			local d = new()
			pat(c.top, { d, 1, c.controller, 1, c.easy, 1, c.lack, 7 })
			pat(c.easy, { c.raw, 1 })
			pat(c.controller, { c.part, 1 })
			for i = 1, TREE do
				local e, f, below = new(), new(), i == TREE and c.raw or new()
				pat(d, { e, 1, f, 1 })
				pat(e, { below, 1 })
				pat(f, { below, 1 })
				d = below
			end
		end
		return S, pats, stock, names[used] ~= nil
	end

	function T.setup(s)
		local fails = {}
		local what = "plan limit"
		local S, pats, stock, enough = scene()
		if not enough then return { what .. ": not enough items for the scenes" } end
		H.power(s, fails, what, BX, BY)
		H.power(s, fails, what, BX + 24, BY - 4)
		H.power(s, fails, what, BX + 40, BY - 4)
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, stock)
		local term = me_place(s, fails, what, "me-terminal", BX + 10.5, BY - 0.5)
		H.cable_row(s, fails, BX + 8, BX + 14 + 2 * PROVIDERS, BY)
		local members = { ctrl, drive, term, me_place(s, fails, what, "me-256k-crafting-storage", BX + 12.5, BY - 0.5) }
		local maint = me_place(s, fails, what, "me-level-maintainer", BX + 9.5, BY + 1.5)
		local circ = me_place(s, fails, what, "me-circuit-interface", BX + 11.5, BY + 1.5)
		local bus = me_place(s, fails, what, "me-export-bus", BX + 13.5, BY + 1.5, { direction = defines.direction.south })
		me_place(s, fails, what, "iron-chest", BX + 13.5, BY + 2.5)
		for _, e in ipairs({ maint, circ, bus }) do members[#members + 1] = e end
		if #pats > 9 * PROVIDERS then fails[#fails + 1] = what .. ": " .. #pats .. " patterns need more providers" end
		for i = 1, PROVIDERS do
			local p = me_place(s, fails, what, "me-pattern-provider", BX + 14.5 + 2 * i, BY + 1.5)
			me_place(s, fails, what, "steel-chest", BX + 14.5 + 2 * i, BY + 2.5)
			members[#members + 1] = p
			if p then
				local some = {}
				for k = 9 * i - 8, math.min(9 * i, #pats) do some[#some + 1] = pats[k] end
				give_patterns(p, some, fails)
			end
		end
		H.me_connect(fails, what, members)
		if circ then remote.call(C38, "set_circuit_mode", circ, "missing") end
		storage.planlimit932_scene = { S = S, ctrl = ctrl, term = term, maint = maint, circ = circ, bus = bus }
		return fails
	end

	--- the first part of the LocalisedString `ls` with the locale key `key`
	local function part(ls, key)
		if type(ls) ~= "table" then return nil end
		if ls[1] == key then return ls end
		for i = 2, #ls do
			local p = part(ls[i], key)
			if p then return p end
		end
		return nil
	end

	--- what a circuit interface sends: { [item name] = amount }
	local function out(e)
		local cb = e.get_control_behavior()
		local sec = cb and cb.sections_count > 0 and cb.get_section(1)
		local t = {}
		for _, f in pairs(sec and sec.filters or {}) do if f.value then t[f.value.name] = f.min end end
		return t
	end

	function T.tick()
		local tick = game.tick
		local st = storage.planlimit932
		if tick < START or (st and st.done) then return end
		local sc = storage.planlimit932_scene
		if not st then
			st = { problems = {} }
			storage.planlimit932 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local function finish()
			st.done = true
			pcall(remote.call, GUI, "stand_in_forget", WHO)
			if sc and sc.maint and sc.maint.valid then remote.call(C38, "set_maintainer", sc.maint, nil, 0, false, 1, 0) end
			if sc and sc.bus and sc.bus.valid then sc.bus.destroy{ raise_destroy = true } end
			me_report("PLANLIMIT", "crafting plans: the real lack, and the limit of a plan (issue #932)", problems,
				"9 levels with 2 patterns: only the raw material is missing; a part of it in storage, a loop among the patterns, a "
				.. "shared stock; a loop's tooltip; a plan at the limit in the preview, the window, the message, a level maintainer, "
				.. "a Crafting Card and the circuit signals")
		end
		if not (sc and sc.ctrl and sc.ctrl.valid and sc.term and sc.maint and sc.circ and sc.bus) then
			expect(false, "the scene is missing")
			return finish()
		end
		local S = sc.S
		local function plan(key, n) return remote.call(AC, "plan", sc.ctrl, key, n, true) or {} end
		local function only(p, missing, what)
			expect(not p.ok and line(p.missing) == line(missing) and not p.too_complex and not next(p.unplanned or {})
				and not next(p.loops or { true }), what .. ": missing " .. line(missing) .. " expected, got "
				.. line({ ok = p.ok, missing = p.missing, too_complex = p.too_complex, loops = p.loops, nodes = p.nodes }))
		end
		if not st.phase then
			local c = S.chain
			only(plan(c.top, 1), { [c.base] = 1 }, "chain without the raw material")
			remote.call(NET, "insert", sc.ctrl, c.base, 1)
			local p = plan(c.top, 1)
			expect(p.ok and not p.too_complex and p.reserve[c.controller] == 1 and p.reserve[c.base] == 1,
				"chain with the raw material: " .. line({ ok = p.ok, missing = p.missing, reserve = p.reserve, nodes = p.nodes }))
			c = S.part
			only(plan(c.top, 10), { [c.base] = 7 }, "3 of 10 in storage")
			p = plan(c.either, 4)
			expect(p.ok and line(p.reserve) == line({ [c.many] = 4 }), "a stock that covers the first pattern in part: "
				.. line({ ok = p.ok, missing = p.missing, reserve = p.reserve }))
			p = plan(c.either, 12)
			expect(not p.ok and line(p.missing) == line({ [c.few] = 9 }), "neither pattern's stock is enough: " .. line(p.missing))
			c = S.loop
			only(plan(c.top, 1), { [c.base] = 1 }, "a loop among the patterns")
			remote.call(NET, "insert", sc.ctrl, c.base, 1)
			p = plan(c.top, 1)
			expect(p.ok, "a loop among the patterns, with the raw material: " .. line(p.missing))
			c = S.shared
			only(plan(c.top, 1), { [c.scarce] = 5 }, "a shared stock")
			p = plan(S.only.a, 1)
			expect(not p.ok and p.missing[S.only.a] == 1 and p.loops[S.only.a], "the loop: " .. line({ p.missing, p.loops }))

			--- the limit
			c = S.limit
			p = plan(c.top, 1)
			local un = p.unplanned or {}
			expect(p.too_complex and p.nodes > LIMIT and not p.ok, "the big plan reaches the limit: " .. line({ p.too_complex, p.nodes }))
			expect(line(p.missing) == line({ [c.lack] = 7 }), "the big plan lacks 7 " .. c.lack .. " alone: " .. line(p.missing))
			expect(un[c.easy] == 1 and not un[c.controller] and not un[c.raw] and not un[c.lack],
				"what the big plan did not reach: " .. line(p.unplanned))
			expect(p.reserve and p.reserve[c.controller] == 1, "the controller in storage is used: " .. line(p.reserve))
			local pre = remote.call(TERM, "craft_preview", sc.term, c.top, 1)
			expect(not pre.ok and pre.reason == "too-complex" and pre.too_complex and line(pre.missing) == line(p.missing)
				and line(pre.unplanned) == line(p.unplanned), "the preview: " .. line({ pre.reason, pre.too_complex, pre.missing }))
			local _, why = remote.call(AC, "start", sc.term, c.top, 1)
			expect(why == "too-complex", "the start's reason: " .. tostring(why))

			--- the Crafting tab's window
			local inv = game.create_inventory(10)
			remote.call(GUI, "stand_in", WHO, { main = inv, index = 9932, gui = true })
			remote.call(GUI, "stand_in_open_entity", WHO, sc.term)
			remote.call(GUI, "stand_in_select_tab", WHO, "fork_me_tabs", 2)
			local function tips(key)
				expect(remote.call(GUI, "stand_in_slot_click", WHO, "term_pick", "key", key), key .. " is in the crafting grid")
				local caption = remote.call(GUI, "stand_in_caption", WHO, "fork_me_plan")
				local t = {}
				for _, b in ipairs(remote.call(GUI, "stand_in_numbers", WHO, "fork_me_plan_grid") or {}) do
					t[#t + 1] = { sprite = b.sprite, tip = b.tooltip, n = b.number }
				end
				return caption, t
			end
			local function slots(t, key)
				local list = {}
				for _, b in ipairs(t) do if part(b.tip, key) then list[#list + 1] = b.sprite end end
				return list
			end
			local caption, t = tips(c.top)
			expect(part(caption, "fork-me-gui.plan-too-complex"), "the plan line at the limit: " .. line(caption))
			expect(line(slots(t, "fork-me-gui.missing-tooltip")) == line({ "item/" .. c.lack }), "the slots that are missing: "
				.. line(slots(t, "fork-me-gui.missing-tooltip")))
			expect(#slots(t, "fork-me-gui.unplanned-tooltip") == table_size(un), "the slots that were not planned: "
				.. line(slots(t, "fork-me-gui.unplanned-tooltip")) .. " of " .. table_size(un))
			caption, t = tips(S.only.a)
			expect(line(slots(t, "fork-me-gui.missing-loop-tooltip")) == line({ "item/" .. S.only.a })
				and #slots(t, "fork-me-gui.missing-tooltip") == 0, "the loop's slot: " .. line(t))
			remote.call(GUI, "stand_in_close_window", WHO, false)
			remote.call(GUI, "stand_in_forget", WHO)
			inv.destroy()
			local ok, msg = pcall(remote.call, TERM, "craft_refusal", sc.term, c.top, 1)
			expect(ok and part(msg, "fork-me-craft.error-too-complex") and part(msg, "fork-me-craft.plan-missing"),
				"the message of the Craft button: " .. line(msg))

			--- the automation: a level maintainer and an export bus with a Crafting Card
			remote.call(C38, "set_maintainer", sc.maint, c.top, 1, false, 1, 0)
			local card = game.create_inventory(1)
			card[1].set_stack{ name = "me-crafting-card", count = 1 }
			local refused = remote.call(IO, "bus_card_click", sc.bus, 1, card[1], card, false)
			expect(refused == nil, "the Crafting Card goes into the export bus: " .. tostring(refused))
			card.destroy()
			remote.call(IO, "set_bus_filters", sc.bus, { c.top })
			st.phase = "auto"
			return
		end
		--- the automation's turn
		local c = S.limit
		local m = remote.call(C38, "get_maintainer", sc.maint)
		local b = remote.call(IO, "bus_info", sc.bus) or {}
		local sent = out(sc.circ)
		local status = remote.call(C38, "maintainer_status", sc.maint)
		if not (m and m.status == "too-complex" and b.craft == "too-complex" and sent[c.lack]) and tick < TIMEOUT then return end
		expect(m and m.status == "too-complex", "the level maintainer's status: " .. line(m and { m.status, m.missing }))
		expect(part(status, "fork-me-circuit.maintainer-too-complex") and part(status, "fork-me-craft.plan-missing"),
			"the level maintainer's text: " .. line(status))
		--- issue #939: the row of its window has a short text (the window is as wide as it), the reason is in the tooltip
		local inv = game.create_inventory(10)
		remote.call(GUI, "stand_in", WHO, { main = inv, index = 9932, gui = true })
		remote.call(GUI, "stand_in_open_entity", WHO, sc.maint)
		local row = remote.call(GUI, "stand_in_caption", WHO, "fork_me_maint_row_1")
		local tip = remote.call(GUI, "stand_in_caption", WHO, "fork_me_maint_row_1", "tooltip")
		expect(part(row, "fork-me-maint-tab.short-too-complex") and not part(row, "fork-me-circuit.maintainer-too-complex"),
			"the row of the level maintainer's window is short: " .. line(row))
		expect(part(tip, "fork-me-circuit.maintainer-too-complex") and part(tip, "fork-me-craft.plan-missing"),
			"its tooltip has the whole reason: " .. line(tip))
		remote.call(GUI, "stand_in_close_window", WHO, false)
		remote.call(GUI, "stand_in_forget", WHO)
		inv.destroy()
		expect(b.craft == "too-complex", "the export bus's Crafting Card: " .. tostring(b.craft))
		expect((sent[c.lack] or 0) >= 7 and table_size(sent) == 1, "the circuit interface sends the " .. c.lack .. " alone: " .. line(sent))
		finish()
	end

	function T.running(check) check(storage.planlimit932 and storage.planlimit932.done, "Crafting plans: the limit of a plan") end

	return T
end
