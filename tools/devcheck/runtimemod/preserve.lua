--- Runtime test of me-network issue #854: the ME Preservation Storage Cell (Space Age) and the items that spoil. Two networks:
--- A with a drive of a preservation cell (slot 1) and a 16k cell (slot 2), a Crafting CPU and a pattern provider with an
--- assembling machine 3 (a crafting pattern of 1 nutrients -> 1 gear, runtimemod's data-final-fixes); B with a drive of a
--- 16k cell only. Every number is worked out here from the stacks' spoil ticks (LuaItemStack.spoil_tick, the prototype's
--- get_spoil_ticks in the stack's quality), never with the mod's functions:
---   * freshness: 5 biter eggs at 50 % give the whole eggs they are worth (2) and the rest in ticks in the cell;
---   * the rest stays with the cell: taken out of its drive the cell's tags hold it and its eggs (and none of the iron plates
---     that went into the network meanwhile: a preservation cell takes only what spoils), put back the network has both again;
---   * no duplication: 200 inserts of one nutrient at 10 % give exactly what their ticks add up to, never more; what comes out
---     is fresh;
---   * quality: an uncommon pentapod egg counts with the spoil ticks of its quality;
---   * refusals: network B (no preservation cell) refuses the eggs as "cannot-store-spoil"; an insert by count (N.insert,
---     N.can_insert) refuses an item that spoils in both networks;
---   * the gap of the comment on issue #854: autocrafting's switch of a machine's recipe (switch_recipe) stored the machine's
---     leftovers by count, so spoiled nutrients came back fresh. In B the machine keeps them and its recipe; in A they go
---     into the preservation cell with their freshness;
---   * autocrafting with an ingredient that spoils: a job of gears from stored nutrients ends done, the stock to the item;
---   * and with an output that spoils: a processing pattern into a chest (1 iron plate -> 1 bioflux), the test plays the
---     machine and puts the bioflux back at 98 %; the job takes what it awaits by count and ends done with its 4.
--- Without Space Age (no preservation cell, no biter eggs): nothing to check.
--- Loaded by control.lua: require("preserve")(H) returns { setup, tick, running }.

