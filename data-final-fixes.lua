--- ME Network: the last data stage.

--- Issue #3: the old fluid blocks (ME_NETWORK.removed: ME Fluid Interface, ME Fluid Import / Export / Storage Bus) are
--- made by no recipe. A mod that makes a recipe for one of them itself (Gregtorio Continued 0.5.0 does, in its
--- prototypes/120-fork-me-network-compat.lua) loses that recipe here, and every technology loses its unlock (issue #146:
--- the items are gone, so such a recipe would stop the game from loading; migrations/me-network-old-fluid-blocks.json
--- turns a stray item into the unified one). The legacy Crafting CPUs (issue #145) are in ME_NETWORK.removed too.
local ME = ME_NETWORK
local function makes_removed(recipe)
	if ME.removed[recipe.name] then return true end
	for _, r in pairs(recipe.results or {}) do
		if (r.type == nil or r.type == "item") and ME.removed[r.name] then return true end
	end
	return false
end
local gone = {}
for name, recipe in pairs(data.raw.recipe) do
	if makes_removed(recipe) then gone[#gone + 1] = name end
end
table.sort(gone)
for _, name in ipairs(gone) do
	log("ME-NETWORK: recipe " .. name .. " makes an item that is no longer made, removed")
	ME.remove_recipe(name)
end

--- Issue #12: a crafting machine's recipe pasted onto the ME Interface, the import, export and storage bus
--- (scripts/fork-me-recipe-paste.lua). The game raises on_entity_settings_pasted for such a pair only when the
--- source prototype lists the target in additional_pastable_entities, so every crafting machine of every mod gets
--- the four blocks added to its list (what other mods put there stays; the lists are in prototypes/paste.lua).
local PASTE = require("prototypes.paste")
for _, machine_type in pairs(PASTE.MACHINE_TYPES) do
	for _, machine in pairs(data.raw[machine_type] or {}) do PASTE.add_targets(machine, PASTE.MACHINE_TARGETS) end
end

--- Issue #110: the Acceleration Card is a module (the ME Molecular Assembler's module slots show it), and a machine without
--- `allowed_module_categories` takes every category: so every machine and beacon that has module slots and no list gets one
--- with every module category of the game but this mod's. A list another mod made already (Gregtorio Continued gives its
--- machines "every category but mold" in its data stage, which names this mod's category too) loses this mod's category. The
--- ME Molecular Assembler is the one machine that keeps it (its list is only the card). A category another mod adds in its own
--- data-final-fixes, after this one, is not in the lists made here: such a mod lists its machines itself.
--- Issue #849: a mod that fills the `nil` lists with defaults of its own in its data-final-fixes must load before this mod
--- (a hidden optional dependency in info.json), or it finds every list filled here and its defaults never apply. The known
--- case is Pyanodons: pypostprocessing gives every machine without a list {productivity, speed, efficiency, quality}, and
--- pyalienlife's farm modules (vrauks, auogs, moss, ...) fit only into the farms, whose lists pyalienlife sets itself.
--- Loaded before it, this loop gave every assembling machine all of the farm categories.
do
	local categories = {}
	for name in pairs(data.raw["module-category"] or {}) do
		if name ~= ME.ACCELERATION then categories[#categories + 1] = name end
	end
	table.sort(categories)
	for _, prototypes_of_type in pairs(data.raw) do
		for name, entity in pairs(prototypes_of_type) do
			if type(entity) == "table" and type(entity.module_slots) == "number" and entity.module_slots > 0 and not ME.assemblers[name] then
				if entity.allowed_module_categories == nil then
					entity.allowed_module_categories = table.deepcopy(categories)
				else
					local kept = {}
					for _, category in ipairs(entity.allowed_module_categories) do
						if category ~= ME.ACCELERATION then kept[#kept + 1] = category end
					end
					entity.allowed_module_categories = kept
				end
			end
		end
	end
end

--- Issue #850: the machine families of ME_NETWORK.set_machine_family keep only names of crafting machines and of recipe
--- categories (one log line per name dropped); a family left without either is dropped. (A family registered in a later
--- data-final-fixes is not checked here; the runtime skips unknown names as well.)
do
	local md = data.raw["mod-data"]["fork-me-network"]
	local families = md and md.data.machine_families or {}
	local names = {}
	for name in pairs(families) do names[#names + 1] = name end
	table.sort(names)
	local function machine(name)
		return (data.raw["assembling-machine"] or {})[name] or (data.raw["furnace"] or {})[name]
	end
	local function category(name) return (data.raw["recipe-category"] or {})[name] end
	local function keep(family, list, exists, what)
		local kept = {}
		for _, e in ipairs(list or {}) do
			if exists(e) then kept[#kept + 1] = e else log("ME-NETWORK: machine family " .. family .. ": " .. e .. " is no " .. what .. ", dropped") end
		end
		return kept
	end
	for _, name in ipairs(names) do
		local f = families[name]
		f.entities = keep(name, f.entities, machine, "crafting machine")
		f.categories = keep(name, f.categories, category, "recipe category")
		if f.icon_entity and not machine(f.icon_entity) then
			log("ME-NETWORK: machine family " .. name .. ": icon " .. f.icon_entity .. " is no crafting machine, dropped")
			f.icon_entity = nil
		end
		if #f.entities == 0 and #f.categories == 0 then
			log("ME-NETWORK: machine family " .. name .. " has no crafting machine and no recipe category, dropped")
			families[name] = nil
		end
	end
end

--- Issue #561: the ME Memory Card holds its settings per item (its item number), so it never stacks: a mod that raises the
--- stack of every "me-...-card" in its data stage (Gregtorio Continued's compat file) would break its "not-stackable" flag
local memory_card = data.raw["selection-tool"]["me-memory-card"]
if memory_card then memory_card.stack_size = 1 end

--- Issue #17: the upgrade cards technology costs what ME 64k Storage costs (its prerequisite), unless a mod set it
--- itself (ME_NETWORK.set_technology). A mod that puts the network on its own tiers (Gregtorio Continued) thereby gets a
--- researchable cards technology on the 64k tier before it knows about the cards.
local cards_tech, storage_64k = data.raw.technology["me-upgrade-cards"], data.raw.technology["me-storage-64k"]
if cards_tech and storage_64k and not ME.customized["me-upgrade-cards"] then
	cards_tech.unit = table.deepcopy(storage_64k.unit)
	cards_tech.research_trigger = table.deepcopy(storage_64k.research_trigger)
	if cards_tech.research_trigger then cards_tech.unit = nil end
	--- (issue #594: its other prerequisites stay: the circuit network, whose combinators the Group Filter and Inverter
	--- Cards take; before, they were dropped here)
	local prerequisites = { "me-storage-64k" }
	for _, p in ipairs(cards_tech.prerequisites or {}) do
		if p ~= "me-storage-64k" then prerequisites[#prerequisites + 1] = p end
	end
	cards_tech.prerequisites = prerequisites
end

--- Issue #6: a crafting block recipe (the multiblock crafting CPUs) that no technology unlocks, because another mod
--- replaced the recipe list of its technology (ME_NETWORK.set_technology: Gregtorio Continued sets me-autocrafting,
--- me-co-processing and me-quantum-crafting), is unlocked by its technology of this mod again; a mod that gives the
--- recipe to a technology of its own keeps that.
local unlocked = {}
for _, tech in pairs(data.raw.technology) do
	for _, e in pairs(tech.effects or {}) do
		if e.type == "unlock-recipe" then unlocked[e.recipe] = true end
	end
end
local blocks = {}
for name in pairs(ME.crafting_block_tech or {}) do blocks[#blocks + 1] = name end
table.sort(blocks)
for _, name in ipairs(blocks) do
	local tech = data.raw.technology[ME.crafting_block_tech[name]]
	if data.raw.recipe[name] and not unlocked[name] and tech then
		tech.effects = tech.effects or {}
		tech.effects[#tech.effects + 1] = { type = "unlock-recipe", recipe = name }
		data.raw.recipe[name].enabled = false
	end
end

--- Issue #110: the Acceleration Card is unlocked by the cards technology in the same way: a mod that replaced that technology's
--- recipe list (Gregtorio Continued does) has not heard of a card this mod added later, so the card's recipe, its own
--- (Gregtorio's compat file gives it the GregTech ingredients) or ours, is unlocked there as well.
--- Issue #156: the same for the Pattern Capacity Card; issue #354: the Group Filter Card; issue #356: the Super Speed and
--- Superluminal Speed Cards; issue #411: the Crafting Card.
for _, name in ipairs({ "me-acceleration-card", "me-pattern-capacity-card", "me-interface-capacity-card", "me-sticky-card",
		"me-group-filter-card", "me-super-speed-card", "me-superluminal-speed-card", "me-crafting-card" }) do
	local tech, recipe = data.raw.technology["me-upgrade-cards"], data.raw.recipe[name]
	if tech and recipe and not unlocked[name] then
		tech.effects = tech.effects or {}
		tech.effects[#tech.effects + 1] = { type = "unlock-recipe", recipe = name }
		recipe.enabled = false
	end
end

--- Issue #267: the cell lights (and a graphics mod's cells) of the ME Drive and the ME Chest are hidden entities on the
--- block's position, not render objects: the game draws an entity in the order of its y position, so a character south of
--- a drive is drawn over its lights like over its picture, one north of it under them. secondary_draw_order puts them
--- above the block's picture (0) at the same position: the cell 1, the light 2. Their pictures are made here, after
--- every mod set the mod-data's drive view (docs/API.md: in data.lua or data-updates.lua), one variation per bay and
--- state: a light is the white square tinted (variation (bay - 1) * 4 + state, the states of LIGHT_COLORS), a cell the
--- view's sprite (variation (bay - 1) * 2 + 1 for an item cell, + 2 for a fluid cell). scripts/fork-me-network.lua
--- draw_leds sets the variation.
do
	local md = data.raw["mod-data"]["fork-me-network"]
	local view = md and md.data.drive_view
	local LIGHT = "__me-network__/graphics/entity/fork/ae2/hd/me-light.png"
	--- room, high (above 75 %), full, off (a chest without power): the script's order
	local LIGHT_COLORS = { { 0.3, 0.85, 0.4 }, { 1, 0.6, 0.1 }, { 0.95, 0.2, 0.15 }, { 0.06, 0.06, 0.08 } }
	local FLAGS = { "not-on-map", "not-blueprintable", "not-deconstructable", "not-upgradable", "hide-alt-info",
		"no-copy-paste", "not-in-kill-statistics", "placeable-off-grid" }
	--- a point of the 64 px picture (64 px a tile, from its top left) as a shift from the entity's center
	local function shift(x, y) return { x / 64 - 0.5, y / 64 - 0.5 } end
	local function part(name, pictures, order)
		return { type = "simple-entity-with-force", name = name, hidden = true, flags = FLAGS, selectable_in_game = false,
			collision_box = { { 0, 0 }, { 0, 0 } }, collision_mask = { layers = {} }, max_health = 1,
			render_layer = "object", secondary_draw_order = order, random_variation_on_create = false, pictures = pictures,
			icon = "__me-network__/graphics/icons/hd/me-drive.png", icon_size = 64 }
	end
	for _, kind in pairs({ "drive", "chest" }) do
		local v = view and view[kind]
		if v and v.bays and v.light then
			local l, lights = v.light, {}
			for _, bay in ipairs(v.bays) do
				for _, c in ipairs(LIGHT_COLORS) do
					--- the square at scale 1/16: 8 of its px are one px of the 64 px picture
					lights[#lights + 1] = { filename = LIGHT, priority = "high", scale = 1 / 16, tint = c,
						width = math.max(1, math.floor(l.w * 8 + 0.5)), height = math.max(1, math.floor(l.h * 8 + 0.5)),
						shift = shift(bay.x + l.x + l.w / 2, bay.y + l.y + l.h / 2) }
				end
			end
			data:extend({ part("me-" .. kind .. "-light", lights, 2) })
			local cells = v.cells
			local item, fluid = cells and data.raw.sprite[cells.item], cells and data.raw.sprite[cells.fluid]
			if item and fluid then
				local pictures = {}
				for _, bay in ipairs(v.bays) do
					for _, sprite in ipairs({ item, fluid }) do
						pictures[#pictures + 1] = { filename = sprite.filename, priority = "high", width = sprite.width,
							height = sprite.height, x = sprite.x, y = sprite.y, scale = sprite.scale,
							shift = shift(bay.x + cells.w / 2, bay.y + cells.h / 2) }
					end
				end
				data:extend({ part("me-" .. kind .. "-cell", pictures, 1) })
			end
		end
	end
	--- issue #282: the buses' markers (their plate and arrows, the second layer of each direction's picture) on the face of
	--- the mod-data's bus view (docs/API.md), set by a graphics mod that replaces the buses' pictures: a marker is drawn
	--- for a face of 58 px at the picture's top left (prototypes/network.lua BUS_FACE), so it is scaled and moved to the
	--- view's square. With this mod's own view it stays where it is. Issue #518: the ME Logistic Storage Bus's marker (its
	--- orange marks and storage chest) likewise; it is not rotated, so its picture is one sprite with the marker as its
	--- second layer.
	local bview = md and md.data.bus_view
	if bview and bview.size and bview.size > 0 then
		local function place(layers)
			local m = layers and layers[2]
			if m and m.filename and m.filename:find("%-marker%.png$") then
				m.scale = 0.5 * bview.size / m.width
				m.shift = { (bview.x + bview.size / 2) / 64 - 0.5, (bview.y + bview.size / 2) / 64 - 0.5 }
			end
		end
		for _, name in pairs({ "me-import-bus", "me-export-bus", "me-storage-bus" }) do
			--- (issue #628: the buses are display panels, their pictures `sprites`; the hidden legacy blocks keep `picture`)
			for _, e in pairs({ data.raw["display-panel"][name], data.raw["simple-entity-with-force"][name .. "-legacy"] }) do
				local pic = e.sprites or e.picture
				for _, dir in pairs({ "north", "east", "south", "west" }) do
					place(pic and pic[dir] and pic[dir].layers)
				end
			end
		end
		for _, name in pairs({ "me-item-p2p-tunnel", "me-fluid-p2p-tunnel" }) do   -- (issue #629: the tunnels, simple entities)
			local e = data.raw["simple-entity-with-force"][name]
			for _, dir in pairs({ "north", "east", "south", "west" }) do
				place(e and e.picture and e.picture[dir] and e.picture[dir].layers)
			end
		end
		local lbus = data.raw["simple-entity-with-force"]["me-logistic-storage-bus"]
		place(lbus and lbus.picture and lbus.picture.layers)
	end
	--- issue #278: the ME Controller's state as a graphics mod draws it (the mod-data's controller view, docs/API.md): a
	--- hidden entity of the same kind on the controller's position, above its picture, one animation variation per state
	--- (off, on, conflict: scripts/fork-me-network.lua CONTROLLER_STATE); a state the view has no animation for shows the
	--- controller's picture alone. Without any, no entity.
	local cview = md and md.data.controller_view
	if cview and (cview.off or cview.on or cview.conflict) then
		local NONE = { filename = "__core__/graphics/empty.png", priority = "high", width = 1, height = 1 }
		local light = part("me-controller-light", nil, 1)
		light.icon = "__me-network__/graphics/icons/hd/me-controller.png"
		light.animations = { cview.off or NONE, cview.on or NONE, cview.conflict or NONE }
		data:extend({ light })
	end
end

--- Issue #729: the ME Space Molecular Assembler on spaceships. Space Exploration's data-final-fixes (which ran before this
--- one: it is an optional dependency) makes a hidden "-grounded" twin of every machine with a "space-..." category whose
--- mask lacks the spaceship layer, and swaps the two when a ship lands on a planet; the assembler had the layer until
--- here (prototypes/compat/space-exploration-early.lua), so no twin was made. Now the layer goes: the assembler can be
--- built on spaceship floor and is never swapped. (On a planet's ground the network switches it off: M.assembler_step.)
if ME.space_assembler and spaceship_collision_layer then
	local name = ME.space_assembler.name
	local asm = data.raw["assembling-machine"][name]
	if asm and asm.collision_mask and asm.collision_mask.layers then
		if data.raw["assembling-machine"][name .. "-grounded"] then
			log("ME-NETWORK: " .. name .. " has a grounded twin of Space Exploration; it stays off spaceships")
		else
			asm.collision_mask.layers[spaceship_collision_layer] = nil
			--- Space Exploration's tooltip line "Cannot be placed on: land, spaceship" (on the entity and its item) was
			--- written from the mask with the layer: it names the land alone now
			for _, proto in pairs({ asm, data.raw.item[name] }) do
				for _, field in pairs(proto.custom_tooltip_fields or {}) do
					if type(field.value) == "table" and field.value[1] == "space-exploration.cannot_be_placed_on_line" then
						field.value = { "space-exploration.cannot_be_placed_on_line", { "space-exploration.collision_mask_land" } }
					end
				end
			end
		end
	end
end
