--------------------------------------------------------------------------------
--- ME NETWORK: ME PATTERN TERMINAL (issue #130; the encoding window that was the Patterns tab of the ME Terminal, issue #80)
---   A block of its own (GTNH's AE2 has "ME Pattern Terminal" too; the plain terminal has no pattern function there). It is a
---   member of the network like the ME Terminal: it takes its power through the controller (#128) and can be walked over (#129).
---   * The window: the pattern editor (crafting mode: a recipe; processing mode: up to 9 inputs and 6 outputs, "fill from a
---     recipe"), the block's two slots, **Encode**, **Load pattern** and **Clear pattern**, and the player's inventory pane.
---   * The two slots are the block's inventory (a script inventory in `storage.fork_me_pterm[unit].inv`, like the card slots of
---     the buses): a **blank pattern slot** that takes only blank patterns, and an **output slot** that holds one encoded
---     pattern. Encode follows GTNH (appeng/helpers/PatternEncodingHelper.java): it takes one blank from the blank slot, else
---     one from the network, and nothing happens when there is none; the encoded pattern lands in the output slot (shift + click
---     on Encode: straight into the player's inventory); an encoded pattern lying in the output slot is encoded again in place,
---     without a blank. Clicking the empty blank slot with an empty hand fetches blank patterns from the network. The hand and
---     the inventory are not searched for blanks.
---   * Load pattern and Clear pattern work on the encoded pattern in the hand, else on the one in the output slot (a cleared
---     one becomes a blank pattern in the blank slot).
---   * Issue #585, bulk clearing, each after a confirmation that names the count: **Clear patterns in inventory** (every encoded
---     pattern in the player's main inventory becomes a blank, stacked with the blanks there) and **Clear unused network
---     patterns** (every encoded pattern stored in the network that no pattern provider of it holds or waits for, a broken one
---     always, becomes a blank in the network: fork-me-autocraft.lua `clear_network_patterns`).
---   * What lies in the slots stays when the window closes, is saved, comes out when the block is mined (into the mined buffer)
---     and is spilled when it is destroyed or vanishes; blueprints, copies and clones start with empty slots.
---   * Issue #416: the ME Pattern Terminal Ex (AE2-Unofficial's PartPatternTerminalEx) is the same block for processing patterns
---     only, with 32 inputs and 8 outputs or (its switch) 8 inputs and 32 outputs, in one grid each (AE2-U: two pages). The
---     player has an editor of each kind (`pat` and `patx`), so a plain terminal never cuts a big pattern's rows.
--- The pattern data and the encoding itself are in scripts/fork-me-patterns.lua (`encode_slots`).
--- State: storage.fork_me_pterm[unit] = { entity, inv, where }; storage.fork_me_pterm_ui[player_index] = { pat = editor, shown }
--- (the editor is the player's, kept while the window is closed).
--- Every function here is called by the runtime test through the remote interface `gregtorio-me-pattern-terminal`.
--------------------------------------------------------------------------------

local N = require("scripts.fork-me-network")
local G = require("scripts.fork-me-gui")
local P = require("scripts.fork-me-patterns")
local AC = require("scripts.fork-me-autocraft")
local picker = require("scripts.fork-me-picker")

local M = {}

local NAME, NAME_EX = "me-pattern-terminal", "me-pattern-terminal-ex"
local NAMES = { [NAME] = true, [NAME_EX] = true }
local function is_ex(entity) return entity ~= nil and entity.valid and entity.name == NAME_EX end
local BLANK_SLOT, OUTPUT_SLOT = 1, 2
local COLUMNS = 10
local WIDTH = 40 * COLUMNS + 12

--- Issue #210: the window of a wireless terminal in pattern mode has an access point as its entity: no block, no slots; Encode
--- takes the blank from the network and puts the pattern into the player's inventory, Load and Clear work on the hand.
local function wireless(entity) return entity ~= nil and entity.valid and N.kind_of(entity.name) == "access-point" end

local function records()
	storage.fork_me_pterm = storage.fork_me_pterm or {}
	return storage.fork_me_pterm
end

local function ui()
	storage.fork_me_pterm_ui = storage.fork_me_pterm_ui or {}
	return storage.fork_me_pterm_ui
end

--------------------------------------------------------------------------------
--- the block's record and its two slots
--------------------------------------------------------------------------------

--- where the slots' items go when nobody takes them: the block's position (kept: a block can vanish without an event)
local function remember_place(rec)
	local e = rec.entity
	if e and e.valid then rec.where = { surface = e.surface.index, x = e.position.x, y = e.position.y } end
end

--- the record of a pattern terminal (made when it is first asked for), or nil for any other entity
local function rec_of(entity)
	if not (entity and entity.valid and NAMES[entity.name]) then return nil end
	local unit = entity.unit_number
	local rec = records()[unit]
	if not rec then
		rec = { entity = entity }
		records()[unit] = rec
	end
	if not (rec.inv and rec.inv.valid) then rec.inv = game.create_inventory(2, { "entity-name." .. entity.name }) end
	rec.entity = entity
	remember_place(rec)
	return rec
end
M.rec_of = rec_of

--- the slots as an inventory (slot 1: blank patterns, slot 2: the encoded pattern)
function M.inventory(entity)
	local rec = rec_of(entity)
	return rec and rec.inv or nil
end

--- the working network of a block, or nil and the reason ("no-network", "no-controller", "conflict", "no-power")
local function network(entity)
	local net = N.network_of(entity)
	if not net then return nil, "no-network" end
	local ok, why = N.usable(net)
	if not ok then return nil, why end
	return net
end
M.network = network

--- the blank patterns in the slot and in the network
function M.blanks(entity)
	local rec = rec_of(entity)
	local slot = rec and rec.inv[BLANK_SLOT]
	local own = (slot and slot.valid_for_read and slot.name == P.BLANK) and slot.count or 0
	local net = network(entity)
	return own, net and N.count(net, P.BLANK, "normal") or 0
end

--- every stack in the slots into `target` (a LuaInventory or the mined buffer); what does not fit onto the ground
local function give_all(rec, target)
	local e = rec.entity
	local surface, pos
	if e and e.valid then surface, pos = e.surface, e.position
	elseif rec.where then surface, pos = game.get_surface(rec.where.surface), { rec.where.x, rec.where.y } end
	for slot = 1, #rec.inv do
		local stack = rec.inv[slot]
		if stack.valid_for_read then
			local got = target and target.valid and target.insert(stack) or 0
			if got >= stack.count then
				stack.clear()
			else
				if got > 0 then stack.count = stack.count - got end
				if surface then
					surface.spill_item_stack{ position = pos, stack = stack, allow_belts = false }
					stack.clear()
				end
			end
		end
	end
end

--- The block is mined (`buffer`: the event's mined buffer) or destroyed (nil: its slots are spilled where it stood): the
--- record and its inventory go. Called before the entity is gone.
function M.on_removed(entity, buffer)
	if not (entity and entity.valid and NAMES[entity.name]) then return end
	local rec = records()[entity.unit_number]
	if not rec then return end
	if rec.inv and rec.inv.valid then
		give_all(rec, buffer)
		rec.inv.destroy()
	end
	records()[entity.unit_number] = nil
end

--- a member that vanished without an event (the network's sweep): its slots are spilled where it stood
N.vanish_hooks[#N.vanish_hooks + 1] = function(unit)
	local rec = storage.fork_me_pterm and storage.fork_me_pterm[unit]
	if not rec then return end
	if rec.inv and rec.inv.valid then
		give_all(rec, nil)
		rec.inv.destroy()
	end
	storage.fork_me_pterm[unit] = nil
end

--- built, revived or cloned: a record with empty slots (a blueprint or a clone never carries the slots' contents)
function M.on_built(entity)
	rec_of(entity)
end

--------------------------------------------------------------------------------
--- the editor (a plain table: mode "crafting" or "processing", the recipe, its quality (issue #352: nil for normal), the
--- input and output rows)
--------------------------------------------------------------------------------

local function new_editor()
	return { mode = "crafting", recipe = nil, quality = nil, inputs = {}, outputs = {} }
end
M.new_editor = new_editor
--- issue #416: the editor of the Pattern Terminal Ex: processing only, `ex` "inputs" (32 inputs, 8 outputs) or "outputs"
local function new_editor_ex()
	return { mode = "processing", ex = "inputs", recipe = nil, quality = nil, inputs = {}, outputs = {} }
end
M.new_editor_ex = new_editor_ex

--- the rows an editor has: the plain terminal's 9 and 6, the Ex's 32 and 8 or 8 and 32 (issue #416)
local function limits(ed)
	if ed.ex == "outputs" then return P.EX_FEW, P.EX_MANY end
	if ed.ex then return P.EX_MANY, P.EX_FEW end
	return P.MAX_INPUTS, P.MAX_OUTPUTS
end
M.limits = limits

--- The pattern the editor describes, or nil and the reason ("no-recipe", "not-researched", "invalid", ...)
function M.pattern_of(force, ed)
	if ed.mode == "crafting" then return P.crafting(force, ed.recipe, ed.quality, ed.all) end
	local inputs, outputs = {}, {}
	local max_in, max_out = limits(ed)
	for i = 1, max_in do local r = ed.inputs[i] if r and r.key then inputs[#inputs + 1] = r end end
	for i = 1, max_out do local r = ed.outputs[i] if r and r.key then outputs[#outputs + 1] = r end end
	local recipe = ed.recipe and force.recipes[ed.recipe] and force.recipes[ed.recipe].enabled and ed.recipe or nil
	return P.processing(inputs, outputs, recipe, recipe and ed.quality or nil, ed.all)
end

--- Issue #896: the "All qualities" checkbox of the editor (`ed.all`, nil: off). The recipe then has no quality of its own: it
--- goes back to normal, and so do the rows of a processing pattern that were in the recipe's quality.
function M.set_editor_all(ed, on)
	ed.all = on and script.feature_flags.quality and true or nil
	local q = ed.all and ed.quality
	if not q then return end
	ed.quality = nil
	for _, rows in pairs({ ed.inputs, ed.outputs }) do
		for _, r in pairs(rows) do
			if r.key and not P.is_fluid(r.key) then
				local name, own = N.parse_key(r.key)
				if own == q then r.key = N.key_of(name, "normal") end
			end
		end
	end
end

--- The recipe chooser: in crafting mode the pattern's recipe, in processing mode it fills the rows from the
--- recipe. Issue #352: `quality` (nil: normal), a quality the force has unlocked; `recipe` may also be the chooser's value
--- { name, quality }. Issue #896: a pattern for all qualities takes the recipe in normal, whatever quality was chosen.
--- Returns true, or nil and the reason ("not-researched", "quality-locked", "too-many-rows").
function M.set_editor_recipe(force, ed, recipe, quality)
	if type(recipe) == "table" then recipe, quality = recipe.name, recipe.quality end
	if recipe == nil then ed.recipe, ed.quality = nil, nil return true end
	local r = force.recipes[recipe]
	if not (r and r.enabled and prototypes.recipe[recipe]) then return nil, "not-researched" end
	if type(quality) == "table" then quality = quality.name end
	quality = quality ~= "normal" and not ed.all and quality or nil
	if quality and not (P.valid_quality(quality) and force.is_quality_unlocked(quality)) then return nil, "quality-locked" end
	ed.recipe, ed.quality = recipe, quality
	if ed.mode == "processing" then
		local inputs, outputs = P.recipe_rows(recipe, quality)
		local max_in, max_out = limits(ed)
		if ed.ex and #outputs > max_out and #outputs <= P.EX_MANY and #inputs <= P.EX_FEW then ed.ex = "outputs" end   -- (#416)
		max_in, max_out = limits(ed)
		if #inputs > max_in or #outputs > max_out then return nil, "too-many-rows" end
		ed.inputs, ed.outputs = inputs, outputs
	end
	return true
end

--- a row of the processing editor: `which` "inputs" or "outputs", `key` (nil clears the row), `amount` (nil keeps it)
function M.set_editor_row(ed, which, index, key, amount)
	local rows = ed[which]
	local max_in, max_out = limits(ed)
	local max = which == "inputs" and max_in or max_out
	if not rows or index < 1 or index > max then return false end
	if key == false then rows[index] = nil return true end
	local row = rows[index] or { amount = 1 }
	if key ~= nil then
		if not P.valid_key(key) then return false end
		row.key = key
		--- a row the recipe does not have: the rows are no longer that recipe's, and the button shows none (P.normalize); the
		--- quality stays known, for the rows "All qualities" sets back to normal (M.set_editor_all)
		if ed.mode == "processing" and ed.recipe and not P.recipe_has(ed.recipe, which, key) then ed.recipe = nil end
	end
	if amount ~= nil then row.amount = math.max(0, tonumber(amount) or 0) end
	rows[index] = row.key and row or nil
	return true
end

--- Issue #753 (AE2-Unofficial's pattern terminal has x2 and /2 for a processing pattern): the amounts of the processing
--- editor times `factor`, or divided by it (`divide`); every row of the inputs and outputs together, as there, or the
--- outputs alone (`outputs_only`: a machine with productivity gives more for the same inputs). Nothing changes unless every
--- row can take it. Returns the new amounts { inputs = { [index] = amount }, outputs = ... }, or nil and the reason:
---   "scale-crafting"       not a processing editor (a crafting pattern's amounts are its recipe's);
---   "scale-empty"          no row with an amount;
---   "scale-too-large"      a row would pass P.MAX_AMOUNT (what a pattern row holds);
---   "scale-not-divisible"  an item row does not divide into whole items, or a fluid row not into an amount of at most six
---                          digits (100 / 3): a pattern never gets a rounded amount.
--- A row without an item or with the amount 0 is left as it is.
function M.scaled(ed, factor, divide, outputs_only)
	if ed.mode ~= "processing" then return nil, "scale-crafting" end
	factor = math.floor(tonumber(factor) or 0)
	if factor < 2 then return nil, "scale-empty" end
	local out, any = { inputs = {}, outputs = {} }, false
	local max_in, max_out = limits(ed)
	for _, which in ipairs(outputs_only and { "outputs" } or { "inputs", "outputs" }) do
		for i = 1, which == "inputs" and max_in or max_out do
			local row = ed[which][i]
			local amount = row and row.key and tonumber(row.amount) or 0
			if amount > 0 then
				any = true
				local n
				if divide then
					n = amount / factor
					if P.is_fluid(row.key) then
						if tonumber(string.format("%.6g", n)) ~= n then return nil, "scale-not-divisible" end
					elseif n ~= math.floor(n) or n < 1 then
						return nil, "scale-not-divisible"
					end
				else
					n = amount * factor
					if n > P.MAX_AMOUNT then return nil, "scale-too-large" end
					if P.is_fluid(row.key) then n = P.clean_amount(n) end
				end
				out[which][i] = n
			end
		end
	end
	if not any then return nil, "scale-empty" end
	return out
end

--- M.scaled written into the editor. Returns true, or nil and the reason.
function M.scale_editor(ed, factor, divide, outputs_only)
	local new, why = M.scaled(ed, factor, divide, outputs_only)
	if not new then return nil, why end
	for which, rows in pairs(new) do
		for i, n in pairs(rows) do ed[which][i].amount = n end
	end
	return true
end

--- the encoded pattern a player can load or clear: the one in the hand, else the one in the output slot
local function source_stack(rec, cursor)
	if P.is_encoded(cursor) then return cursor, "hand" end
	local out = rec and rec.inv[OUTPUT_SLOT]
	if P.is_encoded(out) then return out, "output" end
	return nil
end

--- "Load pattern": the encoded pattern in the hand (else in the output slot) into the editor. Returns true and where it
--- came from ("hand" or "output"), or nil and a reason.
function M.load_pattern(entity, cursor, ed)
	local stack, where = source_stack(rec_of(entity), cursor)
	local raw = stack and P.read(stack)
	local def = raw and P.normalize(raw)
	if not def then return nil, "no-pattern-in-hand" end
	if ed.ex then                                     -- (issue #416: the Ex takes processing patterns, in the mode that fits)
		if def.kind ~= "processing" then return nil, "ex-processing-only" end
		ed.ex = (#def.outputs > P.EX_FEW and #def.inputs <= P.EX_FEW) and "outputs" or "inputs"
	else
		ed.mode = def.kind
	end
	ed.recipe, ed.quality = def.recipe, def.quality
	ed.all = def.all_qualities and script.feature_flags.quality and true or nil          -- (issue #896)
	ed.inputs, ed.outputs = {}, {}
	local max_in, max_out = limits(ed)
	for i, r in ipairs(def.inputs) do if i <= max_in then ed.inputs[i] = { key = r.key, amount = r.amount } end end
	for i, r in ipairs(def.outputs) do if i <= max_out then ed.outputs[i] = { key = r.key, amount = r.amount } end end
	return true, where
end

--------------------------------------------------------------------------------
--- Encode, Clear and the clicks on the slots
--------------------------------------------------------------------------------

--- The Encode button: the editor's pattern into the output slot (P.encode_slots: the blank from the blank slot, else the
--- network; an encoded pattern in the output slot is encoded again in place). `back` (shift + click): a LuaInventory the
--- encoded pattern goes into at once (it stays in the slot when it does not fit). Needs a working network. Returns "output"
--- or "inventory", or nil and the reason.
function M.encode(entity, force, ed, back)
	local rec = rec_of(entity)
	if not rec and wireless(entity) then return M.encode_wireless(entity, force, ed, back) end
	if not rec then return nil, "no-network" end
	local net, why = network(entity)
	if not net then return nil, why end
	local def, dwhy = M.pattern_of(force, ed)
	if not def then return nil, dwhy end
	local where, ewhy = P.encode_slots(rec.inv[BLANK_SLOT], rec.inv[OUTPUT_SLOT], net, def)
	if not where then return nil, ewhy end
	local out = rec.inv[OUTPUT_SLOT]
	if back and back.valid and back.insert(out) >= 1 then
		out.clear()
		return "inventory"
	end
	return "output"
end

--- Issue #210: Encode without a block (a wireless terminal): the blank from the network, the pattern into `back` (the player's
--- inventory), refused before anything moves when there is no room. Returns "inventory", or nil and the reason.
function M.encode_wireless(entity, force, ed, back)
	if not (back and back.valid) then return nil, "no-inventory" end
	local net, why = network(entity)
	if not net then return nil, why end
	local def, dwhy = M.pattern_of(force, ed)
	if not def then return nil, dwhy end
	if not back.can_insert{ name = P.ENCODED, count = 1 } then return nil, "inventory-full" end
	local tmp = game.create_inventory(2)
	local where, ewhy = P.encode_slots(tmp[BLANK_SLOT], tmp[OUTPUT_SLOT], net, def)
	if where and tmp[OUTPUT_SLOT].valid_for_read then
		if back.insert(tmp[OUTPUT_SLOT]) >= 1 then tmp[OUTPUT_SLOT].clear() end
		if tmp[OUTPUT_SLOT].valid_for_read then N.insert_stack_by_hand(net, tmp[OUTPUT_SLOT]) end   -- (no room after all: into the network)
	end
	for i = 1, 2 do
		if tmp[i].valid_for_read then N.insert_stack_by_hand(net, tmp[i]) end
	end
	tmp.destroy()
	if not where then return nil, ewhy end
	return "inventory"
end

--- Encode a pattern given as data onto the two slots of `inv` (a 2-slot inventory of a test, standing for the block: its first
--- slot holds a blank, the encoded pattern lands in its second slot); `net`: where a blank comes from when the slot has none.
function M.encode_def(inv, net, def)
	return P.encode_slots(inv[BLANK_SLOT], inv[OUTPUT_SLOT], net, def)
end

--- "Clear pattern": the encoded pattern in the hand (else in the output slot) becomes a blank pattern; one from the output
--- slot goes into the blank slot, or into `back` (G.give_back: the player, an inventory, nil for the ground) when that holds
--- something else or is full (`far`, issue #950: `back` is out of reach in remote view, nothing moves then). Returns true and
--- where it was, or nil and a reason.
function M.clear(entity, cursor, back, far)
	local rec = rec_of(entity)
	local stack, where = source_stack(rec, cursor)
	if not stack then return nil, "no-pattern-in-hand" end
	if where == "hand" then
		P.clear(stack)
		return true, "hand"
	end
	local blank = rec.inv[BLANK_SLOT]
	local fits = blank.valid_for_read and blank.name == P.BLANK and blank.quality.name == "normal"
		and blank.count < blank.prototype.stack_size
	if far and blank.valid_for_read and not fits then return nil, "too-far" end
	stack.clear()
	if not blank.valid_for_read then
		blank.set_stack{ name = P.BLANK, count = 1 }
	elseif fits then
		blank.count = blank.count + 1
	else
		local tmp = game.create_inventory(1)
		tmp[1].set_stack{ name = P.BLANK, count = 1 }
		G.give_back(back, tmp[1], entity)
		tmp.destroy()
	end
	return true, "output"
end

local function is_blank(stack)
	return stack ~= nil and stack.valid_for_read and stack.name == P.BLANK and stack.quality.name == "normal"
end

--- Issue #585: the encoded patterns in `inv` (the player's main inventory)
function M.inventory_count(inv)
	if not (inv and inv.valid) then return 0 end
	local n = 0
	for i = 1, #inv do
		if P.is_encoded(inv[i]) then n = n + inv[i].count end
	end
	return n
end

--- Issue #585, "Clear patterns in inventory": every encoded pattern in `inv` becomes a blank pattern, stacked with the blanks
--- there (AE2-Unofficial clears one stack at a time: shift + right click on an encoded pattern, ItemEncodedPattern
--- `clearPattern`). Each one frees its slot, so the blanks fit; should they not (slot filters), the rest go to `back`
--- (G.give_back: the player, else the ground at `entity`). Returns the number cleared.
function M.clear_inventory(inv, back, entity)
	if not (inv and inv.valid) then return 0 end
	local n = 0
	for i = 1, #inv do
		local stack = inv[i]
		if P.is_encoded(stack) then
			n = n + stack.count
			stack.clear()
		end
	end
	if n == 0 then return 0 end
	local put = inv.insert{ name = P.BLANK, count = n }
	if put < n then
		local tmp = game.create_inventory(1)
		tmp[1].set_stack{ name = P.BLANK, count = n - put }
		G.give_back(back, tmp[1], entity)
		tmp.destroy()
	end
	return n
end

--- Issue #585: what a bulk clear button would clear for a window of `entity` ("inventory": the player's main inventory `inv`,
--- "network": the unused encoded patterns of its network), or nil and a reason
function M.bulk_count(entity, what, inv)
	if what == "inventory" then
		if not (inv and inv.valid) then return nil, "no-inventory" end
		return M.inventory_count(inv)
	end
	local net, why = network(entity)
	if not net then return nil, why end
	local _, total = AC.unused_network_patterns(net)
	return total
end

--- Issue #585: a confirmed bulk clear: returns the number cleared and the number left (a full network), or nil and a reason
function M.bulk_clear(entity, what, inv, back)
	if what == "inventory" then
		if not (inv and inv.valid) then return nil, "no-inventory" end
		return M.clear_inventory(inv, back, entity), 0
	end
	local net, why = network(entity)
	if not net then return nil, why end
	return AC.clear_network_patterns(net, back, entity)
end

--- A click on slot `slot` of the window (the window's `click`; the tests call it too), for the player's `cursor` (LuaItemStack)
--- and main inventory `inventory`. Nothing moves when a reason is returned.
---   blank slot: with blank patterns in the cursor they go in (merging); with an empty cursor a filled slot is taken into the
---     cursor (shift: into the inventory), an empty slot fetches blank patterns from the network (up to a stack).
---   output slot: an encoded pattern in the cursor goes in (swapping with the one there); with an empty cursor the pattern is
---     taken into the cursor (shift: into the inventory).
function M.click(entity, slot, cursor, inventory, shift)
	local rec = rec_of(entity)
	if not rec then return "no-target" end
	local stack = rec.inv[slot]
	if not stack then return "no-target" end
	local holding = cursor and cursor.valid_for_read
	if slot == BLANK_SLOT then
		if holding then
			if not is_blank(cursor) then return "not-a-blank" end
			if stack.valid_for_read and stack.count >= stack.prototype.stack_size then return "slot-full" end
			stack.transfer_stack(cursor)
			return nil
		end
		if stack.valid_for_read then
			if shift then
				if not (inventory and inventory.valid) then return "no-inventory" end
				local got = inventory.insert(stack)
				if got < 1 then return "inventory-full" end
				if got >= stack.count then stack.clear() else stack.count = stack.count - got end
				return nil, "out"
			end
			if not (cursor and cursor.transfer_stack(stack)) then return "inventory-full" end
			return nil
		end
		local net, why = network(entity)
		if not net then return why end
		if N.count(net, P.BLANK, "normal") < 1 then return "no-blank" end
		N.extract_to(net, stack, P.BLANK, prototypes.item[P.BLANK].stack_size)
		return nil
	elseif slot == OUTPUT_SLOT then
		if holding then
			if not P.is_encoded(cursor) then return "not-encoded" end
			if stack.valid_for_read then stack.swap_stack(cursor) else stack.transfer_stack(cursor) end
			return nil
		end
		if not stack.valid_for_read then return nil end
		if shift then
			if not (inventory and inventory.valid) then return "no-inventory" end
			if inventory.insert(stack) < 1 then return "inventory-full" end
			stack.clear()
			return nil, "out"
		end
		if not (cursor and cursor.transfer_stack(stack)) then return "inventory-full" end
		return nil
	end
	return "no-target"
end

--- Shift + click on stack `stack` of the player's inventory in the window: blank patterns go into the blank slot, an encoded
--- pattern into the output slot (when it is empty). Returns the reason when nothing goes in.
function M.shift_in(entity, stack, inventory)
	local rec = rec_of(entity)
	if not rec then return "no-target" end
	if is_blank(stack) then
		local slot = rec.inv[BLANK_SLOT]
		if slot.valid_for_read and slot.count >= slot.prototype.stack_size then return "slot-full" end
		slot.transfer_stack(stack)
		return nil
	elseif P.is_encoded(stack) then
		local out = rec.inv[OUTPUT_SLOT]
		if out.valid_for_read then return "output-full" end
		out.transfer_stack(stack)
		return nil
	end
	return "not-a-pattern-slot"
end

--------------------------------------------------------------------------------
--- the window
--------------------------------------------------------------------------------

local function report(player, why)
	if why and why ~= "empty" then
		player.create_local_flying_text{ text = G.net_message(G.reason(player, why)), create_at_cursor = true }
	end
end

local function editor_rows(parent, ed, which, max)
	local t = parent.add{ type = "table", column_count = 6 }
	t.style.horizontal_spacing = 4
	for i = 1, max do
		local row = ed[which][i]
		G.key_button(t, row and row.key, G.act("pat_row", { which = which, index = i }), { "fork-me-gui.key-slot-tooltip" })
		--- (issue #261: a fluid amount of a pattern from before, 14.400000035762787, shows as 14.4; typing changes the row)
		local shown = row and P.clean_amount(row.amount) or 0
		local f = G.number_field(t, shown, G.act("pat_amount", { which = which, index = i }), 60)
		f.enabled = row ~= nil
	end
end

--- issue #753: the buttons that scale the amounts of the processing editor
local SCALE_BUTTONS = {
	{ id = "m2", factor = 2, caption = "×2" }, { id = "m3", factor = 3, caption = "×3" }, { id = "m4", factor = 4, caption = "×4" },
	{ id = "d2", factor = 2, divide = true, caption = "÷2" }, { id = "d3", factor = 3, divide = true, caption = "÷3" },
	{ id = "d4", factor = 4, divide = true, caption = "÷4" },
}
M.SCALE_BUTTONS = SCALE_BUTTONS

--- Each scale button is on when the rows can take it (M.scaled, inputs and outputs together); its tooltip says what it does
--- and, when it is off, why. Called at every refresh: typing an amount does not rebuild the box.
local function refresh_scale(frame, ed)
	local row = G.find(frame, "fork_me_pat_scale")
	if not row then return end
	for _, b in ipairs(SCALE_BUTTONS) do
		local el = row["fork_me_pat_scale_" .. b.id]
		if el then
			local ok, why = M.scaled(ed, b.factor, b.divide, false)
			--- (the outputs alone may still take it: the click decides; the button is off only when neither can)
			local ok_out = ok or M.scaled(ed, b.factor, b.divide, true)
			el.enabled = ok_out ~= nil
			local tip = { b.divide and "fork-me-pattern-terminal.scale-divide-tooltip" or "fork-me-pattern-terminal.scale-multiply-tooltip", b.factor }
			el.tooltip = ok and tip or { "", tip, "\n", { "fork-me-net.error-" .. why, G.fmt(P.MAX_AMOUNT) } }
		end
	end
end
M.refresh_scale = refresh_scale

local function build_pattern_box(box, player, ed)
	local mode = G.row(box)
	if ed.ex then                                     -- (issue #416: the Ex's two layouts, processing patterns only)
		mode.add{ type = "switch", switch_state = ed.ex == "outputs" and "right" or "left",
			left_label_caption = { "fork-me-pattern-terminal.ex-inputs" }, right_label_caption = { "fork-me-pattern-terminal.ex-outputs" },
			left_label_tooltip = { "fork-me-pattern-terminal.ex-tooltip" }, right_label_tooltip = { "fork-me-pattern-terminal.ex-tooltip" },
			tags = G.act("pat_exmode") }
	else
		mode.add{ type = "switch", switch_state = ed.mode == "processing" and "right" or "left",
			left_label_caption = { "fork-me-pattern.kind-crafting" }, left_label_tooltip = { "fork-me-gui.patterns-crafting-tooltip" },
			right_label_caption = { "fork-me-pattern.kind-processing" }, right_label_tooltip = { "fork-me-gui.patterns-processing-tooltip" },
			tags = G.act("pat_mode") }
	end
	local row = G.row(box)
	row.add{ type = "label", caption = { ed.mode == "crafting" and "fork-me-gui.patterns-recipe" or "fork-me-gui.patterns-from-recipe" } }
	--- (issue #352: the recipe with its quality)
	row.add{ type = "choose-elem-button", elem_type = "recipe-with-quality", style = "slot_button",
		["recipe-with-quality"] = ed.recipe and { name = ed.recipe, quality = ed.quality or "normal" } or nil,
		elem_filters = { { filter = "hidden", invert = true } }, tags = G.act("pat_recipe"),
		tooltip = ed.all and { "fork-me-pattern-terminal.all-recipe-tooltip" } or nil }
	if script.feature_flags.quality then                                       -- (issue #896)
		row.add{ type = "checkbox", name = "fork_me_pat_all", state = ed.all == true, caption = { "fork-me-pattern-terminal.all-qualities" },
			tooltip = { "fork-me-pattern-terminal.all-qualities-tooltip" }, tags = G.act("pat_all") }
	end
	if ed.mode == "crafting" then
		local def = ed.recipe and P.crafting(player.force, ed.recipe, ed.quality)
		if not def then
			G.label(box, { "fork-me-gui.patterns-choose-recipe" }, WIDTH)
			return
		end
		local t = box.add{ type = "table", column_count = COLUMNS, style = "filter_slot_table" }
		for _, r in ipairs(def.inputs) do G.slot(t, r.key, r.amount) end
		t.add{ type = "label", caption = "  =>  " }
		for _, r in ipairs(def.outputs) do G.slot(t, r.key, r.amount) end
		return
	end
	local max_in, max_out = limits(ed)
	--- issue #753: x2, x3, x4 and /2, /3, /4 for the amounts (M.refresh switches off what the rows cannot take)
	local scale = G.row(box, "fork_me_pat_scale")
	scale.add{ type = "label", caption = { "fork-me-pattern-terminal.scale" }, tooltip = { "fork-me-pattern-terminal.scale-tooltip" } }
	for _, b in ipairs(SCALE_BUTTONS) do
		local el = scale.add{ type = "button", name = "fork_me_pat_scale_" .. b.id, caption = b.caption,
			tags = G.act("pat_scale", { factor = b.factor, divide = b.divide }) }
		el.style.minimal_width = 40
		el.style.maximal_width = 40
		el.style.padding = 0
	end
	G.heading(box, { "fork-me-gui.patterns-inputs" })
	editor_rows(box, ed, "inputs", max_in)
	G.heading(box, { "fork-me-gui.patterns-outputs" })
	editor_rows(box, ed, "outputs", max_out)
end

--- the editor of a player for the block `entity` (issue #416: the Ex has its own), made when it has none
local function editor_for(u, entity)
	if is_ex(entity) then
		u.patx = u.patx or new_editor_ex()
		return u.patx
	end
	u.pat = u.pat or new_editor()
	return u.pat
end

local function open(player, entity)
	if not (entity and entity.valid and (NAMES[entity.name] or wireless(entity))) then return end
	local remote_view = wireless(entity)
	if not remote_view then rec_of(entity) end
	local _, content = G.open_window(player, "pattern-terminal", { is_ex(entity) and "fork-me-pattern-terminal.title-ex"
		or "fork-me-pattern-terminal.title" }, { unit = entity.unit_number })
	local u = ui()[player.index]
	if not u then
		u = {}
		ui()[player.index] = u
	end
	editor_for(u, entity)
	u.shown = nil
	u.confirm, u.cshown = nil, nil                    -- (issue #585)
	G.label(content, "", WIDTH, nil, "fork_me_net_line")
	if remote_view and G.wireless_mode_button then G.wireless_mode_button(content, entity, "terminal") end   -- (issue #210)
	G.label(content, { remote_view and "fork-me-wireless.patterns-help" or "fork-me-gui.patterns-help" }, WIDTH)
	--- issue #469: the pattern box scrolls, so the slots, Encode, Load, Clear and the status line below it stay on the screen
	--- (the Ex's 32 rows run off a 1080p screen); the rest of the window takes about 380 GUI pixels
	local scroll = content.add{ type = "scroll-pane", name = "fork_me_pat_scroll", horizontal_scroll_policy = "never" }
	scroll.style.maximal_height = G.fit_height(player, 380, nil, 160)
	scroll.add{ type = "flow", name = "fork_me_pat_box", direction = "vertical" }
	content.add{ type = "line" }
	local row = G.row(content)
	if not remote_view then
		--- issue #550: the blank and the output slot are one element of the block's two slots (the rule per slot is M.click's:
		--- blank patterns into the first, nothing into the second)
		local col = row.add{ type = "flow", direction = "vertical" }
		col.add{ type = "label", caption = { "fork-me-pattern-terminal.slots" }, tooltip = { "fork-me-pattern-terminal.slots-tooltip" } }
		col.add{ type = "flow", name = "fork_me_pt_slots", direction = "horizontal" }
	end
	local mid = row.add{ type = "flow", direction = "vertical" }
	mid.add{ type = "button", name = "fork_me_pat_encode", caption = { "fork-me-gui.patterns-encode" }, style = "confirm_button",
		tooltip = { remote_view and "fork-me-wireless.encode-tooltip" or "fork-me-gui.patterns-encode-tooltip" }, tags = G.act("pat_encode") }
	row.add{ type = "empty-widget" }.style.horizontally_stretchable = true
	local buttons = row.add{ type = "flow", direction = "vertical" }
	buttons.add{ type = "button", caption = { "fork-me-gui.patterns-load" }, tooltip = { "fork-me-gui.patterns-load-tooltip" },
		tags = G.act("pat_load") }
	buttons.add{ type = "button", caption = { "fork-me-gui.patterns-clear" }, tooltip = { "fork-me-gui.patterns-clear-tooltip" },
		tags = G.act("pat_clear") }
	--- issue #585: the bulk clears, and the row that asks to confirm one
	local bulk = G.row(content)
	bulk.add{ type = "button", caption = { "fork-me-pattern-terminal.clear-inventory" },
		tooltip = { "fork-me-pattern-terminal.clear-inventory-tooltip" }, tags = G.act("pat_bulk", { what = "inventory" }) }
	bulk.add{ type = "button", caption = { "fork-me-pattern-terminal.clear-network" },
		tooltip = { "fork-me-pattern-terminal.clear-network-tooltip" }, tags = G.act("pat_bulk", { what = "network" }) }
	G.row(content, "fork_me_pat_confirm")
	G.label(content, "", WIDTH, nil, "fork_me_pat_status")
	M.refresh(player)
end
M.open = open

function M.refresh(player, frame)
	frame = frame or G.window_of(player)
	local u = ui()[player.index]
	if not (frame and u) then return false end
	local entity = G.entity_of(player, frame)
	local rec = entity and rec_of(entity)
	if not (rec or wireless(entity)) then return false end
	local net_line, box = G.find(frame, "fork_me_net_line"), G.find(frame, "fork_me_pat_box")
	if not (net_line and box) then return false end                           -- built by another version
	local net, why = network(entity)
	net_line.caption = net and { "fork-me-net.status-ok" } or { "fork-me-net.status-" .. why }
	local ed = editor_for(u, entity)
	--- the box is rebuilt when the mode, the recipe or a row's item changes (not the amounts: their fields keep the focus)
	local sig = { ed.mode, tostring(ed.ex), tostring(ed.recipe), tostring(ed.quality), tostring(ed.all) }
	local max_in, max_out = limits(ed)
	for i = 1, max_in do sig[#sig + 1] = ed.inputs[i] and ed.inputs[i].key or "-" end
	for i = 1, max_out do sig[#sig + 1] = ed.outputs[i] and ed.outputs[i].key or "-" end
	sig = table.concat(sig, ",")
	if u.shown ~= sig then
		u.shown = sig
		box.clear()
		build_pattern_box(box, player, ed)
	end
	refresh_scale(frame, ed)                                                  -- (issue #753)
	local out = rec and rec.inv[OUTPUT_SLOT]
	if rec then
		G.block_slots(frame, "fork_me_pt_slots", rec.inv, 1, #rec.inv, function() return { "fork-me-pattern-terminal.slots-tooltip" } end)
	end
	local own, in_net = M.blanks(entity)
	G.find(frame, "fork_me_pat_status").caption = { "", { "fork-me-pattern-terminal.blanks", own, in_net },
		P.is_encoded(out) and { "fork-me-pattern-terminal.in-output" } or "",
		P.is_encoded(player.cursor_stack) and { "fork-me-gui.patterns-in-hand" } or "" }
	local def = M.pattern_of(player.force, ed)
	G.find(frame, "fork_me_pat_encode").enabled = net ~= nil and def ~= nil
		and (P.is_encoded(out) or own > 0 or in_net > 0)
	--- issue #585: the question of a bulk clear (rebuilt when it changes)
	local row = G.find(frame, "fork_me_pat_confirm")
	local csig = u.confirm and (u.confirm.what .. "/" .. u.confirm.count) or ""
	if row and u.cshown ~= csig then
		u.cshown = csig
		row.clear()
		if u.confirm then
			row.add{ type = "label", caption = { "fork-me-pattern-terminal.confirm-" .. u.confirm.what, u.confirm.count } }
			row.add{ type = "button", caption = { "fork-me-pattern-terminal.confirm" }, style = "red_confirm_button",
				tags = G.act("pat_bulk_ok") }
			row.add{ type = "button", caption = { "fork-me-pattern-terminal.cancel" }, style = "back_button",
				tags = G.act("pat_bulk_cancel") }
		end
	end
	return true
end

--- the inventory pane: shift + click sends blank patterns to the blank slot and an encoded pattern to the output slot
G.window("pattern-terminal", { open = open, refresh = function(player, frame) return M.refresh(player, frame) end,
	entities = { NAME, NAME_EX }, hint = { "fork-me-pattern-terminal.store-help" },
	shift = function(entity, stack, inventory) return M.shift_in(entity, stack, inventory) end,
	click = function(entity, slot, cursor, inventory, shift) return M.click(entity, slot, cursor, inventory, shift) end,
	message = G.net_message })

--------------------------------------------------------------------------------
--- actions (the elements' tags carry them: scripts/fork-me-gui.lua dispatch)
--------------------------------------------------------------------------------

local function ui_of(player) return ui()[player.index] end

local function window_entity(player)
	local frame = G.window_of(player)
	return frame and G.entity_of(player, frame)
end

--- the editor of the window a player has open (issue #416: the Ex's or the plain one's), and the player's ui
local function editor_of(player)
	local u = ui_of(player)
	if not u then return nil end
	return editor_for(u, window_entity(player)), u
end

G.on("pat_exmode", function(event, player, el)
	if event.name ~= defines.events.on_gui_switch_state_changed then return end
	local ed = editor_of(player)
	if not (ed and ed.ex) then return end
	ed.ex = el.switch_state == "right" and "outputs" or "inputs"
	M.refresh(player)
end)

G.on("pat_mode", function(event, player, el)
	if event.name ~= defines.events.on_gui_switch_state_changed then return end
	local ed = editor_of(player)
	if not ed or ed.ex then return end
	ed.mode = el.switch_state == "right" and "processing" or "crafting"
	M.refresh(player)
end)

G.on("pat_recipe", function(event, player, el)
	if event.name ~= defines.events.on_gui_elem_changed then return end
	local ed, u = editor_of(player)
	if not ed then return end
	local ok, why = M.set_editor_recipe(player.force, ed, el.elem_value)
	if not ok then
		el.elem_value = ed.recipe and { name = ed.recipe, quality = ed.quality or "normal" } or nil
		report(player, why)
	end
	u.shown = nil
	M.refresh(player)
end)

--- issue #896: one pattern for every quality
G.on("pat_all", function(event, player, el)
	if event.name ~= defines.events.on_gui_checked_state_changed then return end
	local ed = editor_of(player)
	if not ed then return end
	M.set_editor_all(ed, el.state)
	M.refresh(player)
end)

--- issue #70: a click on a row's button opens the picker (items and fluids; issue #352: items with their quality), right
--- click empties the row
G.on("pat_row", function(event, player, el)
	if event.name ~= defines.events.on_gui_click then return end
	local ed = editor_of(player)
	if not ed then return end
	local which, index = el.tags.which, el.tags.index
	local row = ed[which][index]
	if event.button == defines.mouse_button_type.right then
		if row then M.set_editor_row(ed, which, index, false) M.refresh(player) end
		return
	end
	--- (issue #754: an item in the cursor, its ghost or the held fluid sets the row, as in every config slot; else the picker)
	picker.pick(player, { callback = "pat_row", data = { which = which, index = index }, kinds = { item = true, fluid = true },
		preset = picker.preset_of(row and row.key), quality = true })
end)

--- (a key a pattern cannot name, an item with tags, empties the row, with the message, as before)
picker.on_confirm("pat_row", function(player, data, choice)
	local ed = editor_of(player)
	if not ed then return end
	local key = picker.key_of(choice, true)
	if key and not P.valid_key(key) then key = nil end
	if not key then report(player, "not-a-pattern-row") end
	M.set_editor_row(ed, data.which, data.index, key or false)
	M.refresh(player)
end)

G.on("pat_amount", function(event, player, el)
	if event.name ~= defines.events.on_gui_text_changed and event.name ~= defines.events.on_gui_confirmed then return end
	local ed = editor_of(player)
	if not ed then return end
	local n, confirmed = G.field_number(event, player, el, { decimal = true })   -- (issue #844: nil sets nothing)
	if n then M.set_editor_row(ed, el.tags.which, el.tags.index, nil, n) end
	if confirmed then
		local row = ed[el.tags.which] and ed[el.tags.which][el.tags.index]
		G.show_number(el, row and P.clean_amount(row.amount) or 0)
	end
end)

--- issue #753: a scale button; shift + click scales the outputs alone
G.on("pat_scale", function(event, player, el)
	if event.name ~= defines.events.on_gui_click then return end
	local ed, u = editor_of(player)
	if not ed then return end
	local ok, why = M.scale_editor(ed, el.tags.factor, el.tags.divide == true, event.shift == true)
	if ok then
		u.shown = nil                                   -- (the amount fields are rebuilt with the new numbers)
	else
		player.create_local_flying_text{ text = { "fork-me-net.error-" .. why, G.fmt(P.MAX_AMOUNT) }, create_at_cursor = true }
	end
	G.refresh_one(player)
end)

G.on("pat_encode", function(event, player)
	local ed, entity = editor_of(player), window_entity(player)
	if not (ed and entity) then return end
	local where, why = M.encode(entity, player.force, ed, (event.shift or wireless(entity)) and G.player_inventory(player) or nil)
	if where then
		player.create_local_flying_text{ text = { "fork-me-pattern-terminal.encoded-" .. where }, create_at_cursor = true }
	else
		report(player, why)
	end
	G.refresh_one(player)
end)

G.on("pat_clear", function(event, player)
	local entity = window_entity(player)
	if not entity then return end
	local _, how = G.inventory_access(player)
	local ok, why = M.clear(entity, (G.hand(player)), player, how == "too-far")
	if not ok then report(player, why) end                 -- (on success `why` is where the pattern was)
	G.refresh_one(player)
end)

--- issue #585: a bulk clear button asks first, naming the count; Confirm counts again and clears
G.on("pat_bulk", function(event, player, el)
	if event.name ~= defines.events.on_gui_click then return end
	local entity, u = window_entity(player), ui_of(player)
	if not (entity and u) then return end
	local what = el.tags.what
	local n, why = M.bulk_count(entity, what, G.player_inventory(player))
	if not n then report(player, why) return end
	if n == 0 then
		player.create_local_flying_text{ text = { "fork-me-pattern-terminal.none-" .. what }, create_at_cursor = true }
		u.confirm = nil
	else
		u.confirm = { what = what, count = n }
	end
	G.refresh_one(player)
end)

G.on("pat_bulk_ok", function(event, player)
	if event.name ~= defines.events.on_gui_click then return end
	local entity, u = window_entity(player), ui_of(player)
	if not (entity and u and u.confirm) then return end
	local what = u.confirm.what
	u.confirm = nil
	local n, left = M.bulk_clear(entity, what, G.player_inventory(player), player)
	if not n then
		report(player, left)
	elseif left > 0 then
		player.print({ "fork-me-pattern-terminal.cleared-full", n, left })
	else
		player.create_local_flying_text{ text = { "fork-me-pattern-terminal.cleared-" .. what, n }, create_at_cursor = true }
	end
	G.refresh_one(player)
end)

G.on("pat_bulk_cancel", function(event, player)
	if event.name ~= defines.events.on_gui_click then return end
	local u = ui_of(player)
	if u then u.confirm = nil end
	G.refresh_one(player)
end)

G.on("pat_load", function(event, player)
	local ed, u = editor_of(player)
	local entity = window_entity(player)
	if not (ed and entity) then return end
	local ok, why = M.load_pattern(entity, (G.hand(player)), ed)
	if not ok then report(player, why) end                 -- (on success `why` is where the pattern was)
	u.shown = nil
	G.refresh_one(player)
end)

--------------------------------------------------------------------------------
--- the remote interface (the runtime test; every function is what a button does)
--------------------------------------------------------------------------------

--- The pattern terminal `source` was moved to `destination` (scripts/fork-me-move.lua): its two slots go with it
function M.on_moved(source, destination)
	local a = records()[source.unit_number]
	if not (a and a.inv and a.inv.valid and NAMES[destination.name]) then return end
	local b = rec_of(destination)
	if a == b then return end
	a.inv, b.inv = b.inv, a.inv
	remember_place(b)
end

remote.add_interface("gregtorio-me-pattern-terminal", {
	new_editor = function() return new_editor() end,
	new_editor_ex = function() return new_editor_ex() end,                     -- (issue #416)
	--- issue #753 (tests): the editor's amounts scaled (M.scale_editor; the editor comes back, a remote call copies it), and
	--- the editor a player (or a stand-in, by its index) has for the plain terminal
	scale_editor = function(ed, factor, divide, outputs_only)
		local ok, why = M.scale_editor(ed, factor, divide, outputs_only)
		return ok, why, ed
	end,
	set_player_editor = function(index, ed)
		local all = ui()
		all[index] = all[index] or {}
		all[index].pat, all[index].shown = ed, nil
	end,
	player_editor = function(index) local u = ui()[index] return u and u.pat end,
	pattern_of = function(force, ed) return M.pattern_of(force, ed) end,
	set_editor_recipe = function(force, ed, recipe, quality)
		local ok, why = M.set_editor_recipe(force, ed, recipe, quality)
		return ok, why, ed
	end,
	--- issue #896: the "All qualities" checkbox
	set_editor_all = function(ed, on) M.set_editor_all(ed, on) return ed end,
	set_editor_row = function(ed, which, index, key, amount) local ok = M.set_editor_row(ed, which, index, key, amount) return ok, ed end,
	--- the Encode button; `back`: an inventory for shift + click
	encode = function(entity, force, ed, back) return M.encode(entity, force, ed, back) end,
	--- a pattern given as data onto the two slots of a 2-slot inventory (a blank in its first slot, the result in its second);
	--- `entity` (nil: none) gives the network a missing blank is taken from
	encode_def = function(inv, entity, def)
		local net = entity and network(entity) or nil
		return M.encode_def(inv, net, def)
	end,
	clear = function(entity, cursor, back) return M.clear(entity, cursor, back) end,
	--- issue #585: the bulk clears ("inventory": `inv`, "network": the network of `entity`); what the buttons ask before
	bulk_count = function(entity, what, inv) return M.bulk_count(entity, what, inv) end,
	bulk_clear = function(entity, what, inv, back) return M.bulk_clear(entity, what, inv, back) end,
	--- issue #210: Encode of a wireless terminal (`entity` its access point): the blank from the network, the pattern into `back`
	encode_wireless = function(entity, force, ed, back) return M.encode_wireless(entity, force, ed, back) end,
	load_pattern = function(entity, cursor, ed)
		local ok, where = M.load_pattern(entity, cursor, ed)
		return ok, where, ed
	end,
	click = function(entity, slot, cursor, inventory, shift) return M.click(entity, slot, cursor, inventory, shift) end,
	shift_in = function(entity, stack, inventory) return M.shift_in(entity, stack, inventory) end,
	blanks = function(entity) return M.blanks(entity) end,
	--- the block's two slots as an inventory
	inventory = function(entity) return M.inventory(entity) end,
	--- the pattern in an encoded pattern stack (tags, tooltip data): { kind, recipe, inputs, outputs, valid, id, description }
	pattern_info = function(stack) return P.info(stack) end,
	--- (issue #261 tests) a fluid amount as a pattern made from a recipe keeps it
	clean_amount = function(n) return P.clean_amount(n) end,
	problem = function(entity) local _, why = network(entity) return why end,
	--- how many blocks have a record (a mined or destroyed block leaves none)
	record_count = function() local n = 0 for _ in pairs(records()) do n = n + 1 end return n end,
	on_removed = function(entity, buffer) M.on_removed(entity, buffer) end,
	--- open the window for a player (the GUI is built and refreshed: catches errors in the window code)
	open = function(player, entity) open(player, entity) return G.window_of(player) ~= nil end,
	--- the editor of a player's window
	editor_of = function(player) local u = ui_of(player) return u and u.pat or nil end,
})

return M
