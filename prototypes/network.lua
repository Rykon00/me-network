--------------------------------------------------------------------------------
--- ME NETWORK (Gregtorio issue #68, step R1; design: docs/ME-REWORK.md, guide: docs/AE2.md)
--- Applied Energistics 2 style, no logistic network:
---   * ME Cable        = the fluix cable item places it. 1x1, connects on all four sides; a network is
---                       a connected group of ME blocks (cables, controller, drives, terminals, ...).
---   * ME Controller   = 2x2 electric energy interface: a network works with exactly one powered
---                       controller (two are a conflict). Its power use grows with the network.
---   * ME Drive        = the drive chassis item places it: 10 slots for storage cells (script GUI).
---   * Storage cells   = item-with-tags, stack size 1: the stored items live in the cell (AE2 bytes and
---                       types); a cell taken out carries its contents in its tags.
---   * ME Interface    = container with filterable slots: filtered slots are kept filled from the network
---                       (export), everything else is moved into the network (import).
---   * ME Import / Export Bus = rotatable 1x1 blocks that pull from / push into the entity they face.
---   * ME Storage Bus  = rotatable 1x1 block: the chest or cargo wagon it faces is storage of the network
---                       (scripts/fork-me-storagebus.lua).
---   * ME Terminal     = powered screen, the central GUI (scripts/fork-me-terminal.lua).
--- The old prototypes (roboport controller, logistic chest drives, requester interface) are gone since issue #146
--- (0.5.0 converted them; a save from before it is refused, control.lua). Runtime: scripts/fork-me-network.lua (graph,
--- storage, drives), scripts/fork-me-io.lua (interface, buses). Numbers reach the runtime through the
--- mod-data "fork-me-network". Sprites and icons: tools/gen_ae2_sprites.py.
--- Recipes and technologies here are the standalone ones (vanilla items and science); another mod can replace
--- them through ME_NETWORK (prototypes/api.lua). The prototype names are kept from Gregtorio Continued, where this
--- network was made: saves find their entities and items by name.
--------------------------------------------------------------------------------

local ME = ME_NETWORK
local ENTITY_PATH = ME.entity_path
local ICON_PATH = ME.icons

--- cell tier -> "k"
local CELLS = {
	{ tier = "1k",   k = 1 },
	{ tier = "4k",   k = 4 },
	{ tier = "16k",  k = 16 },
	{ tier = "64k",  k = 64 },
	{ tier = "256k", k = 256 },
	--- issue #414: AE2-Unofficial's 1024k, 4096k and 16384k cells (core/api/definitions/ApiItems.java, ItemAdvancedStorageCell:
	--- 63 types, k * 1024 bytes, k * 8 bytes per type)
	{ tier = "1024k", k = 1024 },
	{ tier = "4096k", k = 4096 },
	{ tier = "16384k", k = 16384 },
}
local DRIVE_SLOTS = 10              -- AE2's ME Drive
local MAX_TYPES = 63                -- AE2: types per cell
local INTERFACE_SLOTS = 18          -- AE2: 9 config + 9 storage slots

