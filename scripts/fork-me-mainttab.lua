--------------------------------------------------------------------------------
--- ME NETWORK: THE ME TERMINAL'S LEVEL MAINTAINERS TAB (issue #902)
---   Every ME Level Maintainer of the terminal's network, on every surface it spans, in one list (the Wireless ME Terminal shows
---   the same window). A tab of scripts/fork-me-terminal.lua (M.extra_tabs), not a window of its own:
---   * a box per maintainer, in the order they were built: its place, a note (switched off, its amounts come from the circuit,
---     nothing set), **+** (another row), **Locate** and **Open** (its own window, with Back to the terminal), and a row per
---     resource: the slot, the stock, the amount to keep, the batch, a short status and a clear button. A maintainer without a
---     resource, switched off or without power is listed too;
---   * the resource, the amount and the batch are set here as in the maintainer's window: the same picker and number fields, and
---     the same function (circuit.set_maintainer). An amount from the circuit is shown only; "Craft what the circuit asks" lists
---     the rows of the signals, shown only. The conditions and the circuit options stay in the maintainer's window;
---   * the terminal's search field filters by the resource (prototype and translated name), "Only below target" is the
---     player's (storage.fork_me_term_prefs[player].maint_below);
---   * the status tooltip says in full why a target is not reached: the job with its progress and what it waits for
---     (autocraft.wait_details), the job of someone else that crafts the resource, what is missing, no pattern, no Crafting CPU,
---     switched off, no power; and why the row's last job failed (row.fail, scripts/fork-me-circuit.lua) until the target is reached.
---   The list never jumps under the player: rows and boxes are updated in place (as the jobs tab's, issue #878); with "Only
---   below target" a row that reaches its target stays until the filter, the search or the page is changed or the window opened
---   again (as the storage grid keeps a row at 0, issue #602); and the field that was typed in last is neither rewritten nor made
---   anew, nor leaves the page, until it is confirmed or something else in the tab is used.
---   Every action names the maintainer by its unit number and the row by its number and resource, and checks them again: the
---   terminal in reach, the maintainer there and in the terminal's network, the row still that resource.
--- Cost: nothing without an open terminal on this tab; then once a second one pass over the network's maintainers (table reads;
--- engine calls only for amounts from the circuit), the statuses of one page (PAGE maintainers), and elements touched only
--- where a row's signature changed.
--- State, in the player's terminal state (storage.fork_me_terminal[player]): mt_page, mt_keep = { [unit] = { [row id] = true } }
--- (rows shown whatever the filters say), mt_edit = { unit, id, field, key } (the field typed in), mt_search (the search the
--- page belongs to), mt_shown (the signature of what is shown).
--------------------------------------------------------------------------------

local N = require("scripts.fork-me-network")
local G = require("scripts.fork-me-gui")
local autocraft = require("scripts.fork-me-autocraft")
local circuit = require("scripts.fork-me-circuit")
local Names = require("scripts.fork-me-names")
local picker = require("scripts.fork-me-picker")
local terminal = require("scripts.fork-me-terminal")
local iterm = require("scripts.fork-me-ifaceterm")      -- (its Locate and its search over resource keys)

local M = {}

local PAGE = 8                                          -- maintainers per page
local SLOT, STOCK, TARGET, BATCH, STATUS, CLEAR = 36, 62, 84, 62, 194, 24      -- the columns' widths
local WIDTH = SLOT + STOCK + TARGET + BATCH + STATUS + CLEAR + 5 * 6
local LISTED = 15                                       -- missing resources a tooltip names (a LocalisedString takes 20 parameters)
local BELOW, PLAIN = { 1, 0.65, 0.25 }, { 1, 1, 1 }     -- the stock's colour below the target and otherwise

--- the statuses with a short text of their own ([fork-me-maint-tab] short-*); another one shows its full text, cut
local SHORT = {}
for _, s in ipairs({ "stocked", "pending", "no-pattern", "no-cpu", "cpu-too-small", "no-free-cpu", "cpu-not-allowed", "too-many",
	"bad-amount", "stock-changed", "failed", "too-complex", "disabled", "no-power", "no-controller", "conflict" }) do SHORT[s] = true end
--- the reasons a network does not work: their full text is [fork-me-net] status-*
local NET = { ["no-power"] = true, ["no-controller"] = true, ["conflict"] = true }

local function text(key, ...) return { "fork-me-maint-tab." .. key, ... } end

--- the terminal state of a player
local function state_of(index)
	local s = storage.fork_me_terminal
	return s and s[index]
end

--- the row `id` of maintainer `unit` stays listed, whatever the search and the filter say
local function keep(st, unit, id)
	st.mt_keep = st.mt_keep or {}
	st.mt_keep[unit] = st.mt_keep[unit] or {}
	st.mt_keep[unit][id] = true
end

--------------------------------------------------------------------------------
--- what the tab shows
--------------------------------------------------------------------------------

--- a job as terminal.status_text takes it, nil when it is gone
local function job_view(id)
	local j = id and autocraft.job(id)
	if not j then return nil end
	local status = j.status
	if j.closing then status = j.closing == "done" and "delivering" or "cancelling" end
	return { id = id, status = status, wait = j.wait, reason = j.reason, done = j.done, total = j.total, bytes = j.bytes,
		owner = j.owner, waits = autocraft.wait_details(id) }
end

--- The short text and the full reason (LocalisedStrings) of status `status` of a row; `id`: the job it waits for; `off`: the
--- text of the condition that switched the maintainer off; `cpus`: function() -> the network's Crafting CPUs, the free ones;
--- `below`: the stock is below the target (only then the last failed job counts)
function M.reason(row, status, id, off, cpus, below)
	local short, tip
	local j = job_view(id)
	if (status == "running" or status == "other-job") and j then
		local detail = terminal.status_text(j)
		local mine = status == "running"
		short = text(mine and "short-job" or "short-other-job", id, j.done, j.total, detail)
		tip = { "", mine and text("tip-job", id, j.done, j.total) or text("tip-other-job", id, j.done, j.total,
			text(j.owner and "by-automation" or "by-player")), "\n", detail, j.waits and terminal.wait_lines(j) or "" }
	elseif status == "missing" then
		short = text("short-missing", autocraft.item_list(row.missing, 3))
		tip = { "fork-me-circuit.maintainer-missing", autocraft.item_list(row.missing, LISTED) }
	else
		if status == "running" or status == "other-job" then status = "pending" end      -- (its job ended this moment)
		tip = status == "pending" and text("tip-pending") or status == "disabled" and off
			or NET[status] and { "fork-me-net.status-" .. status } or { "fork-me-circuit.maintainer-" .. status, autocraft.MAX_TEXT }
		short = SHORT[status] and text("short-" .. status) or tip
		if status == "too-complex" then tip = autocraft.with_missing(tip, row.missing, LISTED) end       -- (issue #932)
		if status == "no-cpu" or status == "no-free-cpu" then
			local total, free = cpus()
			tip = { "", tip, "\n", text("tip-cpus", total, free) }
		end
	end
	local fail = below and row.fail
	if fail then
		local minutes = math.floor((game.tick - fail.tick) / 3600)
		short = { "", "[img=utility/warning_icon] ", short }
		tip = { "", tip, "\n", text(minutes < 1 and "last-failed-now" or "last-failed", fail.why or text("no-reason"), minutes) }
	end
	return short, tip
end

--- The page of the tab for network `net` (nil: none), as plain data; `st`: the player's terminal state, `only_below`: the
--- player's filter, `names`: their translated names (or nil), `why`: the reason the network does not work (nil: it works). Returns { maintainers, resources, below (of the whole network),
--- page, pages, boxes = { { id = unit, x, y, place, note, note_tip, add, sig, rows = { { id, key, kind = "own" (the amount is
--- typed), "amount" (it comes from the circuit) or "signal" (a row of a signal), stock, target, batch, below, editing, short, tip,
--- sig } } } } }
function M.view(st, net, only_below, names, why)
	local out = { maintainers = 0, resources = 0, below = 0, page = 1, pages = 1, boxes = {} }
	if not net then return out end
	--- another search than the page was made for: its first page, nothing kept
	if st.mt_search ~= (st.filter or "") then
		st.mt_search, st.mt_page, st.mt_keep, st.mt_edit = st.filter or "", 1, nil, nil
	end
	local match = iterm.matcher({ search = st.filter }, names)
	local matched = {}
	local function matches(key)
		if not match then return true end
		local m = matched[key]
		if m == nil then
			m = match(key)
			matched[key] = m
		end
		return m
	end
	--- every row once: the numbers of the whole network, and which maintainers have a row to show
	local units, last, edit_alive = {}, nil, false
	local edit = st.mt_edit
	local function shown(unit, id, key, below)
		local kept = st.mt_keep and st.mt_keep[unit]
		return kept ~= nil and kept[id] == true or (matches(key) and (below or not only_below))
	end
	local counted
	circuit.scan(net, function(unit, rec, id, row, stock, target)
		if unit ~= counted then
			counted = unit
			out.maintainers = out.maintainers + 1
		end
		if id == nil then
			if not match and not only_below then units[#units + 1] = unit end
			return
		end
		local below = stock < target
		out.resources = out.resources + 1
		if below then out.below = out.below + 1 end
		if edit and edit.unit == unit and edit.id == id and edit.key == row.key then edit_alive = true end
		if unit ~= last and shown(unit, id, row.key, below) then
			last = unit
			units[#units + 1] = unit
		end
	end)
	if edit and not edit_alive then
		st.mt_edit = nil
		edit = nil
	end
	out.pages = math.max(1, math.ceil(#units / PAGE))
	local page = math.max(1, math.min(out.pages, st.mt_page or 1))
	if edit then                                             -- (rows before it came or went: the typed field stays on the page)
		for i, unit in ipairs(units) do if unit == edit.unit then page = math.ceil(i / PAGE) break end end
	end
	st.mt_page, out.page = page, page
	--- the page's maintainers with their rows
	local on_page = {}
	for i = (page - 1) * PAGE + 1, math.min(#units, page * PAGE) do on_page[units[i]] = true end
	if next(on_page) == nil then return out end
	local total, free
	local function cpus()
		if not total then total, free = autocraft.cpu_summary(net) end
		return total, free
	end
	local box, off, count
	local function close()
		if not box then return end
		box.add = not box.signals and count < circuit.MAX_ROWS
		box.sig = table.concat({ box.x, box.y, helpers.table_to_json({ box.place, box.note, box.note_tip or "" }), tostring(box.add) }, "|")
	end
	circuit.scan(net, function(unit, rec, id, row, stock, target)
		if not (box and box.id == unit) then
			close()
			local e = rec.entity
			local pos = e.position
			box = { id = unit, x = math.floor(pos.x), y = math.floor(pos.y), place = N.place.name(e.surface), rows = {},
				signals = rec.circuit_all == true, note = "" }
			off, count = nil, 0
			if why then
				box.note, box.note_tip = text("short-" .. why), { "fork-me-net.status-" .. why }
			elseif circuit.switched_off(e) then
				off = circuit.off_text(e)
				box.note, box.note_tip = text("short-disabled"), off
			elseif rec.circuit_all then
				box.note, box.note_tip = text(id and "note-signals" or "note-no-signal"), text("note-signals-tooltip")
			elseif id == nil then
				box.note, box.note_tip = text("note-empty"), text("add-tooltip")
			end
			out.boxes[#out.boxes + 1] = box
		end
		if id == nil then return end
		count = count + 1
		local below = stock < target
		if not shown(unit, id, row.key, below) then return end
		if only_below then keep(st, unit, id) end              -- (it stays when it reaches its target, until the list is asked anew)
		local status, job = circuit.row_state(net, row, stock, target, why, off ~= nil)
		local v = { id = id, key = row.key, kind = rec.circuit_all and "signal" or row.circuit and "amount" or "own", stock = stock,
			target = target, batch = row.batch or 0, below = below, status = status, job = job }
		v.editing = edit and edit.unit == unit and edit.id == id and edit.field or nil
		v.short, v.tip = M.reason(row, status, job, off, cpus, below)
		v.sig = table.concat({ v.key, G.fmt(stock), target, v.batch, tostring(below), v.editing or "-",
			helpers.table_to_json({ v.short, v.tip }) }, "|")
		box.rows[#box.rows + 1] = v
	end, on_page)
	close()
	return out
end

--------------------------------------------------------------------------------
--- the elements
--------------------------------------------------------------------------------

local function cell(parent, caption, width, tooltip)
	local l = parent.add{ type = "label", caption = caption, tooltip = tooltip }
	l.style.single_line = true
	l.style.width = width
	return l
end

local function tool_button(parent, sprite, tooltip, tags)
	local b = parent.add{ type = "sprite-button", sprite = sprite, style = "tool_button", tooltip = tooltip, tags = tags }
	b.style.size = CLEAR
	b.style.padding = 0
	return b
end

--- the tab (once per window)
local function build(tab, player)
	G.label(tab, "", WIDTH, nil, "fork_me_mt_info")
	local bar = G.row(tab)
	bar.add{ type = "checkbox", name = "fork_me_mt_below", state = false, caption = text("below"), tooltip = text("below-tooltip"),
		tags = G.act("mt_below") }
	bar.add{ type = "empty-widget" }.style.horizontally_stretchable = true
	bar.add{ type = "sprite-button", sprite = "utility/backward_arrow", style = "frame_action_button",
		tooltip = { "fork-me-iface-terminal.previous" }, tags = G.act("mt_page", { step = -1, what = "back" }) }
	bar.add{ type = "label", name = "fork_me_mt_page", caption = "" }
	bar.add{ type = "sprite-button", sprite = "utility/forward_arrow", style = "frame_action_button",
		tooltip = { "fork-me-iface-terminal.next" }, tags = G.act("mt_page", { step = 1, what = "next" }) }
	local heads = G.row(tab)
	cell(heads, "", SLOT)
	for _, h in ipairs({ { "head-stock", STOCK }, { "head-keep", TARGET }, { "head-batch", BATCH }, { "head-status", STATUS } }) do
		cell(heads, text(h[1]), h[2], text(h[1] .. "-tooltip")).style.font = "default-semibold"
	end
	local scroll = tab.add{ type = "scroll-pane", name = "fork_me_mt_scroll", horizontal_scroll_policy = "never" }
	scroll.style.maximal_height = terminal.list_height(player)
	scroll.style.minimal_width = WIDTH + 16                 -- (room for the scroll bar)
	G.label(scroll, "", WIDTH, nil, "fork_me_mt_none")
	scroll.add{ type = "flow", name = "fork_me_mt_list", direction = "vertical" }
end

--- what of a row can change, set on its elements in place; the field that is typed in stays as it is
local function update_row(row, v, unit)
	local c = row.children
	local slot, stock, target, batch, status, clear = c[1], c[2], c[3], c[4], c[5], c[6]
	if slot.tags.key ~= v.key then
		slot.clear()
		slot.tags = { key = v.key }
		local tags = { unit = unit, row = v.id, key = v.key, ref = unit .. ":" .. v.id }
		local b
		if v.kind == "signal" then
			b = G.slot(slot, v.key, nil, nil, nil, text("signal-slot-tooltip"))
		else
			b = G.key_button(slot, v.key, G.act("mt_target", tags), { "fork-me-circuit.maintainer-target-tooltip" })
			target.tags = v.kind == "own" and G.act("mt_amount", tags) or {}
			batch.tags = G.act("mt_batch", tags)
			clear.tags = G.act("mt_clear", tags)
		end
		b.style.size = SLOT
	end
	stock.caption = G.fmt(v.stock)
	stock.style.font_color = v.below and BELOW or PLAIN
	if v.kind ~= "own" then target.caption = G.fmt(v.target)
	elseif v.editing ~= "amount" then target.text = G.number_text(v.target) end
	if v.kind ~= "signal" and v.editing ~= "batch" then batch.text = G.number_text(v.batch) end
	status.caption = v.short
	status.tooltip = v.tip
end

local function build_row(parent, v, unit, index)
	local row = parent.add{ type = "flow", direction = "horizontal", index = index }
	row.style.vertical_align = "center"
	row.style.horizontal_spacing = 6
	row.add{ type = "flow" }.style.width = SLOT
	cell(row, "", STOCK)
	if v.kind == "own" then G.number_field(row, v.target, nil, TARGET)
	else cell(row, "", TARGET, text(v.kind == "signal" and "from-signal" or "from-circuit")) end
	if v.kind == "signal" then cell(row, "–", BATCH) else G.number_field(row, v.batch, nil, BATCH) end
	cell(row, "", STATUS)
	tool_button(row, "utility/close", text("clear-tooltip")).visible = v.kind ~= "signal"
	return row
end

local function update_head(box, v)
	local c = box.children[1].children
	c[1].caption = text("where", v.x, v.y, v.place)
	c[1].tooltip = text("where", v.x, v.y, v.place)
	c[2].caption = v.note
	c[2].tooltip = v.note_tip
	c[4].visible = v.add
end

--- `parent`'s children made to show `views` ({ id, kind, sig }) in place: those no longer listed go, new ones are put in at their
--- place, the others keep their elements and are updated when their signature changed. (The order of what is kept never changes;
--- if it did, the list is made anew.)
local function sync(parent, views, make, update)
	local want, order = {}, {}
	for i, v in ipairs(views) do want[v.id], order[v.id] = v.kind or "box", i end
	local kept, gone, last, sorted = {}, {}, 0, true
	for _, el in ipairs(parent.children) do
		local tags = el.tags
		if want[tags.id] == tags.kind then
			kept[#kept + 1] = el
			if order[tags.id] < last then sorted = false end
			last = order[tags.id]
		else
			gone[#gone + 1] = el
		end
	end
	if not sorted then
		parent.clear()
		kept = {}
	else
		for _, el in ipairs(gone) do el.destroy() end
	end
	local i = 1
	for k, v in ipairs(views) do
		local el = kept[i]
		if el and el.tags.id == v.id then
			i = i + 1
		else
			el = make(parent, v, k)
			el.tags = { id = v.id, kind = v.kind or "box" }
		end
		if el.tags.sig ~= v.sig then
			update(el, v)
			el.tags = { id = v.id, kind = v.kind or "box", sig = v.sig }
		end
		if v.rows then
			local unit = v.id
			sync(el.children[2], v.rows, function(p, r, at) return build_row(p, r, unit, at) end, function(row, r) update_row(row, r, unit) end)
		end
	end
end

local function build_box(parent, v, index)
	local box = parent.add{ type = "flow", direction = "vertical", index = index }
	box.style.vertical_spacing = 2
	box.style.bottom_margin = 6
	local head = G.row(box)
	local where = head.add{ type = "label", caption = "", style = "caption_label" }
	where.style.single_line = true
	where.style.maximal_width = 230
	local note = head.add{ type = "label", caption = "" }
	note.style.single_line = true
	note.style.maximal_width = 150
	head.add{ type = "empty-widget" }.style.horizontally_stretchable = true
	tool_button(head, "utility/add", text("add-tooltip"), G.act("mt_add", { unit = v.id }))
	tool_button(head, "utility/center", { "fork-me-iface-terminal.locate-tooltip" }, G.act("mt_locate", { unit = v.id }))
	tool_button(head, "utility/go_to_arrow", text("open-tooltip"), G.act("mt_open", { unit = v.id }))
	local rows = box.add{ type = "flow", direction = "vertical" }
	rows.style.vertical_spacing = 2
	return box
end

--- the tab's refresh (terminal.refresh, while the tab is shown)
function M.refresh(st, frame, net, index, why)
	local list = G.find(frame, "fork_me_mt_list")
	if not list then return end                              -- (a window built by another version)
	local below = terminal.prefs(index).maint_below == true
	local v = M.view(st, net, below, Names.names_of(index), why)
	local sig = { v.maintainers, v.resources, v.below, v.page, v.pages, tostring(below), tostring(why) }
	for _, b in ipairs(v.boxes) do
		sig[#sig + 1] = b.id .. "=" .. b.sig
		for _, r in ipairs(b.rows) do sig[#sig + 1] = r.id .. r.kind .. "=" .. r.sig end
	end
	sig = table.concat(sig, "\n")
	if st.mt_shown == sig then return end
	st.mt_shown = sig
	G.find(frame, "fork_me_mt_info").caption = text("info", v.maintainers, v.resources, v.below)
	G.find(frame, "fork_me_mt_page").caption = text("page", v.page, v.pages)
	local box = G.find(frame, "fork_me_mt_below")
	if box.state ~= below then box.state = below end
	local none = G.find(frame, "fork_me_mt_none")
	none.visible = #v.boxes == 0
	none.caption = text(not net and "no-network" or v.maintainers == 0 and "none" or "no-match")
	sync(list, v.boxes, build_box, update_head)
end

terminal.extra_tabs.maintainers = {
	build = build,
	opened = function(st) st.mt_shown, st.mt_keep, st.mt_edit = nil, nil, nil end,
	refresh = M.refresh,
}

--------------------------------------------------------------------------------
--- actions
--------------------------------------------------------------------------------

local function flying(player, why)
	player.create_local_flying_text{ text = why, create_at_cursor = true }
end

--- the player's terminal state while their terminal window is open and in reach, else nil
local function open_terminal(player)
	local st = state_of(player.index)
	local frame, name = G.window_of(player)
	if not (st and frame and name == "terminal" and not st.chest) then return nil end
	if not (st.entity and st.entity.valid and G.reachable(player, st.entity)) then return nil end
	return st
end

--- The maintainer `unit` when it is still there and in the network of the player's open terminal, and that terminal's state;
--- else nil after telling the player.
local function maintainer_of(player, unit)
	local st = open_terminal(player)
	if not st then return nil end
	local e = G.entity_by_unit(unit)
	local net = N.network_of(st.entity)
	if e and e.valid and N.kind_of(e.name) == "maintainer" and net and N.network_of(e) == net then return e, st end
	flying(player, { "fork-me-iface-terminal.not-in-network" })
	G.refresh_one(player)
	return nil
end

--- ... and its row `tags.row`, which must still keep `tags.key`
local function row_of(player, tags)
	local e, st = maintainer_of(player, tags.unit)
	if not e then return nil end
	local m = circuit.get_maintainer(e)
	local row = m and not m.circuit_all and m.rows[tags.row]
	if row and row.key == tags.key then return e, st, row end
	flying(player, text("changed"))
	G.refresh_one(player)
	return nil
end

--- a page, a filter: the list is asked anew
local function anew(st, page)
	st.mt_page, st.mt_keep, st.mt_edit = page, nil, nil
end

G.on("mt_below", function(event, player, el)
	if event.name ~= defines.events.on_gui_checked_state_changed then return end
	local st = open_terminal(player)
	if not st then return end
	terminal.prefs(player.index).maint_below = el.state or nil
	anew(st, 1)
	G.refresh_one(player)
end)

G.on("mt_page", function(event, player, el)
	if event.name ~= defines.events.on_gui_click then return end
	local st = open_terminal(player)
	if not st then return end
	anew(st, (st.mt_page or 1) + (el.tags.step or 0))
	G.refresh_one(player)
end)

--- the amount and the batch: typed, then Enter (issue #844: 5k, 64*5)
local function typed(field)
	return function(event, player, el)
		if event.name ~= defines.events.on_gui_text_changed and event.name ~= defines.events.on_gui_confirmed then return end
		local tags = el.tags
		local e, st, row = row_of(player, tags)
		if not e or (field == "amount" and row.circuit) then return end
		local n, confirmed = G.field_number(event, player, el)     -- (nil sets nothing)
		keep(st, tags.unit, tags.row)                          -- (an amount below the stock must not take the row away while it is typed)
		st.mt_edit = not confirmed and { unit = tags.unit, id = tags.row, field = field, key = tags.key } or nil
		if n then
			circuit.set_maintainer(e, nil, field == "amount" and n or nil, nil, tags.row, field == "batch" and n or nil)
		end
		if confirmed then
			G.show_number(el, circuit.get_maintainer(e).rows[tags.row][field])
			G.refresh_one(player)
		end
	end
end
G.on("mt_amount", typed("amount"))
G.on("mt_batch", typed("batch"))

local function clear_row(player, tags)
	local e, st = row_of(player, tags)
	if not e then return end
	st.mt_edit = nil
	circuit.set_maintainer(e, false, nil, nil, tags.row)
	G.refresh_one(player)
end

G.on("mt_clear", function(event, player, el)
	if event.name == defines.events.on_gui_click then clear_row(player, el.tags) end
end)

--- the picker (or the item in the hand) for row `row` that keeps `key`, or (nil, nil) for a new row
local function pick(player, st, e, row, key)
	st.mt_edit = nil
	picker.pick(player, { callback = "mt_target", data = { terminal = st.entity.unit_number, unit = e.unit_number, row = row, key = key },
		kinds = { item = true, fluid = true }, preset = picker.preset_of(key), quality = true })
end

G.on("mt_target", function(event, player, el)
	if event.name ~= defines.events.on_gui_click then return end
	if event.button == defines.mouse_button_type.right then clear_row(player, el.tags) return end
	local e, st = row_of(player, el.tags)
	if e then pick(player, st, e, el.tags.row, el.tags.key) end
end)

G.on("mt_add", function(event, player, el)
	if event.name ~= defines.events.on_gui_click then return end
	local e, st = maintainer_of(player, el.tags.unit)
	if e then pick(player, st, e) end
end)

--- the first row of a maintainer without a resource, nil when all have one
local function free_row(m)
	for i = 1, circuit.MAX_ROWS do
		if not (m.rows[i] and m.rows[i].key) then return i end
	end
	return nil
end

--- The window stays open below the picker, on this tab. The answer comes later: everything is checked again. A new row starts
--- with the amount and batch 0, not with what a row cleared before had.
picker.on_confirm("mt_target", function(player, data, choice)
	local open = open_terminal(player)
	if not (open and open.entity.unit_number == data.terminal) then return end
	local e, st, row
	if data.row then e, st = row_of(player, data) row = data.row
	else
		e, st = maintainer_of(player, data.unit)
		local m = e and circuit.get_maintainer(e)
		row = m and not m.circuit_all and free_row(m)
		if e and not row then flying(player, text("full")) end
	end
	if not (e and row) then return end
	local key = picker.key_of(choice, true)
	if key then
		if data.row then circuit.set_maintainer(e, key, nil, nil, row) else circuit.set_maintainer(e, key, 0, false, row, 0) end
		keep(st, data.unit, row)
	else
		flying(player, { "fork-me-gui.choice-refused" })
	end
	G.refresh_one(player)
end)

G.on("mt_locate", function(event, player, el)
	if event.name ~= defines.events.on_gui_click then return end
	local e = maintainer_of(player, el.tags.unit)
	if e then iterm.locate(player, e) end
end)

G.on("mt_open", function(event, player, el)
	if event.name ~= defines.events.on_gui_click then return end
	local e, st = maintainer_of(player, el.tags.unit)
	if e then G.open("maintainer", player, e, { via = st.entity.unit_number }) end
end)

--- the benchmark: what a refresh of the tab computes for a terminal, without the elements: the numbers of the whole network and the
--- rows of page `page` (`search`, `below`: the filters)
remote.add_interface("me-network-maintainer-tab", {
	view = function(entity, page, search, below)
		local net, why = terminal.network(entity)
		local st = { mt_page = page, filter = search, mt_search = search or "" }
		local v = M.view(st, net or N.network_of(entity), below == true, nil, why)
		local rows = 0
		for _, b in ipairs(v.boxes) do rows = rows + #b.rows end
		return { maintainers = v.maintainers, resources = v.resources, below = v.below, page = v.page, pages = v.pages,
			boxes = #v.boxes, rows = rows }
	end,
})

return M
