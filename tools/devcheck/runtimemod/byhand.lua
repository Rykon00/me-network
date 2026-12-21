--- Runtime test of me-network issue #879: what a player stores by hand is never the output of a processing pattern. One network
--- with iron plates, a Crafting CPU, a terminal, an ME Interface and a pattern provider with a chest below it (processing
--- pattern 1 iron plate -> 1 iron gear wheel); a job for 10 gears hands its plates into the chest and waits for the gears
--- (the test takes the plates out, the machine of the line). Checked:
---   * by hand, normal quality: 10 gears through the terminal (store_stack, the "Store item in hand" button and a click with
---     a stack on the grid), 5 through the inventory pane of the terminal's window (shift + click, on_gui_inventory_action):
---     the job's step receives nothing (progress 0/10), the job still waits for 10, the network holds the 15 gears;
---   * by hand, uncommon: 10 uncommon gears through the terminal's inventory row (store_inventory_item): not counted for the
---     row either (issue #842 counts a higher quality only from machines), they lie in the network;
---   * the cross-check, a machine side: 9 normal and 1 uncommon gear put into the ME Interface's chest come into the network on
---     its visit and are taken by the job (received 9 normal, 1 upgraded), as before.
--- Loaded by control.lua: require("byhand")(H) returns { setup, tick, running }.

local NET, AC, TERM, GUI = "gregtorio-me-network", "gregtorio-me-autocraft", "gregtorio-me-terminal", "gregtorio-me-gui"
local BX, BY = 440, -160                 -- (inside the cleared test area, TEST_RADIUS of control.lua; clear of the other tests)
local START, TIMEOUT = 150, 1500
local GEAR, PLATE, AMOUNT = "iron-gear-wheel", "iron-plate", 10
local PATTERN = { kind = "processing", inputs = { { key = PLATE, amount = 1 } }, outputs = { { key = GEAR, amount = 1 } } }

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	function T.setup(s)
		local fails = {}
		local what = "stored by hand"
		power(s, fails, what, BX, BY)
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, { [PLATE] = 40 }, "16k")
		local cpu = H.place_cpu(s, fails, what, BX + 11, BY + 4)
		local term = me_place(s, fails, what, "me-terminal", BX + 12.5, BY - 2.5)
		local iface = me_place(s, fails, what, "me-network-interface", BX + 16.5, BY - 2.5)
		local p = me_place(s, fails, what, "me-pattern-provider", BX + 14.5, BY + 10.5)
		local chest = me_place(s, fails, what, "iron-chest", BX + 14.5, BY + 11.5)
		if p then H.give_patterns(p, { PATTERN }, fails) end
		if ctrl and prototypes.quality["uncommon"] then ctrl.force.unlock_quality("uncommon") end
		H.me_connect(fails, what, { ctrl, drive, cpu, term, iface, p })
		storage.byhand879_scene = { ctrl = ctrl, term = term, iface = iface, chest = chest }
		return fails
	end

	function T.tick()
		local tick = game.tick
		local st = storage.byhand879
		if tick < START or (st and st.done) then return end
		local scene = storage.byhand879_scene
		if not st then
			st = { problems = {} }
			storage.byhand879 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local function line(t) return serpent.line(t) end
		local function finish(note)
			st.done = true
			if st.job then pcall(remote.call, AC, "cancel", st.job) end
			me_report("BYHAND", "Items stored by hand are no pattern outputs", problems, note or ("a processing job waiting for "
				.. "10 gears: 10 by the terminal, 5 by the window's inventory pane and 10 uncommon by the inventory row are stored and "
				.. "not counted (0/10); 9 normal and 1 uncommon through an ME Interface are taken by the job"))
		end
		local ctrl, term, iface, chest = scene and scene.ctrl, scene and scene.term, scene and scene.iface, scene and scene.chest
		if not (ctrl and ctrl.valid and term and term.valid and iface and iface.valid and chest and chest.valid) then
			expect(false, "the scene is missing")
			return finish()
		end
		local uncommon = prototypes.quality["uncommon"] ~= nil
		local function count(name, q) return remote.call(NET, "count", ctrl, name, q or "normal") end
		--- what the job's processing step received of the gear row (normal) and of the uncommon key
		local function received(j)
			local r = j.steps and j.steps[1] and j.steps[1].received or {}
			return r[GEAR] or 0, r[GEAR .. "@uncommon"] or 0
		end
		--- the chest is the line's machine: the plates handed out are used
		local cinv = chest.get_inventory(defines.inventory.chest)
		local plates = cinv.get_item_count(PLATE)
		if plates > 0 then
			cinv.remove{ name = PLATE, count = plates }
			st.handed = (st.handed or 0) + plates
		end

		if not st.job then
			local id, why = remote.call(AC, "start", ctrl, GEAR, AMOUNT)
			expect(id ~= nil, "the job did not start: " .. tostring(why))
			if not id then return finish() end
			st.job, st.started = id, tick
			return
		end
		local j = remote.call(AC, "job", st.job) or {}

		if not st.by_hand then
			if (st.handed or 0) < AMOUNT then
				if tick > st.started + TIMEOUT then
					expect(false, "the job never handed out its plates: " .. line({ st.handed, j.status, j.wait }))
					return finish()
				end
				return
			end
			st.by_hand = tick
			local awaited = remote.call(AC, "awaiting", ctrl, GEAR)
			expect(awaited == AMOUNT, "before: the network awaits " .. tostring(awaited) .. " gears, not " .. AMOUNT)
			local inv = game.create_inventory(4)
			--- the terminal: a stack in the hand ("Store item in hand", a click on the grid)
			inv[1].set_stack{ name = GEAR, count = AMOUNT }
			local n, why = remote.call(TERM, "store_cursor", inv[1], term)
			expect(n == AMOUNT, "the terminal stored " .. tostring(n) .. " gears (" .. tostring(why) .. "), not " .. AMOUNT)
			--- the inventory pane of the terminal's window: shift + click
			inv[2].set_stack{ name = GEAR, count = 5 }
			local w = remote.call(GUI, "inventory_click", nil, inv, 2, "shift", term)
			expect(w == nil and not inv[2].valid_for_read, "shift + click in the window did not store the gears: " .. tostring(w))
			--- higher quality: a click on the terminal's inventory row
			if uncommon then
				inv[3].set_stack{ name = GEAR, quality = "uncommon", count = AMOUNT }
				local u, uwhy = remote.call(TERM, "store_inventory_item", inv, term, GEAR, "uncommon", true)
				expect(u == AMOUNT, "the inventory row stored " .. tostring(u) .. " uncommon gears (" .. tostring(uwhy) .. ")")
			end
			inv.destroy()
			j = remote.call(AC, "job", st.job) or {}
			local rn, ru = received(j)
			expect(rn == 0 and ru == 0 and (j.upgraded or 0) == 0,
				"by hand: the job counted gears stored by hand: " .. line({ rn, ru, j.upgraded, j.pool }))
			expect(not (j.pool and (j.pool[GEAR] or j.pool[GEAR .. "@uncommon"])), "by hand: gears in the job's pool: " .. line(j.pool))
			expect(j.status == "running", "by hand: the job is " .. tostring(j.status))
			expect(count(GEAR) == AMOUNT + 5, "by hand: " .. count(GEAR) .. " gears in the network, not " .. (AMOUNT + 5))
			if uncommon then
				expect(count(GEAR, "uncommon") == AMOUNT, "by hand: " .. count(GEAR, "uncommon") .. " uncommon gears in the network")
			end
			awaited = remote.call(AC, "awaiting", ctrl, GEAR)
			expect(awaited == AMOUNT, "by hand: the network still awaits " .. tostring(awaited) .. " gears, not " .. AMOUNT)
			--- the cross-check: a machine side (the interface imports what lies in its chest)
			local ichest = iface.get_inventory(defines.inventory.chest)
			ichest.insert{ name = GEAR, count = uncommon and AMOUNT - 1 or AMOUNT }
			if uncommon then ichest.insert{ name = GEAR, quality = "uncommon", count = 1 } end
			return
		end

		local rn, ru = received(j)
		local want = uncommon and AMOUNT - 1 or AMOUNT
		local whole = rn >= want and (not uncommon or (j.upgraded or 0) >= 1 or ru >= 1)
		if whole or j.status ~= "running" then
			expect(rn >= want, "interface: the job received " .. rn .. " normal gears, not " .. want .. ": " .. line({ j.status, j.wait, j.steps and j.steps[1] }))
			if uncommon then
				expect((j.upgraded or 0) >= 1, "interface: the uncommon gear was not counted for the row: " .. line({ ru, j.upgraded, j.pool }))
			end
			expect(count(GEAR) >= AMOUNT + 5, "interface: the gears stored by hand are gone: " .. count(GEAR))
			if uncommon then
				expect(count(GEAR, "uncommon") >= AMOUNT, "interface: the uncommon gears stored by hand are gone: " .. count(GEAR, "uncommon"))
			end
			return finish()
		end
		if tick > st.by_hand + TIMEOUT then
			expect(false, "interface: the job did not take the gears: " .. line({ rn, ru, j.upgraded, j.status, j.wait, j.pool }))
			return finish()
		end
	end

	function T.running(check) check(storage.byhand879 and storage.byhand879.done, "Items stored by hand are no pattern outputs") end

	return T
end