local CONTROLLER, CABLE, DRIVE, INTERFACE = "me-network-controller", "me-cable", "me-drive", "me-network-interface"
local IMPORT_BUS, EXPORT_BUS = "me-import-bus", "me-export-bus"
local STORAGE_BUS = "me-storage-bus"
local UNDERGROUND = "me-underground-cable"
local UNDERGROUND_REACH = 10        -- max_underground_distance of the underground cable (the underground pipe's)
--- issue #623: the underground cable's fluid box is only there for the engine's pairing, so a chain of them is a fluid
--- segment and would be capped by the pipeline extent (default 320 tiles): no cable length may ever overextend
local NO_PIPELINE_EXTENT = 4294967295  -- uint32 maximum of FluidBox::max_pipeline_extent
--- issue #229: the ME Chest and its hidden parts on its tile (its own power buffer, its fluid input)
local CHEST, CHEST_POWER, CHEST_FLUID = "me-chest", "me-chest-power", "me-chest-fluid"
local CHEST_WATTS = ME.power_w("chest")   -- W: what it draws from the power grid on its own (issue #680: a startup setting)
local CHEST_FLUID_VOLUME = 1000
--- cables can be walked over (like heat pipes): no "player" layer, the rest of a building's mask. Since issue #129 so can the
--- buses and the ME Terminal (prototypes/api.lua)
local WALKABLE = ME.WALKABLE
local WIRED = require("prototypes.wired")      -- (issue #628: the blocks that take circuit wires themselves)



--------------------------------------------------------------------------------
--- ITEM GROUP AND SUBGROUPS
--------------------------------------------------------------------------------

--- Issue #474: the item group "ME Network" (ME.GROUP), a tab of its own in the inventory and the crafting window, after
--- Logistics (the base game's order "a"); every item of this mod sits in one of its rows (devcheck checks it). Its icon
--- is a file of its own, a copy of the ME Controller's icon until a drawn one replaces it (issue #475); the texture mod
--- can set another by the key "item-group/me-network" in its overrides.lua.
data:extend({ { type = "item-group", name = ME.GROUP, order = "a-me", icon = ME.root .. "graphics/item-group/me-network.png",
	icon_size = 64 } })

--- the rows of the tab, top to bottom. Every subgroup of this mod is defined here; the names of the older ones stay
--- (Gregtorio and the texture mod name them). A row holds at most 10 items, the width of the crafting window; a longer
--- one is split into two.
local ROWS = {
	"fork-me-network",              -- the ME Controller, the cables, the quantum bridge, the wireless link, the creative energy cell
	"fork-me-terminals",            -- the ME Terminal, the ME Interface Terminal, the monitors
	"fork-me-drives",               -- the ME Drive, the ME Chest, the ME IO Port, the ME Cell Workbench
	"fork-me-cells",                -- the item storage cells, 1k to Singularity
	"fork-me-fluid-cells",          -- the fluid storage cells, 1k to 16384k
	"fork-me-special-cells",        -- the View Cell, the void cells, the creative storage cell
	"fork-me-buses",                -- the ME Interface, the import, export and storage bus, the toggle buses
	"fork-me-automation",           -- the level maintainer, the circuit interface, the level emitters
	"fork-me-autocrafting",         -- the pattern provider, the pattern terminals, the patterns, the molecular assembler
	"fork-me-crafting-cpu",         -- the blocks of a Crafting CPU without storage: unit, co-processing unit, accelerators, monitor
	"fork-me-crafting-storage",     -- the crafting storage blocks, 1k to Singularity
	"fork-me-cards",                -- the upgrade cards that change what a block does
	"fork-me-capacity-speed-cards", -- the capacity and speed cards
	"fork-me-wireless",             -- the wireless access point, booster, terminal, module and the charger
	"fork-me-components",           -- the storage housing and the storage components
	"fork-me-fluid-drives",         -- (only the hidden old fluid drive items)
}
for i, name in ipairs(ROWS) do
	data:extend({ { type = "item-subgroup", name = name, group = ME.GROUP, order = string.format("%02d", i) } })
end




--------------------------------------------------------------------------------
--- THE BASIC ITEMS: cable, controller, interface, terminal, the drive and its chest, storage components and the
--- housing (the items of Gregtorio's upstream file 13-mv-age-item.lua; the entities they place are below)
--------------------------------------------------------------------------------

local HD_ICON, HD_ENTITY = ME.hd_icons, ME.hd_entity_path       -- issue #218: the 64 px pictures of the 3D style

local function I(list) local t = {} for i = 1, #list, 2 do t[#t + 1] = { type = "item", name = list[i], amount = list[i + 1] } end return t end

--- Recipes (issue #233): AE2's recipes (modern AE2, data/ae2/recipe; AE2-Unofficial for its own cards) with AE2's ingredients
--- and counts, every AE2 material by one vanilla stand-in (docs/AE2.md, "Recipes"): iron ingot = iron plate, copper ingot and
--- gold ingot = copper plate, diamond = processing unit, redstone, glowstone, fluix crystal and fluix dust = copper cable, certus
--- quartz = stone, glass, quartz glass and quartz fiber = plastic bar, sky stone = stone brick, logic processor = electronic
--- circuit, calculation processor = advanced circuit, engineering processor = processing unit (the ME Controller and the ME
--- Drive: an advanced circuit, so the network comes after advanced circuits as before), annihilation and formation core =
--- electronic circuit, illuminated panel = small lamp, piston = fast inserter, redstone torch = decider combinator, crafting
--- table = assembling machine 1, wool = copper cable, wireless receiver = radar, dense energy cell = 4 batteries, ender dust =
--- electronic circuit. Gregtorio Continued replaces them with its own (ME_NETWORK.replace_recipe).

--- fluix glass cable: 1 quartz fiber, 2 fluix crystals -> 4
ME.add_item{ name = "fluix-cable", icon = HD_ICON .. "fluix-cable.png", icon_size = 64, subgroup = "fork-me-network", order = "a0",
	recipe = { ingredients = I{ "plastic-bar", 1, "copper-cable", 2 }, amount = 4, energy_required = 0.5 } }
--- controller: 4 smooth sky stone, 4 fluix crystals, an engineering processor (an advanced circuit, see above)
ME.add_item{ name = "me-controller", icon = HD_ICON .. "me-controller.png", icon_size = 64, subgroup = "fork-me-network", order = "a", stack_size = 10,
	recipe = { ingredients = I{ "stone-brick", 4, "copper-cable", 4, "advanced-circuit", 1 }, energy_required = 5 } }
--- interface: 4 iron, 2 glass, an annihilation core, a formation core
ME.add_item{ name = "me-interface", icon = HD_ICON .. "me-interface.png", icon_size = 64, subgroup = "fork-me-buses", order = "b", stack_size = 50,
	recipe = { ingredients = I{ "iron-plate", 4, "plastic-bar", 2, "electronic-circuit", 2 }, energy_required = 2 } }
--- terminal: a formation core, an annihilation core, a logic processor, an illuminated panel
ME.add_item{ name = "me-terminal", icon = HD_ICON .. "me-terminal.png", icon_size = 64, subgroup = "fork-me-terminals", order = "a", stack_size = 50,
	recipe = { ingredients = I{ "electronic-circuit", 3, "small-lamp", 1 }, energy_required = 2 } }
--- ME Chest (issue #229): 2 glass, a terminal, 2 fluix cables, 2 iron, a copper
ME.add_item{ name = "me-chest", icon = HD_ICON .. "me-chest.png", icon_size = 64, subgroup = "fork-me-drives", order = "b",
	stack_size = 50,
	recipe = { ingredients = I{ "plastic-bar", 2, "me-terminal", 1, "fluix-cable", 2, "iron-plate", 2, "copper-plate", 1 }, energy_required = 2 } }
--- drive: 4 iron, 2 engineering processors (advanced circuits, see above), 2 fluix cables (no ME Chest: issue #231)
ME.add_item{ name = "me-drive", icon = HD_ICON .. "me-drive.png", icon_size = 64, subgroup = "fork-me-drives", order = "a", stack_size = 10,
	recipe = { ingredients = I{ "iron-plate", 4, "advanced-circuit", 2, "fluix-cable", 2 }, energy_required = 5 } }

--- AE2: a cell is a storage component in a housing; each component is made from three of the tier below
--- (housing: 2 quartz glass, 3 redstone, 2 iron, a copper; components: 1k 4 redstone, 4 certus quartz, a logic processor; 4k ...
--- 256k three of the tier below, a calculation processor, a quartz glass and 4 redstone (4k), glowstone (16k, 64k) or sky stone
--- dust (256k))
ME.add_item{ name = "basic-storage-housing", icon = HD_ICON .. "basic-storage-housing.png", icon_size = 64,   -- (issue #221)
	subgroup = "fork-me-components", order = "a0",
	recipe = { ingredients = I{ "plastic-bar", 2, "copper-cable", 3, "iron-plate", 2, "copper-plate", 1 }, energy_required = 2 } }
local COMPONENTS = {
	{ "1k",   I{ "copper-cable", 4, "stone", 4, "electronic-circuit", 1 } },
	{ "4k",   I{ "me-1k-storage-component", 3, "advanced-circuit", 1, "plastic-bar", 1, "copper-cable", 4 } },
	{ "16k",  I{ "me-4k-storage-component", 3, "advanced-circuit", 1, "plastic-bar", 1, "copper-cable", 4 } },
	{ "64k",  I{ "me-16k-storage-component", 3, "advanced-circuit", 1, "plastic-bar", 1, "copper-cable", 4 } },
	{ "256k", I{ "me-64k-storage-component", 3, "advanced-circuit", 1, "plastic-bar", 1, "stone-brick", 4 } },
	--- issue #414: AE2-Unofficial's recipe of every tier from 256k on (network/cells/storage-components.recipe: three of the
	--- tier below, an engineering and a logic processor, 4 glowstone): the 256k's stand-ins
	{ "1024k", I{ "me-256k-storage-component", 3, "advanced-circuit", 1, "plastic-bar", 1, "stone-brick", 4 } },
	{ "4096k", I{ "me-1024k-storage-component", 3, "advanced-circuit", 1, "plastic-bar", 1, "stone-brick", 4 } },
	{ "16384k", I{ "me-4096k-storage-component", 3, "advanced-circuit", 1, "plastic-bar", 1, "stone-brick", 4 } },
}
for i, c in ipairs(COMPONENTS) do
	ME.add_item{ name = "me-" .. c[1] .. "-storage-component", icon = HD_ICON .. "me-" .. c[1] .. "-storage-component.png",
		icon_size = 64, subgroup = "fork-me-components", order = "a" .. i,                              -- (issue #221)
		recipe = { ingredients = c[2], energy_required = 2 * i } }
end



--------------------------------------------------------------------------------
--- STORAGE CELLS (item-with-tags: the contents travel in the tags)
--------------------------------------------------------------------------------

local cell_data = {}

for i, c in ipairs(CELLS) do
	local cell = "me-" .. c.tier .. "-storage-cell"
	local order = string.format("%02d", i)

	--- cell = storage housing + storage component; an item with tags (a recycler would void the contents)
	local item = ME.add_item{
		type = "item-with-tags",
		name = cell,
		icon = HD_ICON .. cell .. ".png",
		icon_size = 64,
		subgroup = "fork-me-cells",
		order = order,
		stack_size = 1,
		recipe = { energy_required = 5, auto_recycle = false, ingredients = {
			{ type = "item", name = "me-" .. c.tier .. "-storage-component", amount = 1 },
			{ type = "item", name = "basic-storage-housing", amount = 1 },
		} },
	}
	local bytes = c.k * 1024
	local per_type = c.k * 8
	cell_data[cell] = { tier = c.tier, bytes = bytes, per_type = per_type, types = MAX_TYPES }
	item.localised_description = { "item-description.fork-me-storage-cell", c.tier, tostring(bytes),
		tostring(MAX_TYPES), tostring((bytes - per_type) * 8) }
end

--- The old drive items of before issue #68 (one item per tier: the chassis with four cells built in), for saves only: hidden,
--- no recipe, not placeable. A save of 0.5.x may hold them in inventories (0.5.0 left them there); without these prototypes
--- the engine would delete them when the save is loaded, before any script sees them. The load replaces each by an ME Drive
--- with its cells (scripts/fork-me-legacy-drives.lua, issue #777). 0.7.0 had removed them (issue #690) and refused such saves.
--- SAVE MIGRATIONS ARE NOT REMOVED (CONTRIBUTING.md): these prototypes and that conversion stay.
--- `extra`: the part of the old 256k recipe that is given back, if that item exists (Gregtorio's Acceleration Card).
local OLD_CELLS_PER_DRIVE = 4
local legacy_drives = {}
for i, tier in ipairs({ "1k", "4k", "16k", "64k", "256k" }) do
	local old = "me-drive-" .. tier
	ME.add_item{
		type = "item",
		name = old,
		icon = ICON_PATH .. "fork/" .. old .. ".png",
		icon_size = 32,
		subgroup = "fork-me-drives",
		order = "z" .. string.format("%02d", i),
		stack_size = 10,
		hidden = true,
		fields = { auto_recycle = false },                -- (no recycling recipe: it would give back a quarter of them)
		localised_description = { "item-description.fork-me-legacy-drive", { "item-name.me-" .. tier .. "-storage-cell" } },
		recipe = false,
	}
	legacy_drives[old] = { cell = "me-" .. tier .. "-storage-cell", cells = OLD_CELLS_PER_DRIVE,
		extra = tier == "256k" and { name = "acceleration-card", count = 1 } or nil }
end

--- Issue #414: AE2-Unofficial's Singularity cell (ItemExtremeStorageCell "Singularity": one type, Long.MAX_VALUE / 16 bytes,
--- 4096 bytes per type). Here 2^50 bytes: its one type holds up to 2^53 - 32768 items, the integers a Lua number counts
--- exactly (the storage engine's counts are numbers). AE2-U's recipe (network/cells/storage.recipe) is 8 Quantum cells (each
--- 4 16384k components, 4 quantum rings and a dense energy cell) around a matter condenser; here 8 16384k components, 4 ME
--- Quantum Bridges for the rings, 4 accumulators for the energy cells and a storage housing.
local SINGULARITY = "me-singularity-storage-cell"
local s_item = ME.add_item{
	type = "item-with-tags",
	name = SINGULARITY,
	icon = HD_ICON .. SINGULARITY .. ".png",
	icon_size = 64,
	subgroup = "fork-me-cells",
	order = "09",
	stack_size = 1,
	recipe = { energy_required = 30, auto_recycle = false, ingredients = I{ "me-16384k-storage-component", 8,
		"me-quantum-bridge", 4, "accumulator", 4, "basic-storage-housing", 1 } },
}
local S_BYTES, S_PER_TYPE = 2 ^ 50, 4096
cell_data[SINGULARITY] = { tier = "singularity", bytes = S_BYTES, per_type = S_PER_TYPE, types = 1 }
s_item.localised_description = { "item-description.fork-me-singularity-cell", string.format("%.0f", (S_BYTES - S_PER_TYPE) * 8) }

--- Issue #441: AE2's Creative ME Storage Cell (AE2-Unofficial: items/storage/ItemCreativeStorageCell.java): what its partition
--- lists is always there without end, and it takes any amount of it and destroys it (scripts/fork-me-network.lua: `creative`
--- with `void`). No recipe, as in AE2: the map editor and cheat mode give it. Items only (AE2-Unofficial's is an item cell).
local CREATIVE_CELL = "me-creative-storage-cell"
ME.add_item{
	type = "item-with-tags",
	name = CREATIVE_CELL,
	icon = HD_ICON .. "me-1k-storage-cell.png",
	icon_size = 64,
	--- (the 1k cell in violet: no picture of its own; the texture mod could give it AE2-Unofficial's)
	fields = { icons = { { icon = HD_ICON .. "me-1k-storage-cell.png", icon_size = 64, tint = { 1, 0.45, 1, 1 } } } },
	subgroup = "fork-me-special-cells",
	order = "d",
	stack_size = 1,
	recipe = false,
}
cell_data[CREATIVE_CELL] = { tier = "creative", bytes = 0, per_type = 0, types = 63, void = true, creative = true }

--- Issue #442: AE2's Creative Energy Cell (AE2-Unofficial: block/networking/BlockCreativeEnergyCell.java): a network with one
--- never lacks power (scripts/fork-me-network.lua: M.usable). A 1x1 member, no recipe (the map editor and cheat mode give it);
--- the ME Charger's picture in violet (no picture of its own).
local CREATIVE_ENERGY = "me-creative-energy-cell"
local VIOLET = { 1, 0.45, 1, 1 }
ME.add_item{
	name = CREATIVE_ENERGY,
	icon = HD_ICON .. "me-charger.png",
	icon_size = 64,
	fields = { icons = { { icon = HD_ICON .. "me-charger.png", icon_size = 64, tint = VIOLET } } },
	subgroup = "fork-me-network",
	order = "z",
	stack_size = 50,
	place_result = CREATIVE_ENERGY,
	recipe = false,
}
data:extend({ {
	type = "simple-entity-with-force",
	name = CREATIVE_ENERGY,
	icons = { { icon = HD_ICON .. "me-charger.png", icon_size = 64, tint = VIOLET } },
	flags = { "placeable-neutral", "player-creation" },
	minable = { mining_time = 0.2, result = CREATIVE_ENERGY },
	placeable_by = { item = CREATIVE_ENERGY, count = 1 },
	max_health = 200,
	is_military_target = false,
	corpse = "small-remnants",
	collision_box = ME.solid_box(),
	selection_box = { { -0.5, -0.5 }, { 0.5, 0.5 } },
	picture = { filename = HD_ENTITY .. "me-charger.png", priority = "high", width = 64, height = 64, scale = 0.5, tint = VIOLET },
	localised_description = { "entity-description." .. CREATIVE_ENERGY },
} })



--------------------------------------------------------------------------------
--- ME CABLE (placed by the fluix cable item; 16 pictures, one per combination of connected sides:
--- graphics variation 1 + N*1 + E*2 + S*4 + W*8, set by the runtime)
--------------------------------------------------------------------------------

local function block(def)
	local e = {
		type = "simple-entity-with-force",
		name = def.name,
		icon = def.icon,
		icon_size = def.icon_size or 32,
		flags = { "placeable-neutral", "player-creation" },
		minable = { mining_time = def.mining_time or 0.2, result = def.item or def.name },
		placeable_by = { item = def.item or def.name, count = 1 },
		max_health = def.health or 200,
		--- a simple-entity-with-force is a military target by default; ME blocks are passive like chests
		is_military_target = false,
		corpse = "small-remnants",
		--- issue #268: a solid block can be walked between (ME.solid_box); one that is walked over (extra.collision_mask
		--- WALKABLE: the cable, the buses) keeps its box, which only keeps other buildings off its tile
		collision_box = (def.extra and def.extra.collision_mask) and { { -0.35, -0.35 }, { 0.35, 0.35 } } or ME.solid_box(),
		selection_box = { { -0.5, -0.5 }, { 0.5, 0.5 } },
		selection_priority = def.selection_priority or 60,
		localised_description = def.description,
	}
	for k, v in pairs(def.extra or {}) do e[k] = v end
	data:extend({ e })
	return e
end

block{
	name = CABLE, item = "fluix-cable", icon = HD_ICON .. "me-cable.png", icon_size = 64, health = 50, mining_time = 0.1,
	--- Gregtorio#541: base's ground_entity (45), like belts and the underground cable; below the blocks (60), above
	--- ore (resource, 40): at 40 the ore under a cable was selected (tooltip, mining, pipette) instead of the cable
	selection_priority = 45,
	description = { "entity-description.me-cable" },
	extra = {
		pictures = { sheet = {
			filename = HD_ENTITY .. "me-cable.png",
			priority = "extra-high", width = 64, height = 64, scale = 0.5, variation_count = 16, line_length = 16,
		} },
		random_variation_on_create = false,
		render_layer = "lower-object",
		collision_mask = WALKABLE,
		--- the cable and the underground cable replace each other in place, like pipe and underground pipe (vanilla's
		--- group "pipe" on both)
		fast_replaceable_group = "me-cable",
	},
}
data.raw.item["fluix-cable"].place_result = CABLE



--------------------------------------------------------------------------------
--- ME CONTROLLER (2x2 electric energy interface, no GUI; the runtime sets its power use)
--------------------------------------------------------------------------------

data:extend({ {
	type = "electric-energy-interface",
	name = CONTROLLER,
	icon = HD_ICON .. "me-controller.png",
	icon_size = 64,
	flags = { "placeable-neutral", "player-creation" },
	minable = { mining_time = 0.3, result = "me-controller" },
	placeable_by = { item = "me-controller", count = 1 },
	max_health = 500,
	corpse = "small-remnants",
	collision_box = { { -0.8, -0.8 }, { 0.8, 0.8 } },
	selection_box = { { -1, -1 }, { 1, 1 } },
	gui_mode = "none",
	allow_copy_paste = false,
	energy_source = {
		type = "electric",
		usage_priority = "secondary-input",
		buffer_capacity = "100kJ",                    -- (issue #556: the runtime sets it with the draw, N.set_draw)
		input_flow_limit = "1TW",                     -- (issue #556: never the cap of a network; it cannot be set at runtime)
		output_flow_limit = "0W",
	},
	energy_production = "0W",
	energy_usage = "120kW",
	picture = {
		filename = HD_ENTITY .. "me-network-controller.png",
		priority = "high", width = 128, height = 128, scale = 0.5,
	},
	localised_description = { "entity-description.me-network-controller", ME.kw(ME.power_w("member")), ME.kw(ME.power_w("terminal")),
		ME.kw(ME.power_w("level-maintainer")) },                -- (issue #680)
} })
data.raw.item["me-controller"].place_result = CONTROLLER



--------------------------------------------------------------------------------
--- ME DRIVE (the chassis item; cells go into its 10 slots through the script window)
--------------------------------------------------------------------------------

block{
	name = DRIVE, icon = HD_ICON .. "me-drive.png", icon_size = 64, health = 400,
	description = { "entity-description.me-drive", tostring(DRIVE_SLOTS) },
	extra = { picture = {
		filename = HD_ENTITY .. "me-drive.png",
		priority = "extra-high", width = 64, height = 64, scale = 0.5,
	} },
}
data.raw.item["me-drive"].place_result = DRIVE



--------------------------------------------------------------------------------
--- ME CHEST (issue #229, AE2's ME Chest): one cell slot and a terminal of its own that sees that cell only (script window);
--- a container of one slot that inserters fill: the runtime empties it into the cell every tick (input only). On its tile a
--- hidden storage tank with a pipe connection on every side (a fluid cell is filled from it) and a hidden energy interface,
--- its own power buffer: the chest works without a network on power from the grid (scripts/fork-me-network.lua, ME CHEST).
--------------------------------------------------------------------------------

local HIDDEN_FLAGS = { "not-on-map", "not-blueprintable", "not-deconstructable", "not-upgradable", "hide-alt-info",
	"no-copy-paste", "not-in-kill-statistics", "placeable-off-grid" }

data:extend({ {
	type = "container",
	name = CHEST,
	icon = HD_ICON .. "me-chest.png",
	icon_size = 64,
	flags = { "placeable-neutral", "player-creation" },
	minable = { mining_time = 0.2, result = "me-chest" },
	placeable_by = { item = "me-chest", count = 1 },
	max_health = 300,
	corpse = "small-remnants",
	collision_box = ME.solid_box(),                   -- (issue #268)
	selection_box = { { -0.5, -0.5 }, { 0.5, 0.5 } },
	inventory_size = 1,
	inventory_type = "normal",
	picture = { filename = HD_ENTITY .. "me-chest.png", priority = "extra-high", width = 64, height = 64, scale = 0.5 },
	localised_description = { "entity-description.me-chest", ME.kw(CHEST_WATTS) },
}, {
	type = "electric-energy-interface",
	name = CHEST_POWER,
	icon = HD_ICON .. "me-chest.png",
	icon_size = 64,
	flags = HIDDEN_FLAGS,
	hidden = true,
	selectable_in_game = false,
	max_health = 300,
	collision_box = { { -0.35, -0.35 }, { 0.35, 0.35 } },
	collision_mask = { layers = {} },                 -- shares the tile with the chest's container
	gui_mode = "none",
	allow_copy_paste = false,
	energy_source = {
		type = "electric",
		usage_priority = "secondary-input",
		buffer_capacity = ME.energy(CHEST_WATTS * 25, "J"),   -- 25 s on its own (AE2: 500 AE)
		input_flow_limit = ME.energy(CHEST_WATTS * 10),
		output_flow_limit = "0W",
		render_no_network_icon = false,
		render_no_power_icon = false,
	},
	energy_production = "0W",
	energy_usage = ME.energy(CHEST_WATTS),
	localised_name = { "entity-name.me-chest" },
}, {
	type = "storage-tank",
	name = CHEST_FLUID,
	icon = HD_ICON .. "me-chest.png",
	icon_size = 64,
	flags = HIDDEN_FLAGS,
	hidden = true,
	selectable_in_game = false,
	max_health = 300,
	collision_box = { { -0.35, -0.35 }, { 0.35, 0.35 } },
	collision_mask = { layers = {} },
	fluid_box = {
		volume = CHEST_FLUID_VOLUME,
		pipe_connections = {          -- (issue #487: hide_connection_info is a key of each connection since Factorio 2.1)
			{ direction = defines.direction.north, position = { 0, 0 }, hide_connection_info = true },
			{ direction = defines.direction.east, position = { 0, 0 }, hide_connection_info = true },
			{ direction = defines.direction.south, position = { 0, 0 }, hide_connection_info = true },
			{ direction = defines.direction.west, position = { 0, 0 }, hide_connection_info = true },
		},
	},
	window_bounding_box = { { 0, 0 }, { 0, 0 } },
	flow_length_in_ticks = 360,
	pictures = { picture = { filename = "__core__/graphics/empty.png", priority = "extra-high", width = 1, height = 1 } },
	two_direction_only = false,
	circuit_wire_max_distance = 0,
	localised_name = { "entity-name.me-chest" },
} })
data.raw.item["me-chest"].place_result = CHEST

--- Issue #890: the container through which construction robots bring storage cells to an ME Drive or ME Chest and fetch them
--- (scripts/fork-me-cell-requests.lua): on the block's tile while a request is open, the target of an item request proxy.
--- Nothing else reaches it: not selectable, in no blueprint, closed to inserters and loaders. 20 stacks: every slot of a
--- drive asked for and a cell of every slot waiting at the same time.
local HANDOVER_FLAGS = { "no-automated-item-insertion", "no-automated-item-removal", "not-flammable" }
for _, flag in ipairs(HIDDEN_FLAGS) do HANDOVER_FLAGS[#HANDOVER_FLAGS + 1] = flag end
data:extend({ {
	type = "container",
	name = "me-cell-handover",
	icon = HD_ICON .. "me-drive.png",
	icon_size = 64,
	flags = HANDOVER_FLAGS,
	hidden = true,
	hidden_in_factoriopedia = true,
	selectable_in_game = false,
	max_health = 300,
	collision_box = { { -0.35, -0.35 }, { 0.35, 0.35 } },
	collision_mask = { layers = {} },
	inventory_size = 20,
	inventory_type = "normal",
	picture = { filename = "__core__/graphics/empty.png", priority = "extra-high", width = 1, height = 1 },
	localised_name = { "entity-name.me-cell-handover" },
} })



--------------------------------------------------------------------------------
--- ME INTERFACE (container: config rows of items and fluids, the rest is imported; its four fluid sides are hidden
--- storage tanks of prototypes/fluids.lua, runtime: scripts/fork-me-io.lua)
--------------------------------------------------------------------------------

data:extend({ {
	type = "container",
	name = INTERFACE,
	icon = HD_ICON .. "me-interface.png",
	icon_size = 64,
	flags = { "placeable-neutral", "player-creation" },
	minable = { mining_time = 0.2, result = "me-interface" },
	placeable_by = { item = "me-interface", count = 1 },
	max_health = 400,
	corpse = "small-remnants",
	collision_box = ME.solid_box(),                   -- (issue #268)
	selection_box = { { -0.5, -0.5 }, { 0.5, 0.5 } },
	inventory_size = INTERFACE_SLOTS,
	inventory_type = "with_filters_and_bar",
	--- issue #628: it takes circuit wires itself (the condition, the rows from the circuit); the script keeps its contents off the
	--- wire (read_contents, scripts/fork-me-connector.lua), so they never mix with the signals its rows read
	circuit_connector = { WIRED.connector()[1] },
	circuit_wire_max_distance = 9,
	picture = {                                       -- issue #3: with its four pipe sides (tools/gen_ae2_sprites.py --unified)
		filename = HD_ENTITY .. "me-interface-unified.png",
		priority = "extra-high", width = 64, height = 64, scale = 0.5,
	},
	localised_description = { "entity-description.me-network-interface", tostring(INTERFACE_SLOTS) },
} })
data.raw.item["me-interface"].place_result = INTERFACE



--------------------------------------------------------------------------------
--- ME IMPORT BUS / ME EXPORT BUS (rotatable: the arrow points at the entity they work on)
--------------------------------------------------------------------------------

local function four_way(name, hd)
	local out = {}
	for _, dir in pairs({ "north", "east", "south", "west" }) do
		out[dir] = hd and { filename = HD_ENTITY .. name .. "-" .. dir .. ".png", priority = "extra-high", width = 64, height = 64, scale = 0.5 }
			or { filename = ENTITY_PATH .. name .. "-" .. dir .. ".png", priority = "extra-high", width = 32, height = 32 }
	end
	return out
end

--- issue #282: a bus's picture and, as a layer of its own above it, its marker (the plate on the side it faces and its
--- arrows, tools/gen_ae2_sprites.py --bus-markers: the picture's own pixels, so it changes nothing here). The marker sits
--- on the picture's face, BUS_FACE px at its top left; data-final-fixes.lua moves it to the face of the mod-data's bus
--- view, so a graphics mod that replaces the picture keeps the direction (docs/API.md "The bus view").
local BUS_FACE = 58
local function bus_picture(name)
	local out = four_way(name, true)
	for dir, sprite in pairs(out) do
		out[dir] = { layers = { sprite, { filename = HD_ENTITY .. name .. "-" .. dir .. "-marker.png", priority = "extra-high",
			width = BUS_FACE, height = BUS_FACE, scale = 0.5, shift = { BUS_FACE / 2 / 64 - 0.5, BUS_FACE / 2 / 64 - 0.5 } } } }
	end
	return out
end

for _, bus in pairs({
	{ name = IMPORT_BUS, order = "b2" },
	{ name = EXPORT_BUS, order = "b3" },
}) do
	ME.add_item{
		name = bus.name,
		icon = HD_ICON .. bus.name .. ".png",
		icon_size = 64,
		subgroup = "fork-me-buses",
		order = bus.order,
		stack_size = 50,
		place_result = bus.name,
		--- AE2: an annihilation (import) or formation core (export), 2 iron, a piston
		recipe = { energy_required = 2, ingredients = I{ "electronic-circuit", 1, "iron-plate", 2, "fast-inserter", 1 } },
	}
	--- issue #628: a display panel that takes the wires itself, walkable like the cable (issue #129); the simple entity of
	--- 0.5.11 and before under its legacy name (prototypes/wired.lua)
	WIRED.block{
		name = bus.name, icon = HD_ICON .. bus.name .. ".png", icon_size = 64,
		description = { "entity-description." .. bus.name },
		sprites = bus_picture(bus.name), collision_mask = WALKABLE,
	}
	WIRED.legacy(block{
		name = bus.name .. WIRED.LEGACY_SUFFIX, item = bus.name, icon = HD_ICON .. bus.name .. ".png", icon_size = 64,
		description = { "entity-description." .. bus.name },
		extra = { picture = bus_picture(bus.name), render_layer = "lower-object", collision_mask = WALKABLE },
	}, bus.name)
end

--------------------------------------------------------------------------------
--- ME UNDERGROUND CABLE (rotatable pair, exactly like the vanilla underground pipe: above ground an end connects only
--- on the side its direction points to, under ground on the opposite side to the first end within reach that faces
--- it; runtime: scripts/fork-me-network.lua, find_partner)
--------------------------------------------------------------------------------

ME.add_item{
	name = UNDERGROUND,
	icon = HD_ICON .. UNDERGROUND .. ".png",
	icon_size = 64,
	subgroup = "fork-me-network",
	order = "a1",
	stack_size = 50,
	place_result = UNDERGROUND,
	recipe = { energy_required = 1, amount = 2, ingredients = I{ "fluix-cable", 8, "iron-plate", 2 } },   -- (not in AE2)
}
--- The underground cable's picture: the cable's arm on the side it faces (the cable sheet's variation with only that side's bit, so
--- a graphics mod that replaces the cable sheet, the texture mod's AE2 cable, replaces the arm as well) under the tunnel mouth
--- (me-underground-cable-<direction>.png, tools/gen_ae2_sprites.py --underground)
local function underground_pictures()
	local out = four_way(UNDERGROUND, true)
	local BIT = { north = 1, east = 2, south = 4, west = 8 }
	for dir, mouth in pairs(out) do
		out[dir] = { layers = {
			{ filename = HD_ENTITY .. "me-cable.png", priority = "extra-high", width = 64, height = 64, scale = 0.5, x = BIT[dir] * 64 },
			mouth,
		} }
	end
	return out
end

--- A real pipe-to-ground whose fluid box has its own connection category: it never connects to pipes or carries
--- fluid, but the engine pairs the ends exactly like underground pipes (reach, rotation, blocking, dragging) and
--- shows the pairing on hover and while placing. Its connections are the vanilla underground pipe's (the above
--- ground one on the direction side), so the game's underground drag places the pairs at the full reach as for
--- underground pipes (it reads the connections by the vanilla rule; before 0.5.11 they were the other way round and a
--- drag put the ends side by side). The ME graph reads the engine's pairing (fluidbox.get_connections).
data:extend({ {
	type = "pipe-to-ground",
	name = UNDERGROUND,
	icon = HD_ICON .. UNDERGROUND .. ".png",
	icon_size = 64,
	flags = { "placeable-neutral", "player-creation" },
	minable = { mining_time = 0.1, result = UNDERGROUND },
	placeable_by = { item = UNDERGROUND, count = 1 },
	max_health = 80,
	is_military_target = false,
	corpse = "small-remnants",
	--- the vanilla underground pipe's collision box: with a square one (+-0.35 until 0.5.12) the game's preview of a blueprint drew
	--- its underground cables red over underground cables or their ghosts that stand there (the paste built fine); the maintainer's
	--- test of one variant per property in the game found this one
	collision_box = { { -0.29, -0.29 }, { 0.29, 0.2 } },
	selection_box = { { -0.5, -0.5 }, { 0.5, 0.5 } },
	selection_priority = 45,
	collision_mask = WALKABLE,
	fast_replaceable_group = "me-cable",                      -- (with the cable, see there)
	fluid_box = {
		volume = 1,
		max_pipeline_extent = NO_PIPELINE_EXTENT,      -- (issue #623)
		pipe_connections = {
			{ direction = defines.direction.north, position = { 0, 0 }, connection_category = "me-cable", hide_connection_info = true },
			{ connection_type = "underground", direction = defines.direction.south, position = { 0, 0 },
			  max_underground_distance = UNDERGROUND_REACH, connection_category = "me-cable", hide_connection_info = true },
		},
	},
	pictures = underground_pictures(),
	localised_description = { "entity-description." .. UNDERGROUND, tostring(UNDERGROUND_REACH) },
} })
--- The game draws a pipe-to-ground's visualization over it while a pipe, underground or blueprint is held; both are the underground
--- pipe's normal (blue) one, as for a cable (the red preview of blueprints over underground cables was the collision box above; the
--- maintainer's test that found it had this as well)
do
	local vanilla = data.raw["pipe-to-ground"]["pipe-to-ground"]
	local vis = vanilla and vanilla.visualization
	if vis then
		local ug = data.raw["pipe-to-ground"][UNDERGROUND]
		ug.visualization = table.deepcopy(vis)
		ug.disabled_visualization = table.deepcopy(vis)
	end
end

--------------------------------------------------------------------------------
--- ME STORAGE BUS (rotatable: the arrow side faces the chest or cargo wagon whose inventory becomes network
--- storage; AE2's recipe is an interface and two pistons; runtime: scripts/fork-me-storagebus.lua)
--------------------------------------------------------------------------------

ME.add_item{
	name = STORAGE_BUS,
	icon = HD_ICON .. STORAGE_BUS .. ".png",
	icon_size = 64,
	subgroup = "fork-me-buses",
	order = "b4",
	stack_size = 50,
	place_result = STORAGE_BUS,
	recipe = { energy_required = 2, ingredients = I{ "me-interface", 1, "fast-inserter", 2 } },   -- (AE2: an interface, 2 pistons)
}
WIRED.block{                                                  -- (issue #628, as the import and export bus)
	name = STORAGE_BUS, icon = HD_ICON .. STORAGE_BUS .. ".png", icon_size = 64,
	description = { "entity-description." .. STORAGE_BUS },
	sprites = bus_picture(STORAGE_BUS), collision_mask = WALKABLE,
}
WIRED.legacy(block{
	name = STORAGE_BUS .. WIRED.LEGACY_SUFFIX, item = STORAGE_BUS, icon = HD_ICON .. STORAGE_BUS .. ".png", icon_size = 64,
	description = { "entity-description." .. STORAGE_BUS },
	extra = { picture = bus_picture(STORAGE_BUS),
		render_layer = "lower-object", collision_mask = WALKABLE },
}, STORAGE_BUS)

--- Issue #381: the buses' icons (item and entity; the recipes show the item's) carry a badge with their direction: into
--- the network (import), out of it (export), both ways (storage bus), as a layer of its own over the block's icon
--- (tools/gen_ae2_sprites.py --own-icons), so a graphics mod that replaces the block's icon (the texture mod's AE2 cubes,
--- which all look alike) keeps it. The badge's file names are kept stable for that.
for _, bus in pairs({ IMPORT_BUS, EXPORT_BUS, STORAGE_BUS }) do
	local icons = { { icon = HD_ICON .. bus .. ".png", icon_size = 64 }, { icon = HD_ICON .. bus .. "-badge.png", icon_size = 64 } }
	for _, proto in pairs({ data.raw.item[bus], data.raw["display-panel"][bus],
		data.raw["simple-entity-with-force"][bus .. WIRED.LEGACY_SUFFIX] }) do
		proto.icon, proto.icon_size, proto.icons = nil, nil, table.deepcopy(icons)
	end
end

--------------------------------------------------------------------------------
--- ME P2P TUNNELS (me-network issue #629; AE2-Unofficial's P2P Tunnel - Items and - Fluids, parts/p2p/PartP2PItems.java and
--- PartP2PLiquids.java): rotatable 1x1 blocks, walked over like the buses, members of the network (the default 4 kW through
--- the controller). A frequency has one input and any number of outputs of the same kind in the input's network; a pattern
--- provider that an input faces serves the machines and chests its outputs face (runtime: scripts/fork-me-p2p.lua; guide:
--- docs/AE2.md "ME P2P Tunnels"). Recipe: AE2-Unofficial's ME P2P Tunnel (recipes/network/parts/tunnels.recipe: 3 iron,
--- an engineering processor, 3 fluix crystals) with the stand-ins, for both kinds: AE2 attunes an ME P2P tunnel with a chest
--- or a bucket and uses nothing up, so a recipe turns one kind into the other. Pictures: the casing and, as a layer of its own
--- placed by the bus view, the plate on the side it faces and the tunnel's mouth (tools/gen_ae2_sprites.py --p2p-tunnels).
--------------------------------------------------------------------------------

local P2P_TUNNELS = { { name = "me-item-p2p-tunnel", order = "e-p2p-a" }, { name = "me-fluid-p2p-tunnel", order = "e-p2p-b" } }
for i, t in ipairs(P2P_TUNNELS) do
	ME.add_item{
		name = t.name,
		icon = HD_ICON .. t.name .. ".png",
		icon_size = 64,
		subgroup = "fork-me-autocrafting",
		order = t.order,
		stack_size = 50,
		place_result = t.name,
		recipe = { energy_required = 2, ingredients = I{ "iron-plate", 3, "processing-unit", 1, "copper-cable", 3 } },
	}
	block{
		name = t.name, icon = HD_ICON .. t.name .. ".png", icon_size = 64,
		description = { "entity-description." .. t.name },
		extra = { picture = bus_picture(t.name), render_layer = "lower-object", collision_mask = WALKABLE },
	}
	--- attuned from the other kind (AE2: a right click with a chest or a bucket)
	ME.add_recipe{ name = t.name .. "-attune", result = t.name, energy_required = 0.5, ingredients = I{ P2P_TUNNELS[3 - i].name, 1 },
		subgroup = "fork-me-autocrafting", order = t.order .. "-attune", auto_recycle = false }
end

--- Issue #633: what a tunnel that is not an output carries on its own (scripts/fork-me-p2p.lua makes the part on its tile): the
--- item tunnel's chest that inserters drop into, the fluid tunnel's tank whose one pipe connection is the tunnel's front (made
--- in the tunnel's direction, made again when it turns). Not selectable, no collision, not in blueprints; inserters and pipes
--- reach them (probed headless, Factorio 2.1.24).
local P2P_CHEST_SLOTS, P2P_TANK_VOLUME = 4, 1000
local NOTHING = { filename = "__core__/graphics/empty.png", priority = "extra-high", width = 1, height = 1 }
data:extend({ {
	type = "container",
	name = "me-item-p2p-tunnel-buffer",
	icon = HD_ICON .. P2P_TUNNELS[1].name .. ".png",
	icon_size = 64,
	flags = HIDDEN_FLAGS,
	hidden = true,
	hidden_in_factoriopedia = true,
	selectable_in_game = false,
	is_military_target = false,
	max_health = 200,
	collision_box = { { -0.35, -0.35 }, { 0.35, 0.35 } },
	collision_mask = { layers = {} },
	inventory_size = P2P_CHEST_SLOTS,
	picture = NOTHING,
	circuit_wire_max_distance = 0,
	localised_name = { "entity-name." .. P2P_TUNNELS[1].name },
}, {
	type = "storage-tank",
	name = "me-fluid-p2p-tunnel-tank",
	icon = HD_ICON .. P2P_TUNNELS[2].name .. ".png",
	icon_size = 64,
	flags = HIDDEN_FLAGS,
	hidden = true,
	hidden_in_factoriopedia = true,
	selectable_in_game = false,
	is_military_target = false,
	max_health = 200,
	collision_box = { { -0.35, -0.35 }, { 0.35, 0.35 } },
	collision_mask = { layers = {} },
	fluid_box = {
		volume = P2P_TANK_VOLUME,
		pipe_connections = { { direction = defines.direction.north, position = { 0, 0 }, hide_connection_info = true } },
	},
	window_bounding_box = { { 0, 0 }, { 0, 0 } },
	flow_length_in_ticks = 360,
	pictures = { picture = NOTHING },
	two_direction_only = false,
	circuit_wire_max_distance = 0,
	localised_name = { "entity-name." .. P2P_TUNNELS[2].name },
} })

--------------------------------------------------------------------------------
--- ME LOGISTIC STORAGE BUS (me-network issue #506; not in AE2): a 1x1 block that is not rotated; the vanilla logistic
--- network whose area it stands in is storage of the ME network (its storage chests, in one mode also its provider chests;
--- runtime: scripts/fork-me-logistic-storagebus.lua). Issue #518: its picture and icon have two layers
--- (tools/gen_ae2_sprites.py --logistic-storage-bus): the base, the bus casing without a plate or arrows, and the
--- marker, orange corner marks and a storage chest, a layer of its own over it (as the buses' markers, placed by the
--- bus view), so a graphics mod can replace the base and keep the marker (the texture mod: AE2's storage bus, issue
--- #515). The icons add its badge (both ways, in the logistic orange) as the third layer. The file names stay.
--------------------------------------------------------------------------------

local LOGISTIC_STORAGE_BUS = "me-logistic-storage-bus"
ME.add_item{
	name = LOGISTIC_STORAGE_BUS,
	icon = HD_ICON .. LOGISTIC_STORAGE_BUS .. ".png",
	icon_size = 64,
	subgroup = "fork-me-buses",
	order = "b5",
	stack_size = 50,
	place_result = LOGISTIC_STORAGE_BUS,
	recipe = { energy_required = 2, ingredients = I{ STORAGE_BUS, 1, "storage-chest", 1, "advanced-circuit", 2 } },
}
block{
	name = LOGISTIC_STORAGE_BUS, icon = HD_ICON .. LOGISTIC_STORAGE_BUS .. ".png", icon_size = 64,
	description = { "entity-description." .. LOGISTIC_STORAGE_BUS },
	extra = { picture = { layers = {
			{ filename = HD_ENTITY .. LOGISTIC_STORAGE_BUS .. ".png", priority = "extra-high", width = 64, height = 64, scale = 0.5 },
			{ filename = HD_ENTITY .. LOGISTIC_STORAGE_BUS .. "-marker.png", priority = "extra-high", width = BUS_FACE,
			  height = BUS_FACE, scale = 0.5, shift = { BUS_FACE / 2 / 64 - 0.5, BUS_FACE / 2 / 64 - 0.5 } },
		} },
		render_layer = "lower-object", collision_mask = WALKABLE },
}
for _, proto in pairs({ data.raw.item[LOGISTIC_STORAGE_BUS], data.raw["simple-entity-with-force"][LOGISTIC_STORAGE_BUS] }) do
	proto.icon, proto.icon_size = nil, nil
	proto.icons = {
		{ icon = HD_ICON .. LOGISTIC_STORAGE_BUS .. ".png", icon_size = 64 },
		{ icon = HD_ICON .. LOGISTIC_STORAGE_BUS .. "-marker.png", icon_size = 64 },
		{ icon = HD_ICON .. LOGISTIC_STORAGE_BUS .. "-badge.png", icon_size = 64 },
	}
end



--------------------------------------------------------------------------------
--- ME LOGISTIC INTERFACE (me-network issue #531; not in AE2): a solid 1x1 block (4 kW through the controller) with three
--- hidden logistic chests on its tile that the runtime makes (scripts/fork-me-logistic-interface.lua): a passive provider
--- (what the network offers to the robots), a requester (what it asks them for) and a storage chest (the trash they drop).
--- Measured headless (Factorio 2.1.23): robots and construction robots serve such hidden chests, also two on one tile.
--- The chests are copies of the vanilla ones: not selectable, no collision, hidden, not on the map, not minable, not in
--- blueprints; the provider and the requester hold 36 rows of one stack, the storage chest 48 slots like the vanilla one.
--- `REFUSE` is a hidden item that is never delivered: the storage chest is filtered on it while it accepts no trash.
--- Picture and icon: the casing as the base and a marker layer (orange corner marks, the three chests), so a graphics mod
--- can replace the base and keep the marker (tools/gen_ae2_sprites.py --logistic-interface).
--------------------------------------------------------------------------------

local LOGISTIC_INTERFACE = "me-logistic-interface"
local LIF_FACE = 54                     -- the face of the 64 px picture (the marker's square at its top left)
ME.add_item{
	name = LOGISTIC_INTERFACE,
	icon = HD_ICON .. LOGISTIC_INTERFACE .. ".png",
	icon_size = 64,
	subgroup = "fork-me-buses",
	order = "b6",
	stack_size = 50,
	place_result = LOGISTIC_INTERFACE,
	recipe = { energy_required = 2, ingredients = I{ "me-interface", 1, "storage-chest", 1, "passive-provider-chest", 1,
		"advanced-circuit", 2 } },
}
block{
	name = LOGISTIC_INTERFACE, icon = HD_ICON .. LOGISTIC_INTERFACE .. ".png", icon_size = 64, health = 300,
	description = { "entity-description." .. LOGISTIC_INTERFACE, "4" },
	extra = { picture = { layers = {
		{ filename = HD_ENTITY .. LOGISTIC_INTERFACE .. ".png", priority = "extra-high", width = 64, height = 64, scale = 0.5 },
		{ filename = HD_ENTITY .. LOGISTIC_INTERFACE .. "-marker.png", priority = "extra-high", width = LIF_FACE, height = LIF_FACE,
		  scale = 0.5, shift = { LIF_FACE / 2 / 64 - 0.5, LIF_FACE / 2 / 64 - 0.5 } },
	} } },
}
for _, proto in pairs({ data.raw.item[LOGISTIC_INTERFACE], data.raw["simple-entity-with-force"][LOGISTIC_INTERFACE] }) do
	proto.icon, proto.icon_size = nil, nil
	proto.icons = {
		{ icon = HD_ICON .. LOGISTIC_INTERFACE .. ".png", icon_size = 64 },
		{ icon = HD_ICON .. LOGISTIC_INTERFACE .. "-marker.png", icon_size = 64 },
	}
end

local EMPTY_PICTURE = { filename = "__core__/graphics/empty.png", priority = "high", width = 1, height = 1, frame_count = 1 }
--- a hidden copy of the vanilla logistic chest `base`
local function hidden_chest(base, role, size)
	local c = table.deepcopy(data.raw["logistic-container"][base])
	c.name = LOGISTIC_INTERFACE .. "-" .. role
	c.localised_name = { "entity-name." .. LOGISTIC_INTERFACE .. "-" .. role }
	c.localised_description = nil
	c.icon, c.icon_size = nil, nil
	c.icons = data.raw.item[LOGISTIC_INTERFACE].icons
	c.flags = { "not-on-map", "not-blueprintable", "not-deconstructable", "not-upgradable", "no-copy-paste", "hide-alt-info",
		"not-in-kill-statistics", "not-flammable" }
	c.hidden, c.hidden_in_factoriopedia = true, true
	c.selectable_in_game = false
	c.collision_mask = { layers = {} }
	c.minable, c.placeable_by, c.next_upgrade, c.fast_replaceable_group = nil, nil, nil, nil
	c.corpse, c.dying_explosion, c.damaged_trigger_effect = nil, nil, nil
	c.robot_door = { animation = EMPTY_PICTURE }            -- (Factorio 2.1: the chest's picture and door are here)
	c.open_sound, c.close_sound = nil, nil
	c.circuit_connector, c.circuit_wire_max_distance, c.draw_copper_wires, c.draw_circuit_wires = nil, 0, false, false
	c.water_reflection = nil
	c.render_not_in_network_icon = false
	c.inventory_size = size
	c.is_military_target = false
	return c
end
data:extend({
	hidden_chest("passive-provider-chest", "provider", 36),
	hidden_chest("requester-chest", "requester", 36),
	hidden_chest("storage-chest", "storage", 48),
	{ type = "item", name = LOGISTIC_INTERFACE .. "-nothing", icons = data.raw.item[LOGISTIC_INTERFACE].icons, stack_size = 1,
	  hidden = true, hidden_in_factoriopedia = true, subgroup = "fork-me-buses", order = "b6z" },
})

--------------------------------------------------------------------------------
--- ME TERMINAL (a lamp, as it always was: saves hold it by type and name; its GUI is replaced by the terminal GUI)
---
--- Issue #128: it needs no pole, the ME Controller draws its power (`member_power` of the mod-data below, W). A lamp
--- with a void energy source is always "on" and has no power connection. So it can show whether its network works,
--- both pictures of the lamp are empty and the screen is drawn by the script (scripts/fork-me-network.lua, "screens"): a
--- render object that follows the entity (the whole picture, casing included), lit while the network works and dark when it
--- does not, and a light that goes with it. A lamp always draws its `picture_off` and its `picture_on` on top of it when it
--- is lit (the vanilla lamp's `picture_on` is only the glow): a `picture_off` of the casing would cover the script's picture,
--- which lies below it (issue #139: the terminal stayed dark).
--- Issue #258: so that a ghost has a picture, the dark picture is the terminal's `stateless_visualisation`, drawn by the
--- game on the entity and on its ghost (`draw_stateless_visualisations_in_ghost`) in the layer `lower-object`; the script's
--- screen lies one layer above it (`lower-object-above-shadow`) and covers it, both below the character.
--------------------------------------------------------------------------------

local TERMINAL_POWER = ME.power_w("terminal")   -- W drawn through the ME Controller (issue #128; #680: a startup setting)

local terminal = table.deepcopy(data.raw.lamp["small-lamp"])
terminal.name = "me-terminal"
terminal.icon = HD_ICON .. "me-terminal.png"
terminal.icon_size = 64
terminal.minable = { mining_time = 0.2, result = "me-terminal" }
terminal.max_health = 200
terminal.corpse = "small-remnants"
terminal.dying_explosion = nil
terminal.collision_box = { { -0.35, -0.35 }, { 0.35, 0.35 } }
terminal.selection_box = { { -0.5, -0.5 }, { 0.5, 0.5 } }
terminal.energy_source = { type = "void" }
terminal.energy_usage_per_tick = ME.energy(math.max(1, TERMINAL_POWER))
terminal.always_on = true
terminal.collision_mask = WALKABLE         -- issue #129: walkable like the cable (its screen is drawn under the character)
terminal.light = nil
terminal.light_when_colored = nil
terminal.glow_size = 0
terminal.picture_off = util.empty_sprite()
terminal.picture_on = util.empty_sprite()
terminal.stateless_visualisation = { render_layer = "lower-object",
	animation = { filename = HD_ENTITY .. "me-terminal-off.png", priority = "high", width = 64, height = 64, scale = 0.5 } }
terminal.draw_stateless_visualisations_in_ghost = true
terminal.fast_replaceable_group = nil
terminal.next_upgrade = nil
terminal.localised_description = { "entity-description.me-terminal", ME.kw(TERMINAL_POWER) }
data:extend({ terminal })
data.raw.item["me-terminal"].place_result = "me-terminal"

--- the screen the script draws (render objects need sprite prototypes); the light is the game's
data:extend({
	{ type = "sprite", name = "me-terminal-screen-on", filename = HD_ENTITY .. "me-terminal-lit.png",
	  priority = "high", width = 64, height = 64, scale = 0.5 },
	{ type = "sprite", name = "me-terminal-screen-off", filename = HD_ENTITY .. "me-terminal-off.png",
	  priority = "high", width = 64, height = 64, scale = 0.5 },
})

--- The "open GUI" key: opens the ME window of a block (scripts/fork-me-gui.lua; works whether or not the
--- engine opens a window for the entity), or puts the cell in the cursor into a drive
data:extend({ {
	type = "custom-input",
	name = "fork-me-terminal-open",
	key_sequence = "",
	linked_game_control = "open-gui",
	consuming = "none",
} })

--- The confirm key (linked to the game's "confirm-gui", "E" by default): takes the choice of the mod's item picker in
--- (scripts/fork-me-picker.lua, issue #94), as it does for the game's own green buttons
data:extend({ {
	type = "custom-input",
	name = "fork-me-picker-confirm",
	key_sequence = "",
	linked_game_control = "confirm-gui",
	consuming = "none",
} })

--- The search key (linked to the game's "focus-search", Ctrl + F by default): focuses the search field of the ME window in
--- front (the ME Terminal, the ME Interface Terminal: the field tagged by G.search_act, issue #874) and of the mod's item
--- picker (scripts/fork-me-picker.lua, issue #148); the game's own search fields keep it (issue #873: a GUI on top of the
--- ME window, such as the Factoriopedia, keeps the key; picker.takes_search_key)
data:extend({ {
	type = "custom-input",
	name = "fork-me-focus-search",
	key_sequence = "",
	linked_game_control = "focus-search",
	consuming = "none",
} })

--- Issues #953, #954: the Factoriopedia key (linked to the game's "open-factoriopedia", Alt + left click by default) opens the
--- page of the item or fluid of an ME slot, and Escape ("toggle-menu") tells that the Factoriopedia was closed
--- (scripts/fork-me-pedia.lua); the game's own actions go on
data:extend({
	{ type = "custom-input", name = "fork-me-factoriopedia", key_sequence = "", linked_game_control = "open-factoriopedia",
	  consuming = "none", include_selected_prototype = true },
	{ type = "custom-input", name = "fork-me-toggle-menu", key_sequence = "", linked_game_control = "toggle-menu",
	  consuming = "none" },
})

--- Issue #803: the game's "Increase quality" and "Decrease quality" keys (Alt + mouse wheel by default): one step in the
--- quality row of the mod's item picker (scripts/fork-me-picker.lua); the game's own cycling goes on everywhere else
for _, key in ipairs({ { "fork-me-picker-quality-up", "cycle-quality-up" }, { "fork-me-picker-quality-down", "cycle-quality-down" } }) do
	data:extend({ {
		type = "custom-input",
		name = key[1],
		key_sequence = "",
		linked_game_control = key[2],
		consuming = "none",
	} })
end

--- Issue #754: the pipette key (linked to the game's "pipette", Q by default): over a fluid shown in an ME window it holds
--- that fluid for the next click on a slot (scripts/fork-me-gui.lua, the held fluid); the game's own pipette goes on
data:extend({ {
	type = "custom-input",
	name = "fork-me-pipette",
	key_sequence = "",
	linked_game_control = "pipette",
	consuming = "none",
} })

--- Issues #673, #674: the rotate and flip keys (linked to the game's own; R, Shift + R, H, V by default): while a blueprint with ME
--- Cable or another ME block whose direction does not show is held, scripts/fork-me-cableturn.lua turns those blocks around the
--- player to the direction they will land with, so the game does not refuse the paste
for _, key in ipairs({ { "fork-me-cable-rotate", "rotate" }, { "fork-me-cable-reverse-rotate", "reverse-rotate" },
	{ "fork-me-cable-flip-horizontal", "flip-horizontal" }, { "fork-me-cable-flip-vertical", "flip-vertical" } }) do
	data:extend({ {
		type = "custom-input",
		name = key[1],
		key_sequence = "",
		linked_game_control = key[2],
		consuming = "none",
	} })
end

--- Issue #527: the settings paste of the ME Quantum Bridge and the ME Wireless Link (prototypes/paste.lua, KEYS), on the
--- game's copy and paste keys (Shift + right click, Shift + left click by default); the game's own paste goes on
for _, key in pairs(require("prototypes.paste").INPUTS) do
	data:extend({ {
		type = "custom-input",
		name = key.name,
		key_sequence = "",
		linked_game_control = key.control,
		consuming = "none",
	} })
end



--------------------------------------------------------------------------------
--- MOD DATA (read by scripts/fork-me-network.lua and fork-me-io.lua: no duplicated numbers)
--------------------------------------------------------------------------------

--- issue #264: where the script draws a cell's light (and, if a graphics mod gives sprites for it, the cell itself) on the
--- ME Drive and the ME Chest, in px of their 64 px picture (scale 0.5: 64 px a tile) from its top left; docs/API.md "The
--- drive view". These are the places on this mod's own pictures: the bays of tools/gen_ae2_sprites.py (DRIVE_BAY_X,
--- DRIVE_BAY_Y, CHEST_BAY, 32 px) on the face of the 3D style, which covers 54 of the 64 px (issue #218).
local VIEW_FACE = 54 / 64
local function view_px(v) return 2 * VIEW_FACE * v end
local DRIVE_BAYS = {}
for _, y in ipairs({ 4, 9, 14, 19, 24 }) do
	for _, x in ipairs({ 5, 17 }) do DRIVE_BAYS[#DRIVE_BAYS + 1] = { x = view_px(x), y = view_px(y) } end
end
local BAY_LIGHT = { x = view_px(1), y = view_px(1), w = view_px(8), h = view_px(2) }
local DRIVE_VIEW = {
	drive = { bays = DRIVE_BAYS, light = BAY_LIGHT },
	chest = { bays = { { x = view_px(11), y = view_px(22) } }, light = BAY_LIGHT },
}

data:extend({ {
	type = "mod-data",
	name = "fork-me-network",
	data = {
		cells = cell_data,
		legacy_drives = legacy_drives,                        -- (the old drive items: scripts/fork-me-legacy-drives.lua)
		drive_slots = DRIVE_SLOTS,
		names = {
			controller = CONTROLLER, cable = CABLE, drive = DRIVE, interface = INTERFACE,
			import_bus = IMPORT_BUS, export_bus = EXPORT_BUS, terminal = "me-terminal",
			underground = UNDERGROUND, storage_bus = STORAGE_BUS, pattern_terminal = "me-pattern-terminal",
			logistic_storage_bus = LOGISTIC_STORAGE_BUS,                          -- (issue #506: kind "storage-bus")
			p2p_item_tunnel = P2P_TUNNELS[1].name, p2p_fluid_tunnel = P2P_TUNNELS[2].name,   -- (issue #629: kind "p2p-tunnel")
			creative_energy = CREATIVE_ENERGY,                                    -- (issue #442)
			pattern_terminal_ex = "me-pattern-terminal-ex",                     -- (issue #416)
			chest = CHEST, interface_terminal = "me-interface-terminal",          -- (issue #336)
			storage_monitor = "me-storage-monitor", conversion_monitor = "me-conversion-monitor",   -- (issue #353)
			throughput_monitor = "me-throughput-monitor",
		},
		--- issue #229: the ME Chest's hidden parts and what it draws on its own
		chest = { power = CHEST_POWER, fluid = CHEST_FLUID, watts = CHEST_WATTS },
		--- issue #128: the power (W) the ME Controller draws for a block that has no power connection of its own, by kind;
		--- a kind that is not here draws the default (4 kW), a crafting block its own number (mod-data "fork-me-autocraft")
		member_power = { terminal = TERMINAL_POWER },
		member_default = ME.power_w("member"),       -- (issue #680: the power of a member without a number of its own)
		underground_reach = UNDERGROUND_REACH,
		drive_view = DRIVE_VIEW,
		--- issue #278: how a graphics mod shows the ME Controller's state (docs/API.md "The controller view"): an Animation
		--- per state ("off", "on", "conflict") drawn over the controller's picture; this mod's own view is empty (its
		--- picture alone, whatever the state)
		controller_view = {},
		--- issue #282: where a bus's marker (its plate and arrows, a layer of its own) is drawn on its picture: the square of
		--- the 64 px picture that is its face, px from its top left (docs/API.md "The bus view"); this mod's own face
		bus_view = { x = 0, y = 0, size = BUS_FACE },
	},
} })



--------------------------------------------------------------------------------
--- TECHNOLOGIES (standalone: vanilla science; Gregtorio puts them on its tiers through ME_NETWORK.set_technology)
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
--- VOID CELLS (issue #354, AE2-Unofficial's Void ME Storage Cell: appeng/items/storage/ItemVoidStorageCell.java,
--- appeng/me/storage/VoidCellInventory.java): a cell that takes and destroys whatever its filter lets in (partition, fuzzy,
--- inverter in the Cell Workbench) and holds nothing. In the storage engine a cell of no bytes whose spec says `void`: the
--- Overflow Destruction Card's path (cell.void). One for items and one for fluids (a cell here has one kind). Icons: the 1k
--- cells in another colour until the texture mod has AE2's. Standalone recipe: AE2-U's (network/cells/storage.recipe: 2 quartz
--- glass, 3 redstone, an ender pearl, 3 iron) with the stand-ins; the fluid one the fluid cell housing's 3 copper instead of the
--- iron. Gregtorio gives them GTNH's.
--------------------------------------------------------------------------------

local VOID_CELLS = {
	{ "me-void-storage-cell", "item", "me-1k-storage-cell", MAX_TYPES,
		{ "plastic-bar", 2, "copper-cable", 3, "electronic-circuit", 1, "iron-plate", 3 } },
	{ "me-void-fluid-storage-cell", "fluid", "me-1k-fluid-storage-cell", 18,
		{ "plastic-bar", 2, "copper-cable", 3, "electronic-circuit", 1, "copper-plate", 3 } },
}
for i, v in ipairs(VOID_CELLS) do
	local ing = {}
	for j = 1, #v[5], 2 do ing[#ing + 1] = { type = "item", name = v[5][j], amount = v[5][j + 1] } end
	local item = ME.add_item{
		type = "item-with-tags",
		name = v[1],
		icon = HD_ICON .. v[3] .. ".png",
		icon_size = 64,
		subgroup = "fork-me-special-cells",
		order = "b" .. i,
		stack_size = 1,
		recipe = { energy_required = 5, auto_recycle = false, ingredients = ing },
	}
	item.icons = { { icon = HD_ICON .. v[3] .. ".png", icon_size = 64, tint = { 0.55, 0.3, 0.75 } } }   -- (add_item takes one icon)
	item.localised_description = { "item-description.fork-me-void-cell", tostring(v[4]) }
	cell_data[v[1]] = { tier = "void", kind = v[2] == "fluid" and "fluid" or nil, bytes = 0, per_type = 0, types = v[4],
		void = true }
end
--------------------------------------------------------------------------------
--- PRESERVATION CELL (issue #854, Space Age only: nothing spoils without it). An item cell of the kind "preserve": it takes the
--- items that spoil and nothing else (normal cells take none of them). A stack goes in with its freshness: its whole fresh items
--- count, what is left over is kept in ticks per key in the cell (tags `fork_me_cell.fresh`), and every item comes out fresh
--- (scripts/fork-me-network.lua, M.insert_spoiling). One tier, the size of a 16k cell, at the price of a Gleba material and
--- its own technology (no energy cost: a cell draws nothing here, the drive does). The 16k cell's picture in green until it has
--- one of its own.
--------------------------------------------------------------------------------
if mods["space-age"] then
	local PRESERVE = "me-preservation-storage-cell"
	local p_item = ME.add_item{
		type = "item-with-tags",
		name = PRESERVE,
		icon = HD_ICON .. "me-16k-storage-cell.png",
		icon_size = 64,
		subgroup = "fork-me-special-cells",
		order = "c",
		stack_size = 1,
		recipe = { energy_required = 10, auto_recycle = false, ingredients = I{ "me-16k-storage-component", 1,
			"basic-storage-housing", 1, "carbon-fiber", 10, "processing-unit", 4 } },
	}
	p_item.icons = { { icon = HD_ICON .. "me-16k-storage-cell.png", icon_size = 64, tint = { 0.45, 0.9, 0.5 } } }
	local bytes, per_type = 16 * 1024, 16 * 8
	cell_data[PRESERVE] = { tier = "preserve", kind = "preserve", bytes = bytes, per_type = per_type, types = MAX_TYPES }
	p_item.localised_description = { "item-description.fork-me-preservation-cell", tostring(bytes), tostring(MAX_TYPES),
		tostring((bytes - per_type) * 8) }
	ME.add_technology{ name = "me-preservation-storage", prerequisites = { "me-network", "carbon-fiber" },
		unit = { count = 500, time = 60, ingredients = { { "automation-science-pack", 1 }, { "logistic-science-pack", 1 },
			{ "chemical-science-pack", 1 }, { "space-science-pack", 1 }, { "agricultural-science-pack", 1 } } },
		recipes = { PRESERVE } }
	--- (no picture of its own yet: the ME Network technology's)
	data.raw.technology["me-preservation-storage"].icon = ME.technology_path .. "me-network.png"
end

ME.crafting_block_tech = ME.crafting_block_tech or {}
ME.crafting_block_tech["me-void-storage-cell"] = "me-network"
ME.crafting_block_tech["me-void-fluid-storage-cell"] = "me-fluid-storage"

--------------------------------------------------------------------------------
--- MONITORS (issue #353, AE2-Unofficial's ME Storage, Conversion and Throughput Monitor, appeng/parts/reporting/): 1x1 blocks
--- like the ME Interface Terminal (power through the controller, walkable, the dark and the lit picture as graphics variations
--- 1 and 2); the resource's icon and amount are drawn on them by scripts/fork-me-monitor.lua. Standalone recipes (AE2: an
--- illuminated panel and a level emitter; the conversion monitor adds a formation and an annihilation core, here an ME
--- Interface; the throughput monitor a level emitter more); Gregtorio gives them GTNH's.
--------------------------------------------------------------------------------

local MONITOR_POWER = ME.power_w("monitor")   -- W drawn through the ME Controller (issue #680: a startup setting)
local MONITOR_RECIPES = {
	["me-storage-monitor"] = { "me-terminal", 1, "advanced-circuit", 1 },
	["me-conversion-monitor"] = { "me-storage-monitor", 1, "me-interface", 1 },
	["me-throughput-monitor"] = { "me-storage-monitor", 1, "advanced-circuit", 1 },
}
for i, name in ipairs({ "me-storage-monitor", "me-conversion-monitor", "me-throughput-monitor" }) do
	local r = MONITOR_RECIPES[name]
	ME.add_item{ name = name, icon = HD_ICON .. name .. ".png", icon_size = 64, subgroup = "fork-me-terminals", order = "c" .. i,
		stack_size = 50, place_result = name,
		recipe = { energy_required = 2, ingredients = { { type = "item", name = r[1], amount = r[2] }, { type = "item", name = r[3], amount = r[4] } } } }
	data:extend({ {
		type = "simple-entity-with-force",
		name = name,
		icon = HD_ICON .. name .. ".png",
		icon_size = 64,
		flags = { "placeable-neutral", "player-creation" },
		minable = { mining_time = 0.2, result = name },
		placeable_by = { item = name, count = 1 },
		max_health = 200,
		is_military_target = false,
		corpse = "small-remnants",
		collision_box = { { -0.35, -0.35 }, { 0.35, 0.35 } },
		selection_box = { { -0.5, -0.5 }, { 0.5, 0.5 } },
		selection_priority = 60,
		collision_mask = WALKABLE,
		render_layer = "lower-object",
		random_variation_on_create = false,
		pictures = {
			{ filename = ME.hd_entity_path .. name .. ".png", priority = "high", width = 64, height = 64, x = 0, scale = 0.5 },
			{ filename = ME.hd_entity_path .. name .. ".png", priority = "high", width = 64, height = 64, x = 64, scale = 0.5 },
		},
		localised_description = { "entity-description." .. name, ME.kw(MONITOR_POWER) },
	} })
	data.raw["mod-data"]["fork-me-network"].data.member_power[name:gsub("^me%-", "")] = MONITOR_POWER
end
--- (a mod that replaces the recipe list of `me-network`, as Gregtorio does, has not heard of them: data-final-fixes.lua puts their
--- recipes back on the technology, unless a technology of that mod unlocks them, as for the pattern terminal of issue #130)
ME.crafting_block_tech = ME.crafting_block_tech or {}
for _, name in ipairs({ "me-storage-monitor", "me-conversion-monitor", "me-throughput-monitor" }) do
	ME.crafting_block_tech[name] = "me-network"
end

--------------------------------------------------------------------------------
--- ME IO PORT (issue #386, AE2's ME IO Port, AE2-Unofficial's name): a 1x1 block of the network with a cell slot in and
--- one out (a script inventory, scripts/fork-me-ioport.lua). In the mode "empty" it moves everything of the cell in
--- into the network, in the mode "fill" what the network has and the cell takes (its partition) into it; a cell that is
--- done goes into the out slot. Speed cards as on the buses. AE2's recipe: 3 glass, 2 fluix crystals, an ME Drive,
--- 2 iron, an engineering processor; here fluix cables for the crystals, an advanced circuit, and no glass: its stand-in,
--- the plastic bar, is made in no game of Gregtorio Continued, whose compat file gives the block its GT recipe later.
--------------------------------------------------------------------------------

local IO_PORT, IO_PORT_POWER = "me-io-port", ME.power_w("io-port")   -- W drawn through the ME Controller (issue #680)
ME.add_item{ name = IO_PORT, icon = HD_ICON .. "me-io-port.png", icon_size = 64, subgroup = "fork-me-drives", order = "c",
	stack_size = 10, place_result = IO_PORT,
	recipe = { energy_required = 5, ingredients = I{ "me-drive", 1, "fluix-cable", 2, "iron-plate", 2, "advanced-circuit", 1 } } }
data:extend({ {
	type = "simple-entity-with-force",
	name = IO_PORT,
	icon = HD_ICON .. "me-io-port.png",
	icon_size = 64,
	flags = { "placeable-neutral", "player-creation" },
	minable = { mining_time = 0.2, result = IO_PORT },
	placeable_by = { item = IO_PORT, count = 1 },
	max_health = 300,
	is_military_target = false,
	corpse = "small-remnants",
	collision_box = ME.solid_box(),                   -- (issue #268)
	selection_box = { { -0.5, -0.5 }, { 0.5, 0.5 } },
	picture = { filename = HD_ENTITY .. "me-io-port.png", priority = "high", width = 64, height = 64, scale = 0.5 },
	localised_description = { "entity-description.me-io-port", ME.kw(IO_PORT_POWER) },
} })
data.raw["mod-data"]["fork-me-network"].data.names.io_port = IO_PORT
data.raw["mod-data"]["fork-me-network"].data.names.logistic_interface = LOGISTIC_INTERFACE   -- (issue #531)
data.raw["mod-data"]["fork-me-network"].data.member_power["io-port"] = IO_PORT_POWER
ME.crafting_block_tech[IO_PORT] = "me-network"

--------------------------------------------------------------------------------
--- ME QUANTUM BRIDGE (issue #385, AE2's Quantum Network Bridge: eight quantum rings around a quantum link chamber; one 3x3
--- block here): two bridges with the same frequency (set in the window, scripts/fork-me-qbridge.lua) join their networks
--- into one, at any distance and across surfaces (planets, space platforms, factory floors). Balanced by its cost and by
--- its power: each end draws QBRIDGE_WATTS from the power grid at its place (an electric energy interface, like the ME
--- Chest's power), and the link holds only while both ends have power. AE2's recipes: a ring is 4 iron, 2 logic processors,
--- an engineering processor, an energy cell and a dense cable; the chamber 4 quartz glass and 4 fluix pearls. Here eight
--- rings and a chamber in the stand-ins (no glass: its stand-in, the plastic bar, is made in no game of Gregtorio Continued,
--- whose compat file gives the block its GT recipe), unlocked late (utility science).
--------------------------------------------------------------------------------

local QBRIDGE, QBRIDGE_WATTS = "me-quantum-bridge", ME.power_w("quantum-bridge")   -- (issue #680: a startup setting)
ME.add_item{ name = QBRIDGE, icon = HD_ICON .. "me-quantum-bridge.png", icon_size = 64, subgroup = "fork-me-network", order = "e",
	stack_size = 10, place_result = QBRIDGE,
	recipe = { energy_required = 30, ingredients = I{ "iron-plate", 32, "electronic-circuit", 20, "processing-unit", 8,
		"battery", 8, "fluix-cable", 32 } } }
data:extend({ {
	type = "electric-energy-interface",
	name = QBRIDGE,
	icon = HD_ICON .. "me-quantum-bridge.png",
	icon_size = 64,
	flags = { "placeable-neutral", "player-creation" },
	minable = { mining_time = 1, result = QBRIDGE },
	placeable_by = { item = QBRIDGE, count = 1 },
	max_health = 800,
	is_military_target = false,
	corpse = "medium-remnants",
	collision_box = { { -1.4, -1.4 }, { 1.4, 1.4 } },
	selection_box = { { -1.5, -1.5 }, { 1.5, 1.5 } },
	gui_mode = "none",
	energy_source = {
		type = "electric",
		usage_priority = "secondary-input",
		buffer_capacity = ME.energy(QBRIDGE_WATTS * 2, "J"),     -- (two seconds of its drain)
		input_flow_limit = ME.energy(QBRIDGE_WATTS * 2),
		output_flow_limit = "0W",
	},
	energy_production = "0W",
	energy_usage = ME.energy(QBRIDGE_WATTS),
	picture = { filename = HD_ENTITY .. "me-quantum-bridge.png", priority = "high", width = 192, height = 192, scale = 0.5 },
	localised_description = { "entity-description.me-quantum-bridge", ME.kw(QBRIDGE_WATTS / 1000) },   -- (MW)
} })
data.raw["mod-data"]["fork-me-network"].data.names.quantum_bridge = QBRIDGE
data.raw["mod-data"]["fork-me-network"].data.quantum_bridge = { watts = QBRIDGE_WATTS }
ME.add_technology{ name = "me-quantum-bridge", prerequisites = { "me-storage-256k", "utility-science-pack" },
	unit = ME.unit(5, 1500), recipes = { QBRIDGE } }

--------------------------------------------------------------------------------
--- ME WIRELESS LINK (issue #384, option 2; AE2 Stuff's Wireless Connector): a 1x1 block; two with the same frequency join their
--- networks into one, on the same surface and within WLINK.range tiles (scripts/fork-me-qbridge.lua, the bridge's pairing).
--- Each end draws WLINK.base W from the power grid at its place, and WLINK.per_chunk W more for every started 32 tiles
--- between the two while they are a pair (at the range: 16 chunks, 810 kW each). Recipe in the stand-ins (AE2 Stuff is not
--- AE2: a wireless receiver is a radar, as for the access point), unlocked with ME Wireless Link after ME Wireless.
--------------------------------------------------------------------------------

local WLINK_NAME, WLINK = "me-wireless-link", { base = ME.power_w("wireless-link"), per_chunk = ME.power_w("wireless-link-per-32-tiles"),
	range = 512 }                                         -- (issue #680: the power from startup settings)
ME.add_item{ name = WLINK_NAME, icon = HD_ICON .. "me-wireless-link.png", icon_size = 64, subgroup = "fork-me-network", order = "f",
	stack_size = 50, place_result = WLINK_NAME,
	recipe = { energy_required = 5, ingredients = I{ "radar", 1, "advanced-circuit", 2, "fluix-cable", 4, "iron-plate", 4 } } }
data:extend({ {
	type = "electric-energy-interface",
	name = WLINK_NAME,
	icon = HD_ICON .. "me-wireless-link.png",
	icon_size = 64,
	flags = { "placeable-neutral", "player-creation" },
	minable = { mining_time = 0.2, result = WLINK_NAME },
	placeable_by = { item = WLINK_NAME, count = 1 },
	max_health = 200,
	is_military_target = false,
	corpse = "small-remnants",
	collision_box = ME.solid_box(),
	selection_box = { { -0.5, -0.5 }, { 0.5, 0.5 } },
	gui_mode = "none",
	energy_source = {
		type = "electric",
		usage_priority = "secondary-input",
		buffer_capacity = ME.energy(WLINK.base * 2, "J"),           -- (two seconds of its drain; the runtime sets it with the drain)
		input_flow_limit = ME.energy(WLINK.base + WLINK.per_chunk * (WLINK.range / 32) * 2),
		output_flow_limit = "0W",
	},
	energy_production = "0W",
	energy_usage = ME.energy(WLINK.base),
	picture = { filename = HD_ENTITY .. "me-wireless-link.png", priority = "high", width = 64, height = 64, scale = 0.5 },
	localised_description = { "entity-description.me-wireless-link", tostring(WLINK.range), ME.kw(WLINK.base), ME.kw(WLINK.per_chunk) },
} })
data.raw["mod-data"]["fork-me-network"].data.names.wireless_link = WLINK_NAME
data.raw["mod-data"]["fork-me-network"].data.wireless_link = WLINK
ME.add_technology{ name = "me-wireless-link", prerequisites = { "me-wireless" }, unit = ME.unit(3, 400), recipes = { WLINK_NAME } }

--- the cable, the controller, the drive, interface, terminal, buses and the cells up to 16k; the monitors (issue #353); the
--- ME IO Port (issue #386)
ME.add_technology{ name = "me-network", prerequisites = { "advanced-circuit", "lamp", "fast-inserter" }, unit = ME.unit(2, 300), recipes = {
	"fluix-cable", "me-controller", "me-chest", "me-drive", "me-interface", "me-terminal", "basic-storage-housing",
	"me-storage-monitor", "me-conversion-monitor", "me-throughput-monitor", IO_PORT,
	"me-void-storage-cell",
	"me-1k-storage-component", "me-4k-storage-component", "me-16k-storage-component",
	"me-1k-storage-cell", "me-4k-storage-cell", "me-16k-storage-cell", IMPORT_BUS, EXPORT_BUS, UNDERGROUND, STORAGE_BUS,
	LOGISTIC_STORAGE_BUS,                                                                      -- (issue #506)
	LOGISTIC_INTERFACE,                                                                        -- (issue #531)
} }

ME.add_technology{ name = "me-storage-64k", prerequisites = { "me-network", "processing-unit" }, unit = ME.unit(3, 400),
	recipes = { "me-64k-storage-component", "me-64k-storage-cell" } }

ME.add_technology{ name = "me-storage-256k", prerequisites = { "me-storage-64k", "production-science-pack" },
	unit = ME.unit(4, 600), recipes = { "me-256k-storage-component", "me-256k-storage-cell" } }

--- issue #414: the cells of AE2-Unofficial above 256k, one technology per tier, and the Singularity cell
ME.add_technology{ name = "me-storage-1024k", prerequisites = { "me-storage-256k", "utility-science-pack" },
	unit = ME.unit(5, 800), recipes = { "me-1024k-storage-component", "me-1024k-storage-cell" } }
ME.add_technology{ name = "me-storage-4096k", prerequisites = { "me-storage-1024k" },
	unit = ME.unit(5, 1200), recipes = { "me-4096k-storage-component", "me-4096k-storage-cell" } }
ME.add_technology{ name = "me-storage-16384k", prerequisites = { "me-storage-4096k" },
	unit = ME.unit(5, 1600), recipes = { "me-16384k-storage-component", "me-16384k-storage-cell" } }
ME.add_technology{ name = "me-storage-singularity", prerequisites = { "me-storage-16384k", "me-quantum-bridge",
	"electric-energy-accumulators" },                                             -- (issue #594: the cell takes accumulators)
	unit = ME.unit(5, 2500), recipes = { SINGULARITY } }

--- issue #699: pictures of the game's pipe visualization for scripts/fork-me-highlight.lua (a hovered network): the pipe's single
--- piece for a cable without neighbours, the pipe-to-ground's for the underground cable
do
	local list = { { type = "sprite", name = "fork-me-cable-visualization-single",
		filename = "__base__/graphics/entity/pipe/visualization.png", priority = "extra-high", x = 0, size = 64, scale = 0.5,
		flags = { "icon" } } }
	for dir, x in pairs({ north = 64, east = 128, south = 192, west = 256 }) do
		list[#list + 1] = { type = "sprite", name = "fork-me-underground-visualization-" .. dir,
			filename = "__base__/graphics/entity/pipe-to-ground/visualization.png", priority = "extra-high", x = x, size = 64,
			scale = 0.5, flags = { "icon" } }
	end
	data:extend(list)
end
