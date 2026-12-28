--------------------------------------------------------------------------------
--- FORK AE2: ENCODED PATTERNS (issue #80; docs/AE2.md "Patterns", docs/ME-REWORK.md "Encoded patterns")
---   * A pattern is plain data: { kind = "crafting" | "processing", recipe (crafting), quality (crafting, issue #352: the
---     recipe's quality, nil for normal), inputs, outputs }, inputs and outputs are lists of { key, amount } (resource keys
---     of autocrafting: the item name, "name@quality" for another quality than normal (issue #352), "fluid/<name>").
---     Issue #896: with `all_qualities = true` (and no `quality`) a pattern is one for every quality the force has unlocked:
---     its rows are those of normal quality, and M.in_quality makes the plain pattern of one quality of it, which is all
---     the planner, the jobs and the machines ever see.
---     A crafting pattern names a recipe: its inputs and outputs are the recipe's (read again from the recipe when
---     it is used, so a changed recipe is followed). A processing pattern has free inputs and outputs.
---   * The blank pattern (me-blank-pattern) is a plain item. The encoded pattern (me-encoded-pattern) is an item
---     with tags, stack size 1: the pattern is its tag `fork_me_pattern`, the tooltip lists inputs and outputs
---     (custom description).
---   * Encoding (the ME Pattern Terminal, issue #130) takes a blank pattern from the block's blank slot, else from the ME
---     network, and puts the encoded pattern into its output slot (an encoded pattern lying there is encoded again, no
---     blank); clearing turns an encoded pattern back into a blank one. Nothing is created or lost on the way.
--- The pattern slots of the providers, the planner and the jobs are in scripts/fork-me-autocraft.lua; the ME Pattern
--- Terminal (the encoding window and its two slots) in scripts/fork-me-patternterm.lua.
--------------------------------------------------------------------------------

local N = require("scripts.fork-me-network")
local G = require("scripts.fork-me-gui")

local M = {}

M.BLANK = "me-blank-pattern"
M.ENCODED = "me-encoded-pattern"
M.TAG = "fork_me_pattern"
M.MAX_INPUTS = 9           -- processing pattern: input rows of the encoding window
M.MAX_OUTPUTS = 6          -- processing pattern: output rows
--- issue #416: the ME Pattern Terminal Ex (AE2-Unofficial's PartPatternTerminalEx) encodes processing patterns of 32 inputs and
--- 8 outputs or 8 inputs and 32 outputs: a pattern's rows are at most MAX_ROWS of each (the plain terminal's 9 and 6 are its
--- window's)
M.MAX_ROWS = 32
M.EX_MANY, M.EX_FEW = 32, 8
M.MAX_AMOUNT = 1000000     -- per row

local FLUID_PREFIX = "fluid/"

local function is_fluid(key) return key:sub(1, #FLUID_PREFIX) == FLUID_PREFIX end
local function fluid_name(key) return N.fluid_name(key) end
M.is_fluid = is_fluid

--- a quality name a pattern may use (issue #352): a known quality, other than normal only with the quality feature
local function valid_quality(q)
	return type(q) == "string" and prototypes.quality[q] ~= nil and (q == "normal" or script.feature_flags.quality)
end
M.valid_quality = valid_quality

--- item keys of a pattern are plain keys, in a quality the game has (issue #352: "name@quality"). Issue #480: an item with
--- tags too (Quality Turrets Reworked makes every turret one): its plain key stands for the stacks without tags, a label or a
--- description only (N.storable, issue #479), which move by name and count without losing anything. A key with data ("#":
--- a stack with tags, a damaged item) never names a row, nor does the encoded pattern, which always carries its tags (its
--- plain key never holds one).
local function valid_key(key)
	if type(key) ~= "string" or key == "" then return false end
	if is_fluid(key) then return prototypes.fluid[fluid_name(key)] ~= nil end
	if key:find("#", 1, true) then return false end
	local name, q = N.parse_key(key)
	name = N.alias(name) or name                      -- a replaced item (issue #3)
	return prototypes.item[name] ~= nil and name ~= M.ENCODED and valid_quality(q)
end
M.valid_key = valid_key

--- the key of an item key with a replaced item's name changed to its replacement (issue #3), its quality kept
local function aliased(key)
	local name, q = N.parse_key(key)
	local new = N.alias(name)
	return new and N.key_of(new, q) or key
end

--- issue #159: a fluid ingredient with a temperature is that temperature's filter key (else every temperature), a
--- fluid product the storage key of its temperature; issue #352: an item of a recipe in quality `q` is the key of that
--- quality (fluids have none)
local function key_of(entry, product, q)
	if entry.type == "fluid" then
		if product then return N.fluid_key(entry.name, entry.temperature) end
		return N.fluid_filter_key(entry.name, entry.temperature)
	end
	return N.key_of(entry.name, q or "normal")
end

--- expected amount per craft of a recipe product (probability and range)
local function expected(p)
	local amount = p.amount or ((p.amount_min + p.amount_max) / 2)
	return amount * N.chance(p)
end

--------------------------------------------------------------------------------
--- pattern data
--------------------------------------------------------------------------------

--- the inputs and outputs of a recipe in quality `q` (nil: normal) as { key, amount } lists (amounts summed per key)
local function recipe_lists(proto, q)
	local function list(entries, amount_of, product)
		local out, at = {}, {}
		for _, e in pairs(entries) do
			local key = key_of(e, product, q)
			local n = amount_of(e)
			if n > 0 then
				if at[key] then out[at[key]].amount = out[at[key]].amount + n
				else
					out[#out + 1] = { key = key, amount = n }
					at[key] = #out
				end
			end
		end
		return out
	end
	return list(proto.ingredients, function(e) return e.amount end), list(proto.products, expected, true)
end

--- Is the item or fluid of row `key` an ingredient (`which` "inputs") or a product ("outputs") of `recipe`? By name only: its
--- quality, a fluid's temperature and the amount do not matter. The names are kept per load.
local recipe_names = {}
function M.recipe_has(recipe, which, key)
	local names = recipe_names[recipe]
	if not names then
		local proto = prototypes.recipe[recipe]
		if not proto then return false end
		names = { inputs = {}, outputs = {} }
		for _, e in pairs(proto.ingredients) do names.inputs[e.type .. "/" .. e.name] = true end
		for _, e in pairs(proto.products) do names.outputs[e.type .. "/" .. e.name] = true end
		recipe_names[recipe] = names
	end
	if is_fluid(key) then return names[which]["fluid/" .. fluid_name(key)] == true end
	return names[which]["item/" .. N.parse_key(aliased(key))] == true
end

--- Can a processing pattern with these rows be made by its recipe? A machine is switched to the recipe a pattern names, so one
--- whose rows were changed by hand to something else must not name it any more: the machine would make the old recipe and
--- the job wait forever (found with issue #900). Other amounts and rows left out (a byproduct) still fit.
local function rows_fit(recipe, inputs, outputs)
	for _, r in ipairs(inputs) do if not M.recipe_has(recipe, "inputs", r.key) then return false end end
	for _, r in ipairs(outputs) do if not M.recipe_has(recipe, "outputs", r.key) then return false end end
	return true
end

--- A clean copy of a list of { key, amount }: valid keys, positive amounts (items whole), each key once, at most
--- `max` rows. Returns nil when the list is empty or a row is invalid. Issue #159: a fluid key is a filter key of the
--- inputs ("fluid/<name>": any temperature, "fluid/<name>@<degrees>": that one), and a storage key of the outputs
--- (`outputs`: what comes out has one temperature, the default one without a temperature).
local function clean_list(list, max, outputs)
	if type(list) ~= "table" then return nil end
	local out, at = {}, {}
	for _, row in ipairs(list) do
		if type(row) ~= "table" or not valid_key(row.key) then return nil end
		local key = is_fluid(row.key) and N.clean_fluid_filter(row.key) or aliased(row.key)   -- a replaced item (issue #3)
		if outputs and is_fluid(key) then key = N.fluid_storage_key(key) end
		local amount = tonumber(row.amount)
		if not amount or amount <= 0 or amount ~= amount then return nil end
		if not is_fluid(key) then amount = math.floor(amount + 1e-9) end
		amount = math.min(amount, M.MAX_AMOUNT)
		if amount <= 0 then return nil end
		if at[key] then out[at[key]].amount = math.min(M.MAX_AMOUNT, out[at[key]].amount + amount)
		else
			out[#out + 1] = { key = key, amount = amount }
			at[key] = #out
		end
	end
	if #out == 0 or #out > max then return nil end
	return out
end

--- Validate a pattern (from tags, the encoding window, a blueprint). Returns the clean pattern, or nil and the
--- reason: "invalid" (broken data), "no-recipe" (the recipe is gone), "hidden" (a hidden recipe).
function M.normalize(def)
	if type(def) ~= "table" then return nil, "invalid" end
	if def.kind == "crafting" then
		local recipe = def.recipe
		--- issue #3: the recipe of a replaced item (the old fluid blocks) is the recipe of its replacement
		if type(recipe) == "string" and N.alias(recipe) and not (prototypes.recipe[recipe] and not prototypes.recipe[recipe].hidden) then
			recipe = N.alias(recipe)
		end
		local proto = type(recipe) == "string" and prototypes.recipe[recipe]
		if not proto then return nil, "no-recipe" end
		if proto.hidden then return nil, "hidden" end
		--- issue #352: the recipe's quality (nil for normal; a quality the game does not have: invalid)
		local all = def.all_qualities == true or nil            -- (issue #896: every quality, so none of its own)
		local q = not all and def.quality or nil
		if q ~= nil and not valid_quality(q) then return nil, "invalid" end
		if q == "normal" then q = nil end
		local inputs, outputs = recipe_lists(proto, q)
		if #outputs == 0 then return nil, "invalid" end
		return { kind = "crafting", recipe = proto.name, quality = q, inputs = inputs, outputs = outputs, all_qualities = all }
	elseif def.kind == "processing" then
		local inputs = clean_list(def.inputs, M.MAX_ROWS)                  -- (issue #416: up to 32 of each)
		local outputs = clean_list(def.outputs, M.MAX_ROWS, true)
		if not (inputs and outputs) then return nil, "invalid" end
		local out = { kind = "processing", inputs = inputs, outputs = outputs }
		if type(def.recipe) == "string" and prototypes.recipe[def.recipe] and rows_fit(def.recipe, inputs, outputs) then
			out.recipe = def.recipe                                                                                    -- where it came from
		end
		if def.all_qualities == true then out.all_qualities = true                                                    -- (#896)
		elseif out.recipe and def.quality ~= "normal" and valid_quality(def.quality) then out.quality = def.quality end   -- (#352)
		return out
	end
	return nil, "invalid"
end

--- Issue #896: the qualities a pattern for all qualities is made in: normal first, then the others by level (then name),
--- without hidden ones (quality-unknown is one) and parameters. Whether a force has unlocked one is the caller's question.
--- Per load (prototypes do not change while the game runs); normal alone without the quality feature.
function M.qualities()
	local list = M.quality_list
	if not list then
		list = {}
		if script.feature_flags.quality then
			for name, q in pairs(prototypes.quality) do
				if name ~= "normal" and name ~= "quality-unknown" and not q.hidden and not q.parameter then
					list[#list + 1] = { name = name, level = q.level }
				end
			end
			table.sort(list, function(a, b)
				if a.level ~= b.level then return a.level < b.level end
				return a.name < b.name
			end)
			for i, q in ipairs(list) do list[i] = q.name end
		end
		table.insert(list, 1, "normal")
		M.quality_list = list
	end
	return list
end

--- Issue #896: the plain pattern of quality `q` that a pattern for all qualities (`def`, normalized) stands for: the recipe in
--- that quality, or the rows with every item of normal quality in it; a row that names another quality and a fluid stay as
--- they are. For normal it is the pattern a player encodes without the option, and the same goes for the ids (M.id_of), so
--- both share their machines. Returns nil when the pattern has nothing to make in `q`: another quality than normal needs
--- an item that follows on both sides. Without an item ingredient the engine makes normal products whatever the recipe's
--- quality (measured in 2.1.28: 15 crafts of casting-iron set to legendary gave 30 normal plates), and without an item
--- product a better ingredient would only be wasted on a fluid. Second return value (another quality than normal): the
--- set of the output keys that do not follow, fluids among them, which the pattern of `q` gives but is no source of.
function M.in_quality(def, q)
	local plain = { kind = def.kind, recipe = def.recipe, inputs = def.inputs, outputs = def.outputs }
	if q == "normal" then return (M.normalize(plain)) end
	local fixed, followed = {}, {}
	local function rows(list, outputs)
		local out, any = {}, false
		for i, r in ipairs(list) do
			local key = r.key
			if not is_fluid(key) then
				local name, own = N.parse_key(key)
				if own == "normal" then
					key, any = N.key_of(name, q), true
					if outputs then followed[key] = true end
				end
			end
			if outputs and key == r.key then fixed[key] = true end
			out[i] = { key = key, amount = r.amount }
		end
		return out, any
	end
	local inputs, fin = rows(def.inputs)
	local outputs, fout = rows(def.outputs, true)
	if not (fin and fout) then return nil end
	for key in pairs(followed) do fixed[key] = nil end          -- (a row of that quality next to one that follows: one row)
	plain.inputs, plain.outputs, plain.quality = inputs, outputs, q
	return (M.normalize(plain)), fixed
end

--- A crafting pattern of a recipe the force has unlocked, in quality `quality` (nil: normal; issue #352), or (`all`, issue
--- #896) in every quality. Returns the pattern, or nil and the reason ("no-recipe", "not-researched", "hidden", "invalid").
function M.crafting(force, recipe, quality, all)
	local proto = type(recipe) == "string" and prototypes.recipe[recipe]
	if not proto then return nil, "no-recipe" end
	local r = force and force.recipes[recipe]
	if not (r and r.enabled) then return nil, "not-researched" end
	return M.normalize{ kind = "crafting", recipe = recipe, quality = quality, all_qualities = all }
end

--- A processing pattern: `inputs` and `outputs` are lists of { key, amount }; empty rows (nil key) are skipped.
--- `recipe`: the recipe it was filled from (a machine is switched to it), `quality` its quality (issue #352, nil: normal);
--- `all` (issue #896): one pattern for every quality.
--- Returns the pattern, or nil and "invalid".
function M.processing(inputs, outputs, recipe, quality, all)
	local function packed(list)
		local out = {}
		for _, row in pairs(list or {}) do
			if row and row.key then out[#out + 1] = { key = row.key, amount = row.amount } end
		end
		return out
	end
	return M.normalize{ kind = "processing", inputs = packed(inputs), outputs = packed(outputs), recipe = recipe, quality = quality,
		all_qualities = all }
end

--- Issue #261: the engine keeps fluid amounts on a grid of 2^-24 (FIXED, fork-me-autocraft.lua fixed_up; Gregtorio rounds
--- every recipe's fluids up to it, its #117), so a recipe's 14.4 reads 14.400000035762787. A pattern made from a recipe
--- keeps the shortest decimal of at most 6 significant digits on the same grid step (fixed_up of it is the recipe's
--- amount): 14.4. An input is then delivered at exactly what the machine needs (a job hands out fixed_up of a pattern's
--- amount; even a tiny surplus per run, 0.123457 for 0.1234564, stalled a job in the test) and an output is never more
--- than the machine gives. An amount that needs more digits for that step stays as it is.
local FIXED = 16777216
local function fixed_up(amount) return math.ceil(amount * FIXED) / FIXED end

function M.clean_amount(n)
	if type(n) ~= "number" or n <= 0 or n == math.floor(n) then return n end
	local want = fixed_up(n)
	for digits = 1, 6 do
		local r = tonumber(string.format("%." .. digits .. "g", n))
		if r > 0 and fixed_up(r) == want then return r end
	end
	return n
end

--- the inputs and outputs of a recipe as processing pattern rows (the encoding window's "From recipe", a provider that
--- takes over an assembler's recipe). Issue #171: a processing pattern's row is an amount every run gives, so the
--- products with a chance (a byproduct at 5 %, a range) stay out of the rows, as a GT New Horizons player leaves the
--- chance outputs out of a processing pattern; they still go into the network when they come. A recipe whose every
--- product has a chance keeps them, at least 1 of an item (their expected amount would round down to nothing).
function M.recipe_rows(recipe, quality)
	local proto = prototypes.recipe[recipe]
	if not proto then return nil end
	local q = quality ~= "normal" and quality or nil                 -- (issue #352: the rows in the recipe's quality)
	local inputs, outputs = recipe_lists(proto, q)
	local certain = {}
	for _, p in pairs(proto.products) do
		if p.amount and N.chance(p) >= 1 then certain[key_of(p, true, q)] = true end
	end
	if next(certain) then
		local kept = {}
		for _, row in ipairs(outputs) do
			if certain[row.key] then kept[#kept + 1] = row end
		end
		outputs = kept
	else
		for _, row in ipairs(outputs) do
			if not is_fluid(row.key) then row.amount = math.max(1, math.floor(row.amount + 0.5)) end
		end
	end
	--- issue #261: fluid amounts on the engine's grid as clean numbers (14.4, not 14.400000035762787)
	for _, list in pairs({ inputs, outputs }) do
		for _, row in ipairs(list) do
			if is_fluid(row.key) then row.amount = M.clean_amount(row.amount) end
		end
	end
	return inputs, outputs
end

local function num(n)
	if n == math.floor(n) then return string.format("%d", n) end
	return string.format("%.6g", n)
end

--- The identity of a pattern: two equal patterns (in two providers) are one pattern of the network, their
--- machines are pooled. Issue #896: a pattern for all qualities is another item than the normal one, so it has an id of its
--- own (blueprints, "Clear unused network patterns"); the network works with the ids of its qualities (M.in_quality).
function M.id_of(def)
	if def.all_qualities then
		return "a/" .. M.id_of{ kind = def.kind, recipe = def.recipe, inputs = def.inputs, outputs = def.outputs }
	end
	if def.kind == "crafting" then return "c/" .. def.recipe .. (def.quality and ("@" .. def.quality) or "") end   -- (#352)
	local function part(list)
		local rows = {}
		for _, r in ipairs(list) do rows[#rows + 1] = r.key .. "*" .. num(r.amount) end
		table.sort(rows)
		return table.concat(rows, ",")
	end
	return "p/" .. part(def.inputs) .. ">" .. part(def.outputs)
end

--- issue #352: the item entries of a recipe's list in the pattern's quality (`quality` on each, as the planner reads it)
local function with_quality(list, q)
	if not q then return list end
	for _, e in pairs(list) do
		if e.type ~= "fluid" then e.quality = q end
	end
	return list
end

--- What the planner and the jobs use: ingredients and products as { type, name, amount, quality, ... } like a recipe's
--- (issue #352: `quality` on items of another quality than normal). A crafting pattern reads its recipe (probabilities and
--- ranges included) in its quality, a processing pattern its rows.
function M.ingredients(def)
	if def.kind == "crafting" then
		local proto = prototypes.recipe[def.recipe]
		return proto and with_quality(proto.ingredients, def.quality) or {}
	end
	local out = {}
	for _, r in ipairs(def.inputs) do
		if is_fluid(r.key) then                              -- (issue #159: a temperature in the key is exact)
			local name, deg = N.split_fluid_key(r.key)
			out[#out + 1] = { type = "fluid", name = name, amount = r.amount, temperature = deg }
		else
			local name, q = N.parse_key(r.key)
			out[#out + 1] = { type = "item", name = name, amount = r.amount, quality = q ~= "normal" and q or nil }
		end
	end
	return out
end

function M.products(def)
	if def.kind == "crafting" then
		local proto = prototypes.recipe[def.recipe]
		return proto and with_quality(proto.products, def.quality) or {}
	end
	local out = {}
	for _, r in ipairs(def.outputs) do
		if is_fluid(r.key) then
			local name, deg = N.split_fluid_key(r.key)
			out[#out + 1] = { type = "fluid", name = name, amount = r.amount, temperature = deg }
		else
			local name, q = N.parse_key(r.key)
			out[#out + 1] = { type = "item", name = name, amount = r.amount, quality = q ~= "normal" and q or nil }
		end
	end
	return out
end

--- amount of `key` per run of the pattern (from its rows)
function M.output_of(def, key)
	for _, r in ipairs(def.outputs) do if r.key == key then return r.amount end end
	return 0
end

--------------------------------------------------------------------------------
--- the item
--------------------------------------------------------------------------------

--- a LocalisedString of many parts (at most 19 per level: nested)
local function concat(parts)
	if #parts <= 19 then
		local out = { "" }
		for _, p in ipairs(parts) do out[#out + 1] = p end
		return out
	end
	local groups = {}
	for i = 1, #parts, 19 do
		local g = { "" }
		for j = i, math.min(i + 18, #parts) do g[#g + 1] = parts[j] end
		groups[#groups + 1] = g
	end
	return concat(groups)
end

--------------------------------------------------------------------------------
--- Issue #850: the machine a pattern belongs to (a line of its tooltip). Prototype data only, read once per load (never in
--- `storage`): the crafting machines (assembling machines and furnaces, not hidden) by crafting category, and the machine
--- families other mods registered with ME_NETWORK.set_machine_family (mod-data "fork-me-network", machine_families: a family
--- names its machines, e.g. every tier of a lathe and the steam one, and/or its recipe categories, e.g. `lv-lathe-recipes` to
--- `uxv-lathe-recipes`; docs/API.md). The machines of a recipe's categories are grouped by the family of the category, else
--- by the family of the machine, else by fast_replaceable_group, else each is a group of its own; a group is shown by its family's name,
--- else by its first machine (the lowest crafting speed, then by order and name). At most MACHINE_GROUPS groups, then "+N".
--- A recipe no machine makes (only by hand) gets no line.
--------------------------------------------------------------------------------

local MACHINE_GROUPS = 3
local machine_cache = { by_category = nil, family_of = nil, category_family = nil, families = nil, recipe = {} }

local function machine_facts()
	if machine_cache.by_category then return end
	local by_category, family_of, category_family, families = {}, {}, {}, {}
	local md = prototypes.mod_data["fork-me-network"]
	local ids = {}
	for name in pairs(md and md.data.machine_families or {}) do ids[#ids + 1] = name end
	table.sort(ids)                       -- (a name in two families: the first by family name, the same on every load)
	for _, name in ipairs(ids) do
		local f = md.data.machine_families[name]
		if type(f) == "table" then
			families[name] = f
			for _, e in pairs(type(f.entities) == "table" and f.entities or {}) do
				if type(e) == "string" and not family_of[e] then family_of[e] = name end
			end
			for _, c in pairs(type(f.categories) == "table" and f.categories or {}) do
				if type(c) == "string" and not category_family[c] then category_family[c] = name end
			end
		end
	end
	for name, proto in pairs(prototypes.get_entity_filtered{ { filter = "type", type = { "assembling-machine", "furnace" } } }) do
		if not proto.hidden then
			for category in pairs(proto.crafting_categories or {}) do
				local list = by_category[category]
				if not list then
					list = {}
					by_category[category] = list
				end
				list[#list + 1] = name
			end
		end
	end
	machine_cache.by_category, machine_cache.family_of, machine_cache.families = by_category, family_of, families
	machine_cache.category_family = category_family
end

local function speed_of(proto)
	local ok, v = pcall(function() return proto.get_crafting_speed() end)
	return ok and type(v) == "number" and v or 0
end

--- the machine groups of a recipe: a list of { entity = name shown as its icon, name = LocalisedString } (cached per recipe)
function M.machines_of(recipe_name)
	local cached = machine_cache.recipe[recipe_name]
	if cached then return cached end
	machine_facts()
	local recipe = prototypes.recipe[recipe_name]
	local groups, order = {}, {}
	local seen = {}
	for _, category in pairs(recipe and recipe.categories or {}) do
		for _, name in ipairs(machine_cache.by_category[category] or {}) do
			if not seen[name] then
				seen[name] = true
				local proto = prototypes.entity[name]
				local family = machine_cache.category_family[category] or machine_cache.family_of[name]
				local id = family and ("family:" .. family)
					or (proto.fast_replaceable_group and proto.fast_replaceable_group ~= "" and ("group:" .. proto.fast_replaceable_group))
					or ("entity:" .. name)
				local g = groups[id]
				if not g then
					g = { family = family, members = {} }
					groups[id] = g
					order[#order + 1] = id
				end
				g.members[#g.members + 1] = { name = name, speed = speed_of(proto), order = proto.order or "" }
			end
		end
	end
	local out = {}
	for _, id in ipairs(order) do
		local g = groups[id]
		table.sort(g.members, function(a, b)
			if a.speed ~= b.speed then return a.speed < b.speed end
			if a.order ~= b.order then return a.order < b.order end
			return a.name < b.name
		end)
		local first = g.members[1]
		local f = g.family and machine_cache.families[g.family]
		local icon = f and type(f.icon_entity) == "string" and prototypes.entity[f.icon_entity] and f.icon_entity or first.name
		out[#out + 1] = { entity = icon, name = f and f.localised_name or prototypes.entity[first.name].localised_name,
			sort = (prototypes.entity[icon].order or "") .. "\0" .. icon }
	end
	table.sort(out, function(a, b) return a.sort < b.sort end)
	machine_cache.recipe[recipe_name] = out
	return out
end

--- Issue #904: how the machine `entity_name` is named for recipe `recipe_name` (nil: a processing pattern without one):
--- { id, entity = name shown as its icon, name = LocalisedString }: its family as above, else the machine itself (the machine
--- is there, so another one of its fast_replaceable_group would be the wrong name)
function M.machine_label(entity_name, recipe_name)
	machine_facts()
	local proto = prototypes.entity[entity_name]
	local recipe = recipe_name and prototypes.recipe[recipe_name]
	local family
	for _, category in pairs(recipe and recipe.categories or {}) do
		if (proto.crafting_categories or {})[category] then family = family or machine_cache.category_family[category] end
	end
	family = family or machine_cache.family_of[entity_name]
	local f = family and machine_cache.families[family]
	if not f then return { id = entity_name, entity = entity_name, name = proto.localised_name } end
	return { id = "family:" .. family, name = f.localised_name or proto.localised_name,
		entity = type(f.icon_entity) == "string" and prototypes.entity[f.icon_entity] and f.icon_entity or entity_name }
end

--- the tooltip line of the machines of a recipe ("\nMachine: [entity=...] Lathe"), or nil when no machine makes it
function M.machine_line(recipe_name)
	local list = M.machines_of(recipe_name)
	if #list == 0 then return nil end
	local parts = {}
	for i, m in ipairs(list) do
		if i > MACHINE_GROUPS then
			parts[#parts + 1] = { "", ", ", { "fork-me-pattern.tip-machines-more", #list - MACHINE_GROUPS } }
			break
		end
		parts[#parts + 1] = { "", i > 1 and ", " or "", "[entity=" .. m.entity .. "] ", m.name }
	end
	return { "", "\n", { #list == 1 and "fork-me-pattern.tip-machine" or "fork-me-pattern.tip-machines", concat(parts) } }
end

local function row_text(r)
	if is_fluid(r.key) then
		local proto = prototypes.fluid[fluid_name(r.key)]
		local _, deg = N.split_fluid_key(r.key)
		return { "", "\n  [fluid=" .. fluid_name(r.key) .. "] " .. num(r.amount) .. " ", proto and proto.localised_name or r.key,
			deg and (" (" .. deg .. " °C)") or "" }
	end
	local name, q = N.parse_key(r.key)
	local proto = prototypes.item[name]
	local qp = q ~= "normal" and prototypes.quality[q]
	return { "", "\n  [item=" .. name .. (qp and (",quality=" .. q) or "") .. "] " .. num(r.amount) .. "x ",
		proto and proto.localised_name or r.key, qp and { "", " (", qp.localised_name, ")" } or "" }
end

--- The tooltip of an encoded pattern: kind (and recipe), the inputs and the outputs
function M.description(def)
	local parts = {}
	if def.kind == "crafting" then
		local proto = prototypes.recipe[def.recipe]
		local qp = def.quality and prototypes.quality[def.quality]
		parts[#parts + 1] = { "fork-me-pattern.tip-crafting", "[recipe=" .. def.recipe .. (qp and (",quality=" .. def.quality) or "") .. "]",
			qp and { "", proto and proto.localised_name or def.recipe, " (", qp.localised_name, ")" } or (proto and proto.localised_name or def.recipe) }
	else
		parts[#parts + 1] = { "fork-me-pattern.tip-processing" }
	end
	if def.all_qualities then parts[#parts + 1] = { "", "\n", { "fork-me-pattern.tip-all-qualities" } } end      -- (issue #896)
	--- issue #850: the machine (family) of a pattern with a recipe; a processing pattern written by hand has none
	local machines = type(def.recipe) == "string" and prototypes.recipe[def.recipe] and M.machine_line(def.recipe)
	if machines then parts[#parts + 1] = machines end
	parts[#parts + 1] = { "", "\n", { "fork-me-pattern.tip-inputs" } }
	for _, r in ipairs(def.inputs) do parts[#parts + 1] = row_text(r) end
	parts[#parts + 1] = { "", "\n", { "fork-me-pattern.tip-outputs" } }
	for _, r in ipairs(def.outputs) do parts[#parts + 1] = row_text(r) end
	return concat(parts)
end

--- Issue #850: the description of an encoded pattern is made from its tag (scripts/fork-me-gui.lua describers): what the
--- network gives out, and what its terminal shows, always has the current text. A pattern that no longer validates keeps the
--- text of its raw data where that can be made, else none.
G.describers[M.ENCODED] = function(tags)
	local raw = tags[M.TAG]
	if type(raw) ~= "table" then return nil end
	local def = M.normalize(raw)
	if def then return M.description(def) end
	local ok, d = pcall(M.description, raw)
	return ok and d or nil
end

--- the item stack definition of an encoded pattern
function M.stack_def(def)
	return { name = M.ENCODED, count = 1, tags = { [M.TAG] = def }, custom_description = M.description(def) }
end

--- the pattern of an encoded pattern stack (as stored: not validated), nil for anything else
function M.read(stack)
	if not (stack and stack.valid_for_read and stack.name == M.ENCODED and stack.is_item_with_tags) then return nil end
	local tags = stack.tags
	local def = tags and tags[M.TAG]
	if type(def) ~= "table" then return nil end
	return def
end

--- true for an encoded pattern stack (even with broken data: it can still be cleared)
function M.is_encoded(stack)
	return stack ~= nil and stack.valid_for_read and stack.name == M.ENCODED
end

--- The pattern and its tooltip data for a GUI or a test: { kind, recipe, inputs, outputs, id, description }
function M.info(stack)
	local raw = M.read(stack)
	if not raw then return nil end
	local def, why = M.normalize(raw)
	local out = { kind = raw.kind, recipe = raw.recipe, quality = raw.quality, inputs = raw.inputs, outputs = raw.outputs,
		all_qualities = raw.all_qualities, valid = def ~= nil, reason = why }
	if def then out.id = M.id_of(def) out.description = M.description(def) end
	return out
end

--------------------------------------------------------------------------------
--- encoding and clearing (the logic of the ME Pattern Terminal, scripts/fork-me-patternterm.lua; the runtime test calls the
--- same functions)
--------------------------------------------------------------------------------

--- Encode `def` as GTNH's ME Pattern Terminal does (Applied-Energistics-2-Unofficial, appeng/helpers/PatternEncodingHelper.java
--- `encode`; written anew here): `blank` and `output` are the two slots of the block (LuaItemStacks), `net` the block's network
--- (or nil). An encoded pattern lying in the output slot is encoded again in place and no blank is used. Else the blank comes
--- from the blank slot, and when that is empty, one from the network; with none there nothing is done. The encoded pattern
--- lands in the output slot. Returns "output", or nil and a reason ("invalid" and the like, "no-blank", "output-full").
function M.encode_slots(blank, output, net, def)
	local clean, why = M.normalize(def)
	if not clean then return nil, why end
	local item = M.stack_def(clean)
	if M.is_encoded(output) then
		output.set_stack(item)
		return "output"
	end
	if output and output.valid_for_read then return nil, "output-full" end     -- (the slot takes encoded patterns only: defensive)
	local from
	if blank and blank.valid_for_read and blank.name == M.BLANK and blank.quality.name == "normal" then
		from = "slot"
	elseif net and N.count(net, M.BLANK, "normal") > 0 then
		from = "network"
	else
		return nil, "no-blank"
	end
	if from == "slot" then
		blank.count = blank.count - 1
	elseif N.extract(net, M.BLANK, "normal", 1) ~= 1 then
		return nil, "no-blank"
	end
	output.set_stack(item)
	return "output"
end

--- Clear an encoded pattern stack: it becomes one blank pattern. Returns true when it did.
function M.clear(stack)
	if not M.is_encoded(stack) then return false end
	stack.set_stack{ name = M.BLANK, count = 1 }
	return true
end

return M