local NET, AC = "gregtorio-me-network", "gregtorio-me-autocraft"
local BX, BY = 1060, -100
local START, TIMEOUT = 160, 1400
local CELL = "me-preservation-storage-cell"
local RECIPE = "zz-devcheck-spoil-gear"
local SWITCH = "zz-devcheck-spoil-switch"    -- (issue #866: the recipe of the switch; Gregtorio removes the vanilla gear recipe)
local EGG, PEGG, NUTRIENTS = "biter-egg", "pentapod-egg", "nutrients"
local SMALL = 200                       -- the inserts of one nutrient each
local JOB = 5                           -- gears of the autocrafting job
local OUT, OUTS = "bioflux", 4          -- the output that spoils of a processing pattern into a chest, and the job's amount

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	local function usable()
		return prototypes.item[CELL] and prototypes.item[EGG] and prototypes.item[PEGG] and prototypes.item[NUTRIENTS]
			and prototypes.item[OUT] and prototypes.recipe[RECIPE] and prototypes.recipe[SWITCH] and prototypes.quality["uncommon"] and prototypes.entity["assembling-machine-3"] and true
	end

	--- a drive with the cells `names` in its slots
	local function drive(s, fails, what, x, y, names)
		local d = me_place(s, fails, what, "me-drive", x, y)
		if not d then return nil end
		local inv = game.create_inventory(1)
		for slot, name in ipairs(names) do
			inv[1].set_stack{ name = name, count = 1 }
			if not remote.call(NET, "insert_cell", d, inv[1], slot) then fails[#fails + 1] = what .. ": no " .. name .. " in the drive" end
		end
		inv.destroy()
		return d
	end

	function T.setup(s)
		local fails = {}
		local what = "preservation cells"
		if not usable() then return fails end
		local tiles = {}
		for x = BX - 4, BX + 30 do
			for y = BY - 4, BY + 14 do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		power(s, fails, what, BX, BY)
		me_place(s, fails, what, "substation", BX + 18, BY + 8)
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local da = drive(s, fails, what, BX + 8.5, BY - 0.5, { CELL, "me-16k-storage-cell" })
		local cpu = place_cpu(s, fails, what, BX + 11, BY)
		local pa = me_place(s, fails, what, "me-pattern-provider", BX + 14.5, BY + 5.5)
		local ma = me_place(s, fails, what, "assembling-machine-3", BX + 14.5, BY + 7.5)
		if ma then
			ma.force.recipes[RECIPE].enabled = true
			ma.force.recipes[SWITCH].enabled = true
		end
		if pa then give_patterns(pa, { { kind = "crafting", recipe = RECIPE } }, fails) end
		local pc = me_place(s, fails, what, "me-pattern-provider", BX + 18.5, BY + 5.5)
		local chest = me_place(s, fails, what, "iron-chest", BX + 18.5, BY + 6.5)
		if pc then
			give_patterns(pc, { { kind = "processing", inputs = { { key = "iron-plate", amount = 1 } },
				outputs = { { key = OUT, amount = 1 } } } }, fails)
		end
		me_connect(fails, what, { ctrl, da, cpu, pa, pc })
		--- network B, and two machines of their own (not part of a network) for the recipe switch
		local ctrlb = me_place(s, fails, what, "me-network-controller", BX + 24, BY)
		local db = drive(s, fails, what, BX + 25.5, BY - 0.5, { "me-16k-storage-cell" })
		me_connect(fails, what, { ctrlb, db })
		local sa = me_place(s, fails, what, "assembling-machine-3", BX + 20.5, BY + 11.5)
		local sb = me_place(s, fails, what, "assembling-machine-3", BX + 24.5, BY + 11.5)
		storage.preserve854_scene = { ctrl = ctrl, da = da, ma = ma, ctrlb = ctrlb, sa = sa, sb = sb, chest = chest }
		return fails
	end

	function T.tick()
		local tick = game.tick
		local st = storage.preserve854
		if tick < START or (st and st.done) then return end
		local scene = storage.preserve854_scene
		if not st then
			st = { problems = {} }
			storage.preserve854 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local function line(t) return serpent.line(t) end
		local function finish(note)
			st.done = true
			if st.job then pcall(remote.call, AC, "cancel", st.job) end
			me_report("PRESERVE", "ME Preservation Storage Cells (items that spoil)", problems, note or ("freshness in whole items and a "
				.. "rest in ticks, the rest in the cell's tags, no duplication by small inserts, quality, refusals, the recipe switch "
				.. "of autocrafting, a job with an ingredient that spoils and one with an output that spoils"))
		end
		if not usable() then return finish("no Space Age: nothing to check") end
		for _, e in pairs(scene or {}) do
			if not e.valid then expect(false, "the scene is missing") return finish() end
		end
		local a, b = scene.ctrl, scene.ctrlb
		local function count(e, name, q) return remote.call(NET, "count", e, name, q or "normal") end
		local function fresh(key) return remote.call(NET, "cell_fresh", scene.da, 1)[key] or 0 end
		local function S(name, q) return prototypes.item[name].get_spoil_ticks(q or "normal") end
		--- the freshness left of a stack, in ticks per item
		local function left(stack) return stack.spoil_tick - game.tick end

		if not st.started then
			st.started = tick
			local inv = game.create_inventory(4)

			--- 1. 5 biter eggs at 50 %: 2 whole eggs and the rest
			local se = S(EGG)
			inv[1].set_stack{ name = EGG, count = 5, spoil_percent = 0.5 }
			local l = left(inv[1])
			expect(l > 0 and l <= se and math.abs(l - se / 2) <= 1, "eggs at 50 %: " .. l .. " ticks left of " .. se)
			local want, rest = math.floor(5 * l / se), 5 * l - math.floor(5 * l / se) * se
			local n, why = remote.call(NET, "insert_stack", a, inv[1])
			expect(n == 5 and not inv[1].valid_for_read, "5 eggs at 50 %: took " .. tostring(n) .. " (" .. tostring(why) .. ")")
			expect(want == 2 and count(a, EGG) == 2, "5 eggs at 50 % count " .. count(a, EGG) .. " whole eggs, not 2 (" .. want .. ")")
			expect(fresh(EGG) == rest and rest > 0 and rest < se, "the rest of the eggs: " .. fresh(EGG) .. " ticks, not " .. rest)

			--- 2. the preservation cell takes no iron; taken out it carries its eggs and the rest, put back the network has them again
			local iron = remote.call(NET, "insert", a, "iron-plate", 100)
			expect(iron == 100, "iron plates into network A: " .. tostring(iron))
			inv.clear()
			local taken = remote.call(NET, "take_cell", scene.da, 1, inv[1])
			local tags = taken and inv[1].valid_for_read and inv[1].tags or {}
			local stored = tags.fork_me_cell or {}
			expect(taken and inv[1].name == CELL, "the preservation cell did not come out of its drive")
			expect((stored.items or {})[EGG] == 2 and (stored.fresh or {})[EGG] == rest,
				"the cell's tags: " .. line({ items = stored.items, fresh = stored.fresh }) .. ", not 2 eggs and " .. rest .. " ticks")
			expect((stored.items or {})["iron-plate"] == nil and count(a, "iron-plate") == 100,
				"iron plates in the preservation cell: " .. line(stored.items))
			expect(count(a, EGG) == 0, "eggs in network A without the cell: " .. count(a, EGG))
			expect(remote.call(NET, "insert_cell", scene.da, inv[1], 1), "the preservation cell did not go back into its drive")
			expect(count(a, EGG) == 2 and fresh(EGG) == rest, "back in its drive: " .. count(a, EGG) .. " eggs, rest " .. fresh(EGG))

			--- 3. 200 nutrients one by one at 10 %: exactly their ticks, never more; what comes out is fresh
			local sn = S(NUTRIENTS)
			local sum, took = 0, 0
			for _ = 1, SMALL do
				inv[1].set_stack{ name = NUTRIENTS, count = 1, spoil_percent = 0.9 }
				sum = sum + left(inv[1])
				if remote.call(NET, "insert_stack", a, inv[1]) == 1 then took = took + 1 end
			end
			local whole = math.floor(sum / sn)
			expect(took == SMALL, "small inserts: " .. took .. " of " .. SMALL .. " taken")
			expect(count(a, NUTRIENTS) == whole and fresh(NUTRIENTS) == sum - whole * sn,
				"small inserts: " .. count(a, NUTRIENTS) .. " nutrients, rest " .. fresh(NUTRIENTS) .. "; their ticks make " .. whole
				.. " and " .. (sum - whole * sn))
			expect(whole <= math.ceil(SMALL * 0.1), "small inserts: " .. whole .. " whole nutrients of " .. SMALL .. " at 10 %")
			inv.clear()
			local out = remote.call(NET, "extract_to", a, inv, NUTRIENTS, whole)
			local stale = 0
			for i = 1, #inv do
				if inv[i].valid_for_read and inv[i].spoil_percent > 1e-6 then stale = stale + 1 end
			end
			expect(out == whole and inv.get_item_count(NUTRIENTS) == whole and stale == 0,
				"out of the network: " .. tostring(out) .. " nutrients, " .. stale .. " stacks not fresh")
			expect(fresh(NUTRIENTS) == sum - whole * sn, "the rest after the extraction: " .. fresh(NUTRIENTS))
			inv.clear()

			--- 4. quality: 3 uncommon pentapod eggs at 75 %, by the spoil ticks of their quality
			local sq = S(PEGG, "uncommon")
			inv[1].set_stack{ name = PEGG, count = 3, quality = "uncommon", spoil_percent = 0.25 }
			local lq = left(inv[1])
			local wq = math.floor(3 * lq / sq)
			log("DEVCHECK-RUNTIME-PRESERVE-CENSUS pentapod egg spoil ticks: normal " .. S(PEGG) .. ", uncommon " .. sq .. "; left " .. lq)
			expect(lq <= sq and math.abs(lq - 0.75 * sq) <= 1, "uncommon eggs at 75 %: " .. lq .. " ticks of " .. sq)
			expect(remote.call(NET, "insert_stack", a, inv[1]) == 3, "the uncommon pentapod eggs were not taken")
			expect(count(a, PEGG, "uncommon") == wq and count(a, PEGG) == 0 and fresh(PEGG .. "@uncommon") == 3 * lq - wq * sq,
				"uncommon pentapod eggs: " .. count(a, PEGG, "uncommon") .. " (not " .. wq .. "), rest " .. fresh(PEGG .. "@uncommon")
				.. " (not " .. (3 * lq - wq * sq) .. ")")

			--- 5. refusals: B has no preservation cell; nothing that spoils goes in by count
			inv[1].set_stack{ name = EGG, count = 5, spoil_percent = 0.5 }
			local nb, whyb = remote.call(NET, "insert_stack", b, inv[1])
			expect(nb == nil and whyb == "cannot-store-spoil" and inv[1].count == 5 and count(b, EGG) == 0,
				"network B took eggs: " .. line({ nb, whyb, inv[1].count }))
			inv.clear()
			for _, e in ipairs({ a, b }) do
				local by = remote.call(NET, "insert", e, NUTRIENTS, 10)
				local can = remote.call(NET, "can_insert", e, NUTRIENTS, 10)
				expect(by == 0 and can == 0, "nutrients by count: insert " .. tostring(by) .. ", can_insert " .. tostring(can))
			end

			--- 6. the recipe switch of autocrafting with 10 nutrients at 50 % in the machine
			local function machine(m)
				m.set_recipe(RECIPE)
				local mi = m.get_inventory(defines.inventory.crafter_input)
				mi[1].set_stack{ name = NUTRIENTS, count = 10, spoil_percent = 0.5 }
				return mi, left(mi[1])
			end
			local mib = machine(scene.sb)
			local okb = remote.call(AC, "switch_recipe", b, scene.sb, SWITCH)
			expect(not okb and count(b, NUTRIENTS) == 0 and mib.get_item_count(NUTRIENTS) == 10 and scene.sb.get_recipe().name == RECIPE,
				"the switch in network B stored the machine's nutrients by count: " .. line({ okb, count(b, NUTRIENTS),
				mib.get_item_count(NUTRIENTS) }))
			local before, r0 = count(a, NUTRIENTS), fresh(NUTRIENTS)
			local mia, la = machine(scene.sa)
			local oka = remote.call(AC, "switch_recipe", a, scene.sa, SWITCH)
			local wa = math.floor((10 * la + r0) / sn)
			expect(oka and mia.get_item_count(NUTRIENTS) == 0 and count(a, NUTRIENTS) - before == wa
				and fresh(NUTRIENTS) == 10 * la + r0 - wa * sn,
				"the switch in network A: " .. line({ oka, mia.get_item_count(NUTRIENTS), count(a, NUTRIENTS) - before, wa, fresh(NUTRIENTS) }))

			--- 7. a job with nutrients: 20 fresh ones in stock
			inv[1].set_stack{ name = NUTRIENTS, count = 20 }
			expect(remote.call(NET, "insert_stack", a, inv[1]) == 20, "20 fresh nutrients were not taken")
			inv.destroy()
			st.stock, st.gears = count(a, NUTRIENTS), count(a, "iron-gear-wheel")
			local id, why = remote.call(AC, "start", a, "iron-gear-wheel", JOB)
			expect(id ~= nil, "the job of gears did not start: " .. tostring(why))
			st.job = id
			if not id then return finish() end
			return
		end

		--- 8. (after the gears) the test plays the machine behind the chest: each iron plate comes back as a bioflux at 98 %
		if st.phase == "bioflux" then
			local inv = scene.chest.get_inventory(defines.inventory.chest)
			local plates = inv.get_item_count("iron-plate")
			if plates > 0 then
				inv.remove{ name = "iron-plate", count = plates }
				local tmp = game.create_inventory(1)
				tmp[1].set_stack{ name = OUT, count = plates, spoil_percent = 0.02 }
				local n = remote.call(NET, "insert_stack", a, tmp[1])
				expect(n == plates, "the bioflux of the pattern was not taken: " .. tostring(n) .. " of " .. plates)
				tmp.destroy()
			end
		end
		local j = remote.call(AC, "job", st.job) or {}
		local what = st.phase == "bioflux" and "bioflux" or "gears"
		if j.status == "done" or j.status == "failed" or j.status == "cancelled" or not j.status then
			expect(j.status == "done", "the job of " .. what .. " ended " .. line({ j.status, j.reason }))
			st.job = nil
			if st.phase ~= "bioflux" then
				expect(count(a, "iron-gear-wheel") == st.gears + JOB and count(a, NUTRIENTS) == st.stock - JOB,
					"after the job: " .. count(a, "iron-gear-wheel") .. " gears (" .. st.gears .. " + " .. JOB .. "), "
					.. count(a, NUTRIENTS) .. " nutrients (" .. st.stock .. " - " .. JOB .. ")")
				st.phase, st.plates = "bioflux", count(a, "iron-plate")
				local id, why = remote.call(AC, "start", a, OUT, OUTS)
				expect(id ~= nil, "the job of bioflux did not start: " .. tostring(why))
				st.job = id
				if not id then return finish() end
				return
			end
			expect(count(a, OUT) == OUTS and count(a, "iron-plate") == st.plates - OUTS,
				"after the job of bioflux: " .. count(a, OUT) .. " bioflux (not " .. OUTS .. "), " .. count(a, "iron-plate")
				.. " iron plates (" .. st.plates .. " - " .. OUTS .. ")")
			return finish()
		elseif tick > st.started + TIMEOUT then
			expect(false, "the job of " .. what .. " did not end: " .. line({ j.status, j.wait, j.done, j.total, j.pool }))
			return finish()
		end
	end

	function T.running(check) check(storage.preserve854 and storage.preserve854.done, "ME Preservation Storage Cells") end

	return T
end
