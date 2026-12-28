--- Runtime test of me-network issue #896: encoded patterns for all qualities. One network with plates, stone and coal in
--- normal and uncommon, four Crafting CPUs, a terminal, a pattern terminal, a level maintainer and pattern providers of one
--- priority, each with one pattern in one slot unless said otherwise:
---   * G, a crafting pattern for all qualities (1 iron plate -> 1 iron stick) at an assembling machine, F, the same recipe in
---     uncommon only at another one: uncommon sticks go to F's machine first although G was built before, normal ones to G's,
---     and with a higher priority of G to G's; both jobs end, and each took the plates of its own quality only;
---   * P, a processing pattern for all qualities into a chest (1 stone and 1 uncommon coal -> 1 stone brick): the row of the
---     fixed quality stays uncommon in both qualities. Its jobs run while the game is saved at tick 500 (the test plays the
---     machine after that), so the loaded game ends them too;
---   * W, two slots: a recipe without an item ingredient (water -> wooden chest) is craftable in normal only, and one with an
---     item and a fluid product (1 copper plate -> 1 copper cable, crude oil) is a source of the oil in normal only;
---   * E, a processing pattern of gears that still names the stick recipe (loaded from it, the rows changed by hand): the machine
---     keeps the gear recipe set on it, and the job of gears ends;
---   * a quality the force has not unlocked is not craftable, one a script unlocks is after the round robin rescan, one a
---     technology unlocks at once, both without encoding again;
---   * the editor (the checkbox, the recipe's quality, encode, load, clear), settings paste, a blueprint, a level maintainer
---     that keeps uncommon sticks;
---   * the Crafting tab: one entry per item with the sums of its qualities, a click picks normal, the drop-down offers the
---     craftable qualities, the quality filter hides what is not craftable in it and moves the pick.
--- Without the quality mod or the recipes: nothing to check.
--- Loaded by control.lua: require("allquality")(H) returns { setup, tick, running }.

local NET, AC, PT = "gregtorio-me-network", "gregtorio-me-autocraft", "gregtorio-me-pattern-terminal"
local TERM, GUI, C = "gregtorio-me-terminal", "gregtorio-me-gui", "gregtorio-me-circuit"
local BX, BY = 1240, -100                -- (outside the cleared test area: its own ground)
local START, RETURN, TIMEOUT = 200, 540, 1300      -- (RETURN: after the save at tick 500)
local WHO, INDEX = "allquality896", 9896
local Q = "uncommon"
local STICK, BRICK = "iron-stick", "stone-brick"
local R_STICK, R_WELL, R_MIXED = "zz-devcheck-qu-stick", "zz-devcheck-aq-well", "zz-devcheck-aq-mixed"
local R_GEAR, GEAR, GEARS = "zz-devcheck-aq-gear", "iron-gear-wheel", 3
local WELL, CABLE, OIL = "wooden-chest", "copper-cable", "fluid/crude-oil"
local STOCK, STICKS, BRICKS = 50, 6, 2
local BRICK_PATTERN = { kind = "processing", inputs = { { key = "stone", amount = 1 }, { key = "coal@" .. Q, amount = 1 } },
	outputs = { { key = BRICK, amount = 1 } }, all_qualities = true }

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}
	local function line(t) return serpent.line(t, { comment = false }) end

	local function usable()
		return prototypes.quality[Q] ~= nil and prototypes.recipe[R_STICK] ~= nil and prototypes.recipe[R_WELL] ~= nil
	end

	function T.setup(s)
		local fails = {}
		local what = "all qualities"
		if not usable() then return fails end
		local tiles = {}
		for x = BX - 4, BX + 48 do
			for y = BY - 8, BY + 18 do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		for _, e in pairs(s.find_entities_filtered{ area = { { BX - 4, BY - 8 }, { BX + 49, BY + 19 } }, force = { "neutral", "enemy" } }) do
			if e.type ~= "resource" then e.destroy() end
		end
		power(s, fails, what, BX, BY)
		me_place(s, fails, what, "substation", BX + 18, BY + 8)
		me_place(s, fails, what, "substation", BX + 34, BY + 8)
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, { ["iron-plate"] = STOCK, ["copper-plate"] = STOCK,
			stone = STOCK, coal = STOCK, ["me-blank-pattern"] = 5 }, "16k")
		local sc = { ctrl = ctrl, drive = drive }
		sc.term = me_place(s, fails, what, "me-terminal", BX + 12.5, BY - 2.5)
		sc.pterm = me_place(s, fails, what, "me-pattern-terminal", BX + 16.5, BY - 2.5)
		sc.maint = me_place(s, fails, what, "me-level-maintainer", BX + 20.5, BY - 2.5)
		local members = { ctrl, drive, sc.term, sc.pterm, sc.maint }
		for i = 0, 3 do members[#members + 1] = H.place_cpu(s, fails, what, BX + 11 + 3 * i, BY + 4) end
		if ctrl then
			local force = ctrl.force
			force.unlock_quality(Q)
			for _, r in ipairs({ R_STICK, R_WELL, R_MIXED, R_GEAR }) do force.recipes[r].enabled = true end
		end
		local function provider(name, x, machine, defs)
			local p = me_place(s, fails, what, "me-pattern-provider", BX + x, BY + 10.5)
			sc[name] = p
			members[#members + 1] = p
			if machine then sc[name .. "_machine"] = me_place(s, fails, what, machine, BX + x, BY + (machine == "iron-chest" and 11.5 or 12.5)) end
			if p and H.give_patterns(p, defs, fails) ~= #defs then fails[#fails + 1] = what .. ": patterns of " .. name end
		end
		provider("G", 14.5, "assembling-machine-3", { { kind = "crafting", recipe = R_STICK, all_qualities = true } })
		provider("F", 19.5, "assembling-machine-3", { { kind = "crafting", recipe = R_STICK, quality = Q } })
		provider("P", 24.5, "iron-chest", { BRICK_PATTERN })
		provider("W", 29.5, "assembling-machine-3", { { kind = "crafting", recipe = R_WELL, all_qualities = true },
			{ kind = "crafting", recipe = R_MIXED, all_qualities = true } })
		provider("D", 34.5, nil, {})                                       -- (the settings paste's destination)
		provider("E", 39.5, "assembling-machine-3", { { kind = "processing", recipe = R_STICK, inputs = { { key = "iron-plate", amount = 2 } },
			outputs = { { key = GEAR, amount = 1 } } } })
		if sc.E_machine then sc.E_machine.set_recipe(R_GEAR) end
		H.me_connect(fails, what, members)
		storage.allquality896_scene = sc
		return fails
	end

	--- the editor and the pattern item
	local function editor_checks(sc, expect)
		local force = sc.ctrl.force
		local ed = remote.call(PT, "new_editor")
		local ok, why
		ok, why, ed = remote.call(PT, "set_editor_recipe", force, ed, R_STICK, Q)
		local plain = ok and remote.call(PT, "pattern_of", force, ed)
		expect(plain and plain.quality == Q and plain.all_qualities == nil, "the editor without the option: " .. line({ why, plain }))
		ed = remote.call(PT, "set_editor_all", ed, true)
		expect(ed.all and ed.quality == nil, "the checkbox does not set the recipe's quality back to normal: " .. line(ed))
		ok, why, ed = remote.call(PT, "set_editor_recipe", force, ed, { name = R_STICK, quality = Q })
		expect(ok and ed.quality == nil, "the chooser's quality with the option: " .. line({ ok, why, ed.quality }))
		local def = remote.call(PT, "pattern_of", force, ed)
		expect(def and def.all_qualities and def.quality == nil and def.outputs[1].key == STICK, "the pattern of all qualities: " .. line(def))
		--- processing: the rows in the recipe's quality follow the option, another row stays
		local pe = remote.call(PT, "new_editor")
		pe.mode = "processing"
		ok, why, pe = remote.call(PT, "set_editor_recipe", force, pe, R_STICK, Q)
		ok, pe = remote.call(PT, "set_editor_row", pe, "inputs", 2, "coal@" .. (prototypes.quality.rare and "rare" or "normal"), 3)
		pe = remote.call(PT, "set_editor_all", pe, true)
		def = remote.call(PT, "pattern_of", force, pe)
		expect(def and def.all_qualities and def.inputs[1].key == "iron-plate" and def.outputs[1].key == STICK and def.inputs[2]
			and (not prototypes.quality.rare or def.inputs[2].key == "coal@rare"), "processing rows with the option: " .. line({ why, def }))
		--- the recipe a processing pattern names: kept with other amounts and without a row, gone with a row that is not the recipe's
		pe = remote.call(PT, "new_editor")
		pe.mode = "processing"
		ok, why, pe = remote.call(PT, "set_editor_recipe", force, pe, R_MIXED)
		ok, pe = remote.call(PT, "set_editor_row", pe, "inputs", 1, nil, 4)
		for i, row in pairs(pe.outputs) do if row.key == OIL then ok, pe = remote.call(PT, "set_editor_row", pe, "outputs", i, false) end end
		def = remote.call(PT, "pattern_of", force, pe)
		expect(def and def.recipe == R_MIXED and def.inputs[1].amount == 4 and #def.outputs == 1, "other amounts, no byproduct: " .. line(def))
		ok, pe = remote.call(PT, "set_editor_row", pe, "inputs", 1, "copper-plate@" .. Q)
		expect(pe.recipe == R_MIXED, "a row in another quality takes the editor's recipe away")
		ok, pe = remote.call(PT, "set_editor_row", pe, "outputs", 1, GEAR)
		def = remote.call(PT, "pattern_of", force, pe)
		expect(pe.recipe == nil and def and def.recipe == nil, "a product the recipe does not have: " .. line({ pe.recipe, def }))
		--- encode, load, clear through the block
		local slots = remote.call(PT, "inventory", sc.pterm)
		local where = remote.call(PT, "encode", sc.pterm, force, ed)
		local info = slots[2].valid_for_read and remote.call(PT, "pattern_info", slots[2])
		expect(where == "output" and info and info.all_qualities and info.id == "a/c/" .. R_STICK, "encoded: " .. line({ where, info }))
		local desc = slots[2].valid_for_read and line(slots[2].custom_description) or ""
		expect(desc:find("tip-all-qualities", 1, true), "the item's description does not say all qualities: " .. desc)
		local hand, inv = game.create_inventory(1), game.create_inventory(4)
		local _, _, loaded = remote.call(PT, "load_pattern", sc.pterm, hand[1], remote.call(PT, "new_editor"))
		expect(loaded and loaded.all and loaded.recipe == R_STICK, "loaded: " .. line(loaded))
		hand[1].set_stack(slots[2])
		slots[2].clear()
		expect(remote.call(PT, "clear", sc.pterm, hand[1], inv) and hand[1].valid_for_read and hand[1].name == "me-blank-pattern",
			"clearing the pattern in hand")
		hand[1].clear()
		--- the pattern of one quality keeps its id
		local tmp = game.create_inventory(2)
		tmp.insert{ name = "me-blank-pattern", count = 1 }
		remote.call(PT, "encode_def", tmp, nil, { kind = "crafting", recipe = R_STICK, quality = Q })
		local st = tmp.find_item_stack("me-encoded-pattern")
		info = st and remote.call(PT, "pattern_info", st)
		expect(info and info.id == "c/" .. R_STICK .. "@" .. Q and not info.all_qualities, "the fixed pattern's id: " .. line(info))
		tmp.destroy() hand.destroy() inv.destroy()
		--- the checkbox in the window
		local main = game.create_inventory(10)
		remote.call(GUI, "stand_in", WHO, { main = main, index = INDEX, gui = true })
		local opened, err = pcall(remote.call, GUI, "stand_in_open_entity", WHO, sc.pterm)
		expect(opened, "the pattern terminal's window: " .. tostring(err))
		if opened then
			expect(remote.call(GUI, "stand_in_check", WHO, "fork_me_pat_all", true), "no checkbox in the pattern terminal")
			local now = remote.call(PT, "player_editor", INDEX)
			expect(now and now.all, "the checkbox does not reach the editor: " .. line(now))
			remote.call(GUI, "stand_in_check", WHO, "fork_me_pat_all", false)
			--- issue #900: "Load pattern" and "Clear pattern" give a message only when they refuse
			local function click(act) return remote.call(GUI, "stand_in_act", WHO, act) end
			local function texts() return remote.call(GUI, "stand_in_texts", WHO) end
			for i, act in ipairs({ "pat_load", "pat_clear" }) do
				local clicked = click(act)
				local said = texts()
				expect(clicked and #said == i and said[i][1] == "fork-me-net.error-no-pattern-in-hand", act .. " without a pattern says " .. line(said))
			end
			remote.call(PT, "encode", sc.pterm, force, ed)
			expect(slots[2].valid_for_read and click("pat_load") and #texts() == 2, "Load pattern worked and says " .. line(texts()))
			now = remote.call(PT, "player_editor", INDEX)
			expect(now and now.recipe == R_STICK and now.all, "Load pattern in the window: " .. line(now))
			expect(click("pat_clear") and not slots[2].valid_for_read and #texts() == 2, "Clear pattern worked and says " .. line(texts()))
			slots[1].clear()
			remote.call(GUI, "stand_in_close_window", WHO, false)
		end
		remote.call(GUI, "stand_in_forget", WHO)
		main.destroy()
	end

	--- the Crafting tab's list and its window; the network can craft sticks, bricks and cables in normal and uncommon (and what
	--- else is unlocked), the well's chests in normal only
	local function tab_checks(sc, expect)
		local function find(list, id)
			local hit, n = nil, 0
			for _, e in ipairs(list) do
				if e.craft == id or e.craft:match("^" .. id:gsub("%-", "%%-") .. "@") then hit, n = e, n + 1 end
			end
			return hit, n
		end
		local list = remote.call(TERM, "craft_list", sc.term, "", nil, 1)
		local e, n = find(list, STICK)
		expect(n == 1 and e.key == STICK and e.craft == STICK and #e.all >= 2 and e.all[1] == STICK and e.all[2] == STICK .. "@" .. Q,
			"sticks in the Crafting tab: " .. n .. " entries, " .. line(e))
		local sum = 0
		for _, key in ipairs(e and e.all or {}) do sum = sum + remote.call(NET, "count", sc.ctrl, STICK, key:match("@(.+)$") or "normal") end
		expect(e and e.count == sum and sum > 0, "the number of the sticks: " .. tostring(e and e.count) .. ", stock " .. sum)
		e, n = find(list, WELL)
		expect(n == 1 and #e.all == 1, "the well's chest: " .. line(e))
		local oil = 0
		for _, x in ipairs(list) do if x.key == OIL then oil = oil + 1 end end
		expect(oil == 1, "crude oil: " .. oil .. " entries")
		list = remote.call(TERM, "craft_list", sc.term, "", { cmp = "=", name = Q }, 1)
		e, n = find(list, STICK)
		expect(n == 1 and e.craft == STICK .. "@" .. Q and #e.rows == 1 and not find(list, WELL), "the tab with the filter = " .. Q .. ": " .. line(list))

		local main = game.create_inventory(10)
		remote.call(GUI, "stand_in", WHO, { main = main, index = INDEX, gui = true })
		local ok, err = pcall(remote.call, GUI, "stand_in_open_entity", WHO, sc.term)
		expect(ok, "the terminal's window: " .. tostring(err))
		if not ok then return end
		remote.call(GUI, "stand_in_select_tab", WHO, "fork_me_tabs", 2)
		local function pick() return remote.call(TERM, "player_pick", INDEX) end
		local function shown(name)
			local c = 0
			for _, b in ipairs(remote.call(GUI, "stand_in_numbers", WHO, "fork_me_craft_grid")) do
				if b.sprite == "item/" .. name then c = c + 1 end
			end
			return c
		end
		expect(shown(STICK) == 1 and shown(WELL) == 1, "buttons of sticks and wooden chests: " .. shown(STICK) .. ", " .. shown(WELL))
		remote.call(GUI, "stand_in_slot_click", WHO, "term_pick", "key", STICK)
		expect(pick() == STICK, "a click picks " .. tostring(pick()))
		expect(remote.call(GUI, "stand_in_choose", WHO, "term_pick_quality", 2) and pick() == STICK .. "@" .. Q,
			"the drop-down picks " .. tostring(pick()))
		--- the filter: an item not craftable in it is hidden, a new click takes its quality; back to normal the pick follows
		local names = remote.call(TERM, "quality_filter_index", Q)
		remote.call(GUI, "stand_in_choose", WHO, "term_quality", names)
		expect(shown(STICK) == 1 and shown(WELL) == 0, "with the filter: sticks " .. shown(STICK) .. ", wooden chests " .. shown(WELL))
		remote.call(GUI, "stand_in_slot_click", WHO, "term_pick", "key", CABLE .. "@" .. Q)
		expect(pick() == CABLE .. "@" .. Q, "a click with the filter picks " .. tostring(pick()))
		remote.call(GUI, "stand_in_choose", WHO, "term_quality", remote.call(TERM, "quality_filter_index", "normal"))
		expect(pick() == CABLE, "the filter back to normal picks " .. tostring(pick()))
		remote.call(GUI, "stand_in_choose", WHO, "term_quality", 1)
		remote.call(GUI, "stand_in_close_window", WHO, false)
		remote.call(GUI, "stand_in_forget", WHO)
		main.destroy()
	end

	function T.tick()
		local tick = game.tick
		local st = storage.allquality896
		if tick < START or (st and st.done) then return end
		local sc = storage.allquality896_scene
		if not st then
			st = { problems = {}, jobs = {}, ended = {} }
			storage.allquality896 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local function finish(note)
			st.done = true
			for _, id in pairs(st.jobs) do pcall(remote.call, AC, "cancel", id) end
			me_report("ALLQUALITY", "Encoded patterns for all qualities", problems, note or ("one slot crafts normal and uncommon with "
				.. "their own ingredients, a row of a fixed quality, no better quality from fluids and none for them, the fixed "
				.. "pattern first, a quality unlocked later (" .. tostring(st.note) .. "), editor, paste, blueprint, maintainer, "
				.. "jobs over a save, one entry per item in the Crafting tab, a changed pattern without its old recipe (tick " .. tick .. ")"))
		end
		if not usable() then return finish("no quality mod or no test recipes: nothing to check") end
		for _, n in ipairs({ "ctrl", "term", "pterm", "maint", "G", "F", "P", "W", "D", "E", "G_machine", "F_machine", "P_machine", "E_machine" }) do
			if not (sc and sc[n] and sc[n].valid) then expect(false, "missing: " .. n) end
		end
		if #problems > 0 and not st.started then return finish() end
		local force = sc.ctrl.force
		local function count(name, q) return remote.call(NET, "count", sc.ctrl, name, q or "normal") end
		local function targets(id) return (remote.call(AC, "pattern_targets", sc.ctrl))[id] or {} end
		local craftable = {}
		for _, k in pairs(remote.call(AC, "craftable", sc.ctrl) or {}) do craftable[k] = true end

		if not st.started then
			st.started = tick
			for _, name in ipairs({ "iron-plate", "copper-plate", "stone", "coal" }) do
				remote.call(NET, "store_in_drive", sc.drive, name, STOCK, Q)
				expect(count(name) == STOCK and count(name, Q) == STOCK, "stock of " .. name .. ": " .. count(name) .. ", " .. count(name, Q))
			end
			editor_checks(sc, expect)
			for _, k in ipairs({ STICK, BRICK, CABLE }) do
				expect(craftable[k] and craftable[k .. "@" .. Q], k .. " is not craftable in normal and uncommon")
			end
			expect(craftable[WELL] and not craftable[WELL .. "@" .. Q], "a recipe without an item ingredient in uncommon")
			expect(craftable[OIL], "crude oil is not craftable")
			local plan = remote.call(AC, "plan", sc.ctrl, OIL, 10, true) or {}
			expect(plan.ok and plan.pids and #plan.pids == 1 and plan.pids[1] == "c/" .. R_MIXED, "the plan for crude oil: " .. line(plan))
			plan = remote.call(AC, "plan", sc.ctrl, OIL, 10 * (STOCK + 1), true) or {}
			expect(not plan.ok, "crude oil from uncommon copper: " .. line(plan))
			--- the provider's window data: one slot, usable
			local slot = remote.call(AC, "provider_info", sc.G).slots[1]
			expect(slot and slot.ok and slot.all_qualities and slot.machines == 1, "the provider's slot: " .. line(slot))
			local ignored = remote.call(AC, "ignored", sc.ctrl)
			expect(ignored.total == 0, "ignored patterns: " .. line(ignored))
			--- the fixed pattern's machine first, a higher priority before it
			local id, a, f = "c/" .. R_STICK .. "@" .. Q, sc.G_machine.unit_number, sc.F_machine.unit_number
			local t = targets(id)
			expect(#t == 2 and t[1] == f and t[2] == a, "machines of uncommon sticks: " .. line(t) .. ", fixed " .. f .. ", all " .. a)
			expect(line(targets("c/" .. R_STICK)) == line({ a }), "machines of normal sticks: " .. line(targets("c/" .. R_STICK)))
			remote.call(AC, "set_priority", sc.G, 5)
			t = targets(id)
			expect(#t == 2 and t[1] == a, "machines of uncommon sticks with a higher priority: " .. line(t))
			remote.call(AC, "set_priority", sc.G, 0)
			--- jobs
			for name, j in pairs({ stick = { STICK, STICKS }, stick_q = { STICK .. "@" .. Q, STICKS }, brick = { BRICK, BRICKS },
				brick_q = { BRICK .. "@" .. Q, BRICKS } }) do
				local job, why = remote.call(AC, "start", sc.ctrl, j[1], j[2])
				expect(job ~= nil, "the job " .. name .. " did not start: " .. tostring(why))
				st.jobs[name] = job
			end
			return
		end

		if not st.locked then
			st.locked = true
			--- a quality that is not unlocked; then a script unlocks one, a technology the other
			st.note = {}
			for _, q in ipairs({ "rare", "epic" }) do
				if prototypes.quality[q] and not force.is_quality_unlocked(q) then
					expect(not craftable[STICK .. "@" .. q], "a locked quality is craftable: " .. q)
					if q == "rare" then
						force.unlock_quality(q)
						st.script_q, st.script_tick = q, tick
						st.note[#st.note + 1] = q .. " by script"
					else
						for _, tech in pairs(force.technologies) do
							local gives = false
							for _, e in pairs(tech.prototype.effects or {}) do gives = gives or (e.type == "unlock-quality" and e.quality == q) end
							if gives and not tech.researched then
								tech.researched = true
								local now = false
								for _, k in pairs(remote.call(AC, "craftable", sc.ctrl) or {}) do now = now or k == STICK .. "@" .. q end
								expect(now, q .. " is not craftable in the tick its technology was researched")
								st.note[#st.note + 1] = q .. " by technology"
								break
							end
						end
					end
				end
			end
			st.note = #st.note > 0 and table.concat(st.note, ", ") or "every quality was unlocked"
		end
		if st.script_q and craftable[STICK .. "@" .. st.script_q] then
			st.note = st.note .. ", found after " .. (tick - st.script_tick) .. " ticks"
			st.script_q = nil
		end

		--- P: the test is the machine behind the chest, after the save
		local inv = sc.P_machine.get_inventory(defines.inventory.chest)
		if tick >= RETURN then
			if not st.jobs.gear and not st.ended.gear then           -- (late: a CPU is free, and #752's busy machines are measured)
				local job, why = remote.call(AC, "start", sc.ctrl, GEAR, GEARS)
				expect(job ~= nil, "the job gear did not start: " .. tostring(why))
				st.jobs.gear, st.ended.gear = job, job == nil or nil
			end
			for _, q in ipairs({ "normal", Q }) do
				local n = inv.get_item_count{ name = "stone", quality = q }
				if n > 0 and inv.get_item_count{ name = "coal", quality = Q } >= n then
					inv.remove{ name = "stone", quality = q, count = n }
					inv.remove{ name = "coal", quality = Q, count = n }
					remote.call(NET, "insert", sc.ctrl, BRICK, n, q)
				end
			end
		elseif tick == RETURN - 1 then
			local j = remote.call(AC, "job", st.jobs.brick_q) or {}
			expect(j.status ~= "done", "the brick job did not wait over the save: " .. tostring(j.status))
		end
		expect(inv.get_item_count{ name = "coal", quality = "normal" } == 0, "normal coal for a row of uncommon coal")

		for _, name in ipairs({ "stick", "stick_q", "brick", "brick_q", "gear" }) do
			if st.jobs[name] and not st.ended[name] then
				local j = remote.call(AC, "job", st.jobs[name]) or {}
				if j.status == "done" or j.status == "failed" or j.status == "cancelled" or not j.status then
					st.ended[name] = true
					expect(j.status == "done", "the job " .. name .. ": " .. line({ j.status, j.reason, j.wait }))
				end
			end
		end
		if tick > TIMEOUT then
			expect(false, "not finished: jobs ended " .. line(st.ended) .. ", waiting for the quality " .. tostring(st.script_q)
				.. ", maintainer " .. line(st.maint) .. ": " .. count(STICK, Q))
			return finish()
		end
		for _, name in ipairs({ "stick", "stick_q", "brick", "brick_q", "gear" }) do if not st.ended[name] then return end end

		if not st.maint then
			st.maint = true
			local got = { count(STICK), count(STICK, Q), count(BRICK), count(BRICK, Q), count("iron-plate"), count("iron-plate", Q),
				count("stone"), count("stone", Q), count("coal"), count("coal", Q) }
			local want = { STICKS, STICKS, BRICKS, BRICKS, STOCK - STICKS - 2 * GEARS, STOCK - STICKS, STOCK - BRICKS, STOCK - BRICKS, STOCK,
				STOCK - 2 * BRICKS }
			expect(line(got) == line(want), "the network after the jobs (sticks, bricks, plates, stone, coal; normal, uncommon): "
				.. line(got) .. ", expected " .. line(want))
			local set = sc.E_machine.get_recipe()
			expect(count(GEAR) == GEARS and set and set.name == R_GEAR, "gears " .. count(GEAR) .. ", their machine's recipe " .. tostring(set and set.name))
			tab_checks(sc, expect)
			--- settings paste: a blank of the network becomes the same pattern
			local blanks = count("me-blank-pattern")
			remote.call(AC, "paste", sc.P, sc.D)
			local slot = remote.call(AC, "provider_info", sc.D).slots[1]
			expect(slot and slot.all_qualities and not slot.pending and slot.id == remote.call(AC, "provider_info", sc.P).slots[1].id
				and count("me-blank-pattern") == blanks - 1, "the pasted pattern: " .. line(slot))
			--- a blueprint: the pattern waits for a blank with the option (built on a free tile near the map's start: the chunks of
			--- this scene are not generated, a blueprint makes no ghosts there)
			local surface = sc.ctrl.surface
			local free = surface.find_non_colliding_position("me-pattern-provider", { 60.5, -200.5 }, 100, 1, true)
			local area = { { BX + 14.1, BY + 10.1 }, { BX + 14.9, BY + 10.9 } }
			local tags
			local built, ghosts = H.blueprint_round_trip(surface, area, free, function(bp, mapping)
				for i in pairs(mapping) do tags = bp.get_blueprint_entity_tags(i) end
			end)
			local copy = built["me-pattern-provider"]
			slot = copy and remote.call(AC, "provider_info", copy).slots[1]
			expect(slot and slot.pending and slot.all_qualities and slot.recipe == R_STICK, "the blueprint's pattern: " .. line({ slot, ghosts, tags }))
			if copy then copy.destroy{ raise_destroy = true } end
			remote.call(C, "set_maintainer", sc.maint, STICK .. "@" .. Q, STICKS + 4, false)
			return
		end
		if count(STICK, Q) < STICKS + 4 or st.script_q then return end
		expect(count(STICK, Q) == STICKS + 4 and count(STICK) == STICKS, "the maintainer's sticks: " .. count(STICK, Q) .. ", normal " .. count(STICK))
		return finish()
	end

	function T.running(check) check(storage.allquality896 and storage.allquality896.done, "Encoded patterns for all qualities") end
	return T
end
