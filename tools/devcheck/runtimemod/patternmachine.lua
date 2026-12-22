--- Runtime test of me-network issue #850: the machine (family) in the tooltip of an encoded pattern.
--- * The machine groups of a recipe (remote pattern_machines): without Gregtorio the iron gear wheel names the assembling
---   machine 1 for the assembling machines (one group, the slowest; with AAI Industry, which Space Exploration needs, its burner
---   assembling machine, slower and of the same group) and no assembling machine 2 or 3; the recipe of the test
---   family (data.lua) has two groups: "Devcheck family" (two machines, registered with ME_NETWORK.set_machine_family; its icon
---   the slower one, the "steam" variant) and the third machine, which stays apart. The name that is no machine was dropped
---   from the mod-data by data-final-fixes.lua. A family registered by recipe categories (Gregtorio's form) is one group with
---   its given icon for a recipe of two of its categories; its unknown category was dropped.
--- * The description of a crafting pattern and of a processing pattern filled from a recipe has the machine line
---   (fork-me-pattern.tip-machine or tip-machines), a hand-written processing pattern has none.
--- * The network keys an encoded pattern by its tags alone (no description in the key's data), and a pattern taken out gets its
---   description made anew, with the machine line.
--- * A pattern stored as before 0.7.9 (its key with the description) in a drive next to the same pattern stored now is one key
---   after the cleaning of on_configuration_changed and the graph rebuild, the counts added; live_key maps the old key onto it.
--- Loaded by control.lua: require("patternmachine")(H) returns { setup, tick, running }.

local NET, AC = "gregtorio-me-network", "gregtorio-me-autocraft"
local BX, BY = 700, 200                 -- (inside the cleared test area, TEST_RADIUS of control.lua; clear of the other tests)
local START = 150

return function(H)
	local me_place, me_report, power, me_drive = H.me_place, H.me_report, H.power, H.me_drive
	local T = {}

	function T.setup(s)
		local fails = {}
		local what = "patternmachine"
		power(s, fails, what, BX, BY)
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local drive = me_drive(s, fails, what, BX + 8.5, BY - 0.5, {}, "1k")
		H.me_connect(fails, what, { ctrl, drive })
		return fails
	end

	--- does the LocalisedString `ls` hold the key `key` anywhere?
	local function has_key(ls, key)
		if type(ls) ~= "table" then return false end
		if ls[1] == key then return true end
		for i = 2, #ls do if has_key(ls[i], key) then return true end end
		return false
	end
	local function has_machine_line(ls) return has_key(ls, "fork-me-pattern.tip-machine") or has_key(ls, "fork-me-pattern.tip-machines") end

	function T.tick()
		if storage.patternmachine850 or game.tick < START then return end
		local st = { problems = {}, done = true }
		storage.patternmachine850 = st
		local problems = st.problems
		local function expect(ok, text) if not ok then problems[#problems + 1] = text end end
		local function finish(note) me_report("PATTERNMACHINE", "the machine of an encoded pattern (issue #850)", problems, note) end
		if not remote.interfaces[AC].pattern_machines then return finish("nothing to check: a version before #850") end
		local gregtorio = script.active_mods["gregtorio-continued"] ~= nil

		--- the machine groups
		if not gregtorio then
			local gear = remote.call(AC, "pattern_machines", "iron-gear-wheel")
			--- one machine stands for the group of the assembling machines: its slowest, whatever a mod adds to the group
			local first = prototypes.entity["assembling-machine-1"]
			local slowest = first.get_crafting_speed()
			for _, proto in pairs(prototypes.get_entity_filtered{ { filter = "type", type = "assembling-machine" } }) do
				if not proto.hidden and proto.fast_replaceable_group == first.fast_replaceable_group
					and proto.crafting_categories["crafting"] then
					slowest = math.min(slowest, proto.get_crafting_speed())
				end
			end
			local named = {}
			for _, m in ipairs(gear) do
				local proto = prototypes.entity[m.entity]
				if proto.fast_replaceable_group == first.fast_replaceable_group then named[#named + 1] = proto end
			end
			expect(#named == 1 and named[1].get_crafting_speed() == slowest,
				"iron gear wheel: not one assembling machine, the slowest (speed " .. slowest .. "): machines " .. serpent.line(gear))
		end
		local fam = remote.call(AC, "pattern_machines", "zz-devcheck-family-recipe")
		expect(#fam == 2, "family recipe: " .. #fam .. " groups, not 2: " .. serpent.line(fam))
		local by = {}
		for _, m in ipairs(fam) do by[m.entity] = m end
		local f = by["zz-devcheck-family-steam"]
		expect(f ~= nil and type(f.name) == "table" and f.name[2] == "Devcheck family",
			"family recipe: the family is not one group named Devcheck family with the steam variant's icon: " .. serpent.line(fam))
		expect(by["zz-devcheck-family-other"] ~= nil, "family recipe: the third machine is not a group of its own: " .. serpent.line(fam))
		expect(by["zz-devcheck-family-tier"] == nil, "family recipe: the tier variant is a group of its own: " .. serpent.line(fam))
		local md = prototypes.mod_data["fork-me-network"].data.machine_families
		local entities = md and md["zz-devcheck-family"] and md["zz-devcheck-family"].entities or {}
		expect(#entities == 2, "the family's machines in the mod-data: " .. serpent.line(entities) .. ", the unknown name not dropped")
		--- with Gregtorio: its families by recipe categories (Rykon00/Gregtorio#853), a lathe recipe reads "Lathe" without a tier
		if gregtorio then
			local lathe
			for name in pairs(prototypes.get_recipe_filtered{ { filter = "category", category = "lv-lathe-recipes" } }) do
				lathe = name
				break
			end
			if lathe then
				local ms = remote.call(AC, "pattern_machines", lathe)
				expect(#ms == 1 and type(ms[1].name) == "table" and ms[1].name[1] == "gregtorio-machine-family.lathe",
					"Gregtorio lathe recipe " .. lathe .. ": not one group named by gregtorio-machine-family.lathe: " .. serpent.line(ms))
			end
		end
		--- a family by recipe categories (Gregtorio's form): one group, its icon the given one, the unknown category dropped
		local cat = remote.call(AC, "pattern_machines", "zz-devcheck-catfam-recipe")
		expect(#cat == 1 and cat[1].entity == "zz-devcheck-catfam-lv-machine" and type(cat[1].name) == "table"
			and cat[1].name[2] == "Devcheck category family",
			"category family recipe: not one group named Devcheck category family with the lv machine's icon: " .. serpent.line(cat))
		local cf = md and md["zz-devcheck-catfam"]
		expect(cf and #cf.categories == 2 and #cf.entities == 0,
			"the category family in the mod-data: " .. serpent.line(cf) .. ", the unknown category not dropped")

		--- the descriptions
		local crafting = remote.call(AC, "pattern_stack_def", { kind = "crafting", recipe = "zz-devcheck-family-recipe" })
		local from_recipe = remote.call(AC, "pattern_stack_def", { kind = "processing", recipe = "zz-devcheck-family-recipe",
			inputs = { { key = "iron-plate", amount = 1 } }, outputs = { { key = "iron-gear-wheel", amount = 1 } } })
		local by_hand = remote.call(AC, "pattern_stack_def", { kind = "processing",
			inputs = { { key = "iron-plate", amount = 2 } }, outputs = { { key = "iron-gear-wheel", amount = 1 } } })
		expect(crafting and has_key(crafting.custom_description, "fork-me-pattern.tip-machines"),
			"a crafting pattern has no Machines line: " .. serpent.line(crafting and crafting.custom_description))
		expect(from_recipe and has_machine_line(from_recipe.custom_description), "a processing pattern from a recipe has no machine line")
		expect(by_hand and not has_machine_line(by_hand.custom_description), "a hand-written processing pattern has a machine line")

		--- the key and a pattern taken out
		local s = game.surfaces[1]
		local ctrl = s.find_entity("me-network-controller", { BX + 7, BY })
		local drive = s.find_entity("me-drive", { BX + 8.5, BY - 0.5 })
		if not (ctrl and drive and crafting) then
			problems[#problems + 1] = "the entities were not built"
			return finish()
		end
		local inv = game.create_inventory(2)
		inv[1].set_stack(crafting)
		expect(remote.call(NET, "insert_stack", ctrl, inv[1]) == 1, "the encoded pattern did not go into the network")
		local key
		for k, n in pairs(remote.call(NET, "contents", ctrl)) do
			if k:find("me-encoded-pattern", 1, true) == 1 then key = k expect(n == 1, "the pattern's count is " .. n) end
		end
		expect(key ~= nil and not key:find('"description"', 1, true), "the pattern's key has its description: " .. tostring(key))
		if key then
			expect(remote.call(NET, "extract_to", ctrl, inv, key, 1) == 1, "the pattern did not come out")
			local back = inv.find_item_stack("me-encoded-pattern")
			expect(back and has_key(back.custom_description, "fork-me-pattern.tip-machines"), "the pattern taken out has no machine line")
			if back then remote.call(NET, "insert_stack", ctrl, back) end

			--- a key as an older version stored it: the description in its data
			local data = helpers.json_to_table(key:match("#(.*)$"))
			local old_data = { tags = data.tags, description = { "", "an old description" } }
			local old_key = key:match("^([^#]*)#") .. "#" .. helpers.table_to_json(old_data)
			expect(remote.call(NET, "store_key_in_drive", drive, old_key, 2, old_data) == 2, "the old key did not go into the drive")
			expect(remote.call(NET, "live_key", old_key) == key, "live_key of the old key: " .. tostring(remote.call(NET, "live_key", old_key)))
			remote.call(NET, "clean_removed_items")
			remote.call(NET, "rebuild", true)
			local keys, count = 0, 0
			for k, n in pairs(remote.call(NET, "contents", ctrl)) do
				if k:find("me-encoded-pattern", 1, true) == 1 then keys, count = keys + 1, count + n expect(k == key, "a pattern key " .. k) end
			end
			expect(keys == 1 and count == 3, "after the cleaning: " .. keys .. " pattern keys holding " .. count .. ", not one holding 3")
			remote.call(NET, "extract_to", ctrl, inv, key, 3)
		end
		inv.destroy()
		finish("crafting and recipe patterns name their machines, a family is one line, old keys merge")
	end

	function T.running(check) check(storage.patternmachine850 and storage.patternmachine850.done, "machine of an encoded pattern") end
	return T
end
