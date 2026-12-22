--------------------------------------------------------------------------------
--- STORAGE CELLS BY CONSTRUCTION ROBOTS (me-network issue #890; docs/AE2.md "Cells by robots")
---   * The cells of an ME Drive and an ME Chest are script records, so robots have nothing to bring a cell to. While a request
---     of a block is open, a hidden container (BOX, prototypes/network.lua) stands on its tile and is the target of one of the
---     game's item request proxies (what a module request is): the proxy's insert plan asks for cells, its removal plan has
---     cells taken away. Without an open request neither exists, and the cell records of the drive never change their form.
---   * Insert: a request names a slot of the block and a cell with its quality. A cell that arrived goes into the slot
---     (N.insert_cell: partition of a blueprint, totals and lights as by hand), into another free slot when a player filled it
---     meanwhile, and without one it is sent back. A request has a name and a quality only: which of several equal cells the
---     robot takes is the game's choice (measured: the last one in the chest, whatever it holds).
---   * Remove: the cell leaves its slot at the request, with its contents in its tags, and waits in the container. So what it
---     holds leaves the network at once, not at the pickup, and is never counted twice.
---   * Cancel: an insert request is dropped (a robot on its way brings the cell back to the storage); a waiting cell goes back
---     into its slot, or another free one, else it stays waiting.
---   * A stack of the container is one request (`rec.at[i]`). A request that ends takes its plan along in the same tick: the game
---     would carry an open removal over to the next item in the stack.
---   * A proxy that is done or was removed (mined on the map, as for modules) raises on_object_destroyed; a proxy that was served
---     in part raises nothing, so the blocks with open requests, and only those, are looked at in the network's slow step, STEP
---     of them in turn.
---   * A mined block gives its waiting cells into the mined buffer, a destroyed one spills them; a moved one (Space Exploration's
---     spaceships, scripts/fork-me-move.lua) takes its requests along; a clone gets none.
---   * No requests for the stand-in of a ghost's window, a block marked for deconstruction, or on a space platform (it has no
---     robots: its hub's inventory is the way there).
--- State: storage.fork_me_cellreq = { recs = { [unit] = { e (the block), unit, force, surface, position, box, proxy, reg, at = {
--- [stack 1..SIZE] = { kind = "in" | "out", slot, name, quality } } } }, regs = { [registration number] = unit }, list = { unit,
--- ... } (the order of the look), next, trash = { entity, ... } (containers of moved blocks, destroyed a step later) }.
--------------------------------------------------------------------------------

local N = require("scripts.fork-me-network")
local G = require("scripts.fork-me-gui")
local T = require("scripts.fork-me-targets")
local StandIn = require("scripts.fork-me-standin")
local picker = require("scripts.fork-me-picker")

local M = {}

local BOX = "me-cell-handover"
local PROXY = "item-request-proxy"
local CHEST = defines.inventory.chest
local SIZE = prototypes.entity[BOX].get_inventory_size(CHEST)     -- (20: every slot of a drive asked for and waiting at once)
local STEP = 20                       -- blocks with open requests looked at per slow step
M.BOX = BOX

--- a bus never works with the container (its flags keep inserters and loaders out)
T.PARTS[BOX] = true

local function state()
	local s = storage.fork_me_cellreq
	if not s then
		s = { recs = {}, regs = {}, list = {}, next = 1, trash = {} }
		storage.fork_me_cellreq = s
	end
	return s
end

local function rec_of(entity)
	local s = storage.fork_me_cellreq
	return s and entity and entity.valid and entity.unit_number and s.recs[entity.unit_number] or nil
end

--- does slot `slot` of the block hold a cell?
local function filled(entity, slot)
	local s = storage.fork_me_net
	local d = s and s.drives[entity.unit_number]
	return d ~= nil and d.slots[slot] ~= nil
end

local function inventory(rec)
	return rec.box and rec.box.valid and rec.box.get_inventory(CHEST) or nil
end

--- is a cell asked for into `slot`? Returns its stack
local function asked(rec, slot)
	for i = 1, SIZE do
		local a = rec.at[i]
		if a and a.kind == "in" and a.slot == slot then return i end
	end
	return nil
end

--- the free slot a cell of slot `slot` goes into: that one, else the first free one; never one another request is for
local function free_slot(rec, slot, own)
	local function free(k)
		if filled(rec.e, k) then return false end
		local i = asked(rec, k)
		return i == nil or i == own
	end
	if free(slot) then return slot end
	for k = 1, N.slots_of(rec.e) do
		if free(k) then return k end
	end
	return nil
end

--- the record of the block with its container, made when missing
local function open(entity)
	local s = state()
	local unit = entity.unit_number
	local rec = s.recs[unit]
	if not rec then
		rec = { e = entity, unit = unit, force = entity.force.name, surface = entity.surface.index,
			position = { x = entity.position.x, y = entity.position.y }, at = {} }
		s.recs[unit] = rec
		s.list[#s.list + 1] = unit
	end
	if not (rec.box and rec.box.valid) then
		rec.box = entity.surface.create_entity{ name = BOX, position = entity.position, force = entity.force,
			create_build_effect_smoke = false }
		if rec.box then rec.box.destructible = false end
	end
	return rec
end

local function drop_proxy(s, rec)
	if rec.reg then s.regs[rec.reg] = nil end
	local p = rec.proxy
	rec.proxy, rec.reg = nil, nil
	if p and p.valid then p.destroy() end
end

--- the record ends: the proxy and the container go (what the container held was taken out before)
local function close(rec)
	local s = state()
	drop_proxy(s, rec)
	if rec.box and rec.box.valid then rec.box.destroy() end
	s.recs[rec.unit] = nil
	for i, unit in ipairs(s.list) do
		if unit == rec.unit then table.remove(s.list, i) break end
	end
end

--- the plans of the open requests: the insert plan, the removal plan, and what they say in one text
local function plans_of(rec)
	local ins, rem, sig = {}, {}, {}
	for i = 1, SIZE do
		local a = rec.at[i]
		if a then
			local list = a.kind == "in" and ins or rem
			--- (the stack of a plan counts from 0)
			list[#list + 1] = { id = { name = a.name, quality = a.quality },
				items = { in_inventory = { { inventory = CHEST, stack = i - 1, count = 1 } } } }
			sig[#sig + 1] = a.kind .. (i - 1) .. a.name .. "@" .. a.quality
		end
	end
	table.sort(sig)
	return ins, rem, table.concat(sig, ",")
end

--- what the proxy asks for now, in the same text (the game takes a served entry out, and may join entries of one item)
local function proxy_sig(proxy)
	local sig = {}
	for kind, plan in pairs({ ["in"] = proxy.insert_plan, out = proxy.removal_plan }) do
		for _, p in pairs(plan) do
			local id = p.id
			local name = type(id.name) == "string" and id.name or id.name.name
			local q = id.quality or "normal"
			q = type(q) == "string" and q or q.name
			for _, at in pairs(p.items.in_inventory or {}) do sig[#sig + 1] = kind .. at.stack .. name .. "@" .. q end
		end
	end
	table.sort(sig)
	return table.concat(sig, ",")
end

--- the proxy asks for exactly the open requests; the record ends without one
local function sync(rec)
	if next(rec.at) == nil then close(rec) return end
	local s = state()
	local ins, rem, sig = plans_of(rec)
	local p = rec.proxy
	if p and p.valid then
		if proxy_sig(p) == sig then return end
		--- (the plan that has something first: a proxy with two empty plans is over)
		if #ins > 0 then
			p.insert_plan = ins
			p.removal_plan = rem
		else
			p.removal_plan = rem
			p.insert_plan = ins
		end
		return
	end
	drop_proxy(s, rec)
	--- (raise_built: the ME Logistic Interface's automatic mode counts what proxies need from the build events)
	p = rec.box.surface.create_entity{ name = PROXY, position = rec.box.position, force = rec.box.force, target = rec.box,
		modules = ins, removal_plan = rem, raise_built = true }
	if not (p and p.valid) then return end                     -- (the next look tries again)
	rec.proxy = p
	rec.reg = script.register_on_object_destroyed(p)
	s.regs[rec.reg] = rec.unit
end

--- everything in the container goes into `buffer` (when given), what does not fit is spilled where the block stood; the record
--- ends
local function unload(rec, buffer)
	local inv = inventory(rec)
	local surface = game.get_surface(rec.surface)
	for i = 1, inv and #inv or 0 do
		local stack = inv[i]
		if stack.valid_for_read then
			local got = buffer and buffer.valid and buffer.insert(stack) or 0
			if got < stack.count and surface then
				stack.count = stack.count - got
				surface.spill_item_stack{ position = rec.position, stack = stack, allow_belts = false }
			end
			stack.clear()
		end
	end
	rec.at = {}
	close(rec)
end

--- the waiting cell of stack `i` back into the block; false without a free slot
local function put_back(rec, inv, i)
	local slot = free_slot(rec, rec.at[i].slot)
	if not (slot and N.insert_cell(rec.e, inv[i], slot)) then return false end
	rec.at[i] = nil
	return true
end

--- Look at a block's requests: cells that arrived go into their slots, picked up ones are done; a proxy that is gone while
--- requests are open was removed by a player or a mod: that cancels them, as it does a module's.
local function check(rec)
	local inv = inventory(rec)
	if not rec.e.valid or not inv then unload(rec) return end
	local gone = rec.reg ~= nil and not (rec.proxy and rec.proxy.valid)
	for i = 1, SIZE do
		local a = rec.at[i]
		local stack = inv[i]
		if stack.valid_for_read then
			if not a or a.kind == "in" then                        -- (arrived)
				local slot = free_slot(rec, a and a.slot or 1, i)
				if slot and N.insert_cell(rec.e, stack, slot) and not stack.valid_for_read then
					rec.at[i] = nil
				else                                               -- (no free slot, or no cell: the robots take it away again)
					rec.at[i] = { kind = "out", slot = a and a.slot or 1, name = stack.name, quality = stack.quality.name }
				end
			elseif gone then
				put_back(rec, inv, i)                              -- (without a free slot it is asked for again)
			end
		elseif a and (a.kind == "out" or gone or not (prototypes.item[a.name] and prototypes.quality[a.quality])) then
			rec.at[i] = nil
		end
	end
	sync(rec)
end

--------------------------------------------------------------------------------
--- requests
--------------------------------------------------------------------------------

--- why robots cannot serve the block at all (nil: they can)
function M.refused(entity)
	if not (entity and entity.valid and N.CELL_KINDS[N.kind_of(entity.name)]) then return "no-drive" end
	if StandIn.is(entity) then return "robots-ghost" end
	if entity.surface.platform then return "robots-platform" end
	if entity.to_be_deconstructed() then return "robots-marked" end
	return nil
end

--- does a logistic network with construction robots cover the block?
function M.covered(entity)
	return #entity.surface.find_logistic_networks_by_construction_area(entity.position, entity.force) > 0
end

--- the first or last free stack of the container
local function free_stack(rec, from, to, step)
	local inv = inventory(rec)
	if not inv then return nil end
	for i = from, to, step do
		if not rec.at[i] and not inv[i].valid_for_read then return i end
	end
	return nil
end

--- Ask robots for a cell `name` of `quality` into the empty slot `slot`. Returns nil, or the reason it was refused.
function M.request(entity, slot, name, quality)
	local why = M.refused(entity)
	if why then return why end
	quality = quality or "normal"
	if not (N.cell_spec(name) and prototypes.quality[quality]) then return "not-a-cell" end
	if type(slot) ~= "number" or slot < 1 or slot > N.slots_of(entity) then return "drive-full" end
	if filled(entity, slot) then return "slot-taken" end
	local rec = open(entity)
	local old = asked(rec, slot)
	if old then rec.at[old] = nil end                          -- (another cell for the same slot: the new request counts)
	local i = free_stack(rec, 1, SIZE, 1)
	if not i then
		sync(rec)
		return "robots-full"
	end
	rec.at[i] = { kind = "in", slot = slot, name = name, quality = quality }
	sync(rec)
	return nil
end

--- Have robots take the cell of `slot` away: it leaves the slot now. Returns nil, or the reason it was refused.
function M.remove(entity, slot)
	local why = M.refused(entity)
	if why then return why end
	if not filled(entity, slot) then return "robots-gone" end
	local rec = open(entity)
	local i = free_stack(rec, SIZE, 1, -1)
	local stack = i and inventory(rec)[i]
	if not (stack and N.take_cell(entity, slot, stack)) then
		sync(rec)
		return "robots-full"
	end
	rec.at[i] = { kind = "out", slot = slot, name = stack.name, quality = stack.quality.name }
	sync(rec)
	return nil
end

--- Cancel the request of stack `i`. Returns nil, or why it stays ("robots-gone": it was served before).
function M.cancel(entity, i)
	local rec = rec_of(entity)
	if not rec then return "robots-gone" end
	local a = rec.at[i]
	check(rec)                                                 -- (a cell that has just arrived or left is no request any more)
	if not a or rec.at[i] ~= a then return "robots-gone" end
	local why
	if a.kind == "in" then rec.at[i] = nil
	elseif not put_back(rec, inventory(rec), i) then why = "robots-no-slot" end
	sync(rec)
	return why
end

--- the block is marked for deconstruction: its requests are cancelled (a cell without a free slot stays waiting; mined, the
--- block gives it)
function M.on_marked(entity)
	local rec = rec_of(entity)
	if not rec then return end
	for i = 1, SIZE do
		if rec.at[i] then M.cancel(entity, i) end
		if rec_of(entity) ~= rec then return end
	end
end

--- the open requests of a block: { { index (the stack), kind, slot, name, quality } }, in the order of their stacks
function M.list(entity)
	local rec = rec_of(entity)
	local out = {}
	for i = 1, rec and SIZE or 0 do
		local a = rec.at[i]
		if a then out[#out + 1] = { index = i, kind = a.kind, slot = a.slot, name = a.name, quality = a.quality } end
	end
	return out
end

--- What a window shows: `shown[slot]` = the request shown in an empty slot (a cell asked for into it, else one that left it and
--- waits), `rest` = the others, in order; nil without a request.
function M.view(entity)
	local list = M.list(entity)
	if #list == 0 then return nil end
	local shown, rest = {}, {}
	for _, kind in ipairs({ "in", "out" }) do
		for _, a in ipairs(list) do
			if a.kind == kind then
				if filled(entity, a.slot) or shown[a.slot] then rest[#rest + 1] = a else shown[a.slot] = a end
			end
		end
	end
	return { shown = shown, rest = rest, covered = M.covered(entity) }
end

--- the signature of what a window shows of a view
function M.sig(view)
	if not view then return "" end
	local parts = { view.covered and "c" or "n" }
	for slot, a in pairs(view.shown) do parts[#parts + 1] = slot .. a.kind .. a.index .. a.name .. a.quality end
	for _, a in ipairs(view.rest) do parts[#parts + 1] = "r" .. a.kind .. a.index .. a.slot .. a.name .. a.quality end
	table.sort(parts)
	return table.concat(parts, ";")
end

--------------------------------------------------------------------------------
--- the window parts of the ME Drive and the ME Chest
--------------------------------------------------------------------------------

local SPEC = { kinds = { item = true, only = "cell" } }
picker.only.cell = function(kind, name) return kind == "item" and N.cell_spec(name) ~= nil end

local function flying(player, why)
	if why then player.create_local_flying_text{ text = { "fork-me-net.error-" .. why }, create_at_cursor = true } end
end

--- the button of a request (`act`: its action and tags): the cell with its quality, on red as something that is missing
function M.dress(button, a)
	button.sprite = "item/" .. a.name
	button.quality = a.quality ~= "normal" and a.quality or nil
	button.style = "red_slot_button"
	button.tooltip = M.tooltip(a)
end

function M.caption(a) return { "fork-me-gui.robots-" .. a.kind } end

function M.tooltip(a)
	local q = a.quality ~= "normal" and prototypes.quality[a.quality]
	local name = prototypes.item[a.name].localised_name
	return { "fork-me-gui.robots-" .. a.kind .. "-tooltip", q and { "", name, " (", q.localised_name, ")" } or name }
end

--- the part below the slots: whether robots reach the block, and the requests that no slot shows
function M.build(box, view)
	if not view then return end
	if not view.covered then
		local l = G.label(box, { "fork-me-gui.robots-no-network" }, 400)
		l.style.font_color = { 1, 0.75, 0.3 }
	end
	for _, a in ipairs(view.rest) do
		local row = G.row(box)
		M.dress(row.add{ type = "sprite-button", style = "red_slot_button", tags = G.act("cell_request", { index = a.index }) }, a)
		row.add{ type = "label", caption = { "fork-me-gui.robots-rest", M.caption(a), a.slot } }
	end
end

G.on("cell_request", function(event, player, el)
	if event.name ~= defines.events.on_gui_click then return end
	local frame = G.window_of(player)
	local entity = frame and G.entity_of(player, frame)
	if not entity then return end
	flying(player, M.cancel(entity, el.tags.index))
	G.refresh_one(player)
end)

--- A left click on slot `slot` of the window, before the hand's own (N.drive_click). True when it was the robots':
---   * a cell in the hand is never: it goes into the slot as always;
---   * an empty slot with a ghost of a cell in the cursor asks for that cell; a slot with a request cancels it; control + click,
---     or any click without an inventory, opens the picker of the storage cells;
---   * a filled slot: control + click, or any click without an inventory, has the cell taken away.
--- Where robots serve nothing (M.refused), a click without an inventory says what it always said.
function M.click(player, event, entity, slot)
	local cursor, inv = G.hand(player)
	if cursor and cursor.valid_for_read then return false end
	local wants = event.control or not inv
	if filled(entity, slot) then
		if not wants then return false end
		local why = M.refused(entity)
		if why and (not event.control or why == "robots-platform") then return false end   -- (a platform: the hub's way, as ever)
		flying(player, M.remove(entity, slot))
		return true
	end
	local view = M.view(entity)
	local a = view and view.shown[slot]
	local choice = picker.cursor_choice(player, SPEC)
	if choice then
		flying(player, M.request(entity, slot, choice.name, choice.quality))
		return true
	end
	if a then
		flying(player, M.cancel(entity, a.index))
		return true
	end
	if not wants then return false end
	local why = M.refused(entity)
	if why then
		if not event.control then return false end
		flying(player, why)
		return true
	end
	picker.open(player, { callback = "cell_request", data = { unit = entity.unit_number, slot = slot }, kinds = SPEC.kinds,
		title = { "fork-me-gui.robots-pick" } })
	return true
end

--- the picker's choice (the window is checked again)
picker.on_confirm("cell_request", function(player, data, choice)
	local frame = G.window_of(player)
	local entity = frame and G.entity_of(player, frame)
	if not (entity and entity.unit_number == data.unit) then return end
	flying(player, M.request(entity, data.slot, choice.name, choice.quality))
	G.refresh_one(player)
end)

--------------------------------------------------------------------------------
--- events
--------------------------------------------------------------------------------

--- a proxy is gone: its block is looked at
function M.on_object_destroyed(event)
	local s = storage.fork_me_cellreq
	local unit = s and s.regs[event.registration_number]
	if not unit then return end
	s.regs[event.registration_number] = nil
	local rec = s.recs[unit]
	if rec and rec.reg == event.registration_number then check(rec) end
end

--- a drive or chest was mined (`buffer`) or destroyed; or a script destroyed the container alone
function M.on_removed(entity, buffer)
	if not storage.fork_me_cellreq then return end
	if entity and entity.valid and entity.name == BOX then
		for _, rec in pairs(storage.fork_me_cellreq.recs) do
			if rec.box == entity then
				rec.box = nil                                      -- (it is on its way out: never destroyed twice)
				local inv = entity.get_inventory(CHEST)
				for i = 1, SIZE do
					local a = rec.at[i]
					if a and a.kind == "out" and rec.e.valid and inv[i].valid_for_read then put_back(rec, inv, i) end
					if inv[i].valid_for_read then
						entity.surface.spill_item_stack{ position = rec.position, stack = inv[i], allow_belts = false }
						inv[i].clear()
					end
				end
				close(rec)
				return
			end
		end
		return
	end
	local rec = rec_of(entity)
	if rec then unload(rec, buffer) end
end

--- a cloned container goes (its cells are the source's): a clone has no requests, a moved block makes its own (M.on_moved).
--- True when `destination` was one, or the clone of a request.
function M.on_cloned(source, destination)
	if not (destination and destination.valid) then return false end
	if destination.name == PROXY then
		local target = source and source.valid and source.proxy_target
		if not (target and target.name == BOX) then return false end
		destination.destroy()
		return true
	end
	if destination.name ~= BOX then return false end
	destination.get_inventory(CHEST).clear()
	destination.destroy()
	return true
end

--- The block `source` was moved to `destination` (scripts/fork-me-move.lua): its requests and waiting cells go along. The
--- container of the source is left empty and destroyed at the next slow step: it may be the entity whose destruction moves
--- the block.
function M.on_moved(source, destination)
	local a = rec_of(source)
	if not a or not N.CELL_KINDS[N.kind_of(destination.name)] then return end
	local s = state()
	local from = inventory(a)
	local b = open(destination)
	local to = inventory(b)
	for i = 1, SIZE do
		if from and to and from[i].valid_for_read then to[i].transfer_stack(from[i]) end
		b.at[i] = a.at[i]
	end
	a.at = {}
	drop_proxy(s, a)
	s.trash[#s.trash + 1] = a.box
	a.box = nil
	close(a)
	check(b)
end

--- a mod was added, changed or removed: every open request is looked at (an item or quality may be gone)
function M.on_configuration_changed()
	local s = storage.fork_me_cellreq
	local units = {}
	for i, unit in ipairs(s and s.list or {}) do units[i] = unit end
	for _, unit in ipairs(units) do
		if s.recs[unit] then check(s.recs[unit]) end
	end
end

--- every 60 ticks: STEP blocks with open requests, in turn
local function slow()
	local s = storage.fork_me_cellreq
	if not s then return end
	if #s.trash > 0 then
		for _, e in ipairs(s.trash) do if e.valid then e.destroy() end end
		s.trash = {}
	end
	local n = math.min(STEP, #s.list)
	for _ = 1, n do
		if #s.list == 0 then break end
		if s.next > #s.list then s.next = 1 end
		local unit = s.list[s.next]
		check(s.recs[unit])
		if s.list[s.next] == unit then s.next = s.next + 1 end    -- (a record that ended: the next one stands there now)
	end
end
N.slow_hooks[#N.slow_hooks + 1] = slow

--- a block that vanished without an event
N.vanish_hooks[#N.vanish_hooks + 1] = function(unit)
	local s = storage.fork_me_cellreq
	local rec = s and s.recs[unit]
	if rec then unload(rec) end
end

--- tests (tools/devcheck/runtimemod/cellrobots.lua)
remote.add_interface("me-network-cell-requests", {
	request = function(entity, slot, name, quality) return M.request(entity, slot, name, quality) end,
	remove = function(entity, slot) return M.remove(entity, slot) end,
	cancel = function(entity, index) return M.cancel(entity, index) end,
	list = function(entity) return M.list(entity) end,
	--- what mining the block does (`buffer`: the mined inventory)
	removed = function(entity, buffer) M.on_removed(entity, buffer) end,
	view = function(entity)
		local v = M.view(entity)
		return v and { shown = v.shown, rest = v.rest, covered = v.covered, sig = M.sig(v) } or nil
	end,
	--- the container and the proxy of a block
	parts = function(entity)
		local rec = rec_of(entity)
		return rec and { box = rec.box, proxy = rec.proxy and rec.proxy.valid and rec.proxy or nil } or nil
	end,
	--- what is kept: records, registrations, containers to destroy
	counts = function()
		local s = storage.fork_me_cellreq
		return { recs = s and table_size(s.recs) or 0, regs = s and table_size(s.regs) or 0, list = s and #s.list or 0,
			trash = s and #s.trash or 0 }
	end,
})

return M
