--------------------------------------------------------------------------------
--- The picker of the mod's windows (issue #94): a popup that chooses an item (with its quality) or a fluid, the way the
--- game's own picker does: the item groups as tabs, the items and fluids of the group below them, a row with the
--- qualities at the bottom and the green check at its right end (it is also what the game's confirm key does: "E" by
--- default). Factorio's picker for a mod's button (`choose-elem-button`) has no quality row, takes a choice at once and
--- cannot leave the virtual signals out (issues #69, #82), so this one is the mod's own.
---
--- A window opens it with `Picker.open(player, spec)` and gets the choice back through the callback named in the spec
--- (`Picker.on_confirm(name, fn)`; `fn(player, data, choice)`, `choice` = { kind = "item" or "fluid", name, quality,
--- temperature }). Issue #159: a fluid can be chosen with a temperature (a field in the bottom row, whole degrees; empty:
--- none, which a filter reads as every temperature and a level maintainer or a pattern output as the default one).
--- What an open picker knows lives in the frame's tags and the player's GUI. One thing is in `storage` (issue #800):
--- `storage.fork_me_picker_group[player_index]`, the name of the item group the player used last, so the next picker
--- for an empty slot opens on that tab. The table is made when the first group is remembered and every reader takes a
--- missing table or entry as "none" (a save from before it needs no migration); `M.forget_player` clears a removed
--- player's entry.
---
--- Closing: the frame is not the player's opened GUI (the window below it is). The game's close keys therefore close
--- that window; the hook `G.on_window_closed` turns that into "the picker closes" (Escape) or "the picker confirms"
--- (the confirm key's own event comes in the same tick, in either order).
--------------------------------------------------------------------------------

local G = require("scripts.fork-me-gui")
local Names = require("scripts.fork-me-names")
local N = require("scripts.fork-me-network")

local M = {}

M.NAME = "fork_me_picker"
local COLUMNS = 10
local MAX_SHOWN = 1500
local confirms = {}
--- issue #890: what a picker with `kinds.only = name` lists of the allowed kinds: name -> function(kind, name) -> boolean
M.only = {}

--- `fn(player, data, choice)` is called when a picker opened with `spec.callback == name` is confirmed
function M.on_confirm(name, fn) confirms[name] = fn end

--- The key of a choice (issue #70): an item (`with_quality`: "name@quality", normal quality as the plain name; else the
--- plain name, for the places that take no quality) or a fluid ("fluid/<name>", with a temperature
--- "fluid/<name>@<degrees>": issue #159); nil for anything else (another kind, an unknown name or quality), so a window
--- can set what it gets or refuse it.
function M.key_of(choice, with_quality)
	if type(choice) ~= "table" or type(choice.name) ~= "string" then return nil end
	if choice.kind == "fluid" then
		return prototypes.fluid[choice.name] and N.fluid_filter_key(choice.name, tonumber(choice.temperature)) or nil
	end
	if choice.kind ~= "item" or not prototypes.item[choice.name] then return nil end
	if not with_quality then return choice.name end
	local q = choice.quality or "normal"
	if not prototypes.quality[q] or (q ~= "normal" and not script.feature_flags.quality) then return nil end
	return q == "normal" and choice.name or (choice.name .. "@" .. q)
end

--- The preset of a key for `Picker.open` (an item with its quality, or a fluid; nil for no key)
function M.preset_of(key)
	if not key then return nil end
	if key:sub(1, 6) == "fluid/" then
		local name, deg = N.split_fluid_key(key)
		return { kind = "fluid", name = name, temperature = deg }
	end
	local name, q = key:match("^([^@#]+)@?([^#]*)")
	return { kind = "item", name = name, quality = (q and q ~= "") and q or "normal" }
end

--- the quality names an item can be chosen with, lowest first (empty without the quality mod: an item then has its
--- normal quality only)
function M.qualities()
	local out = {}
	if not script.feature_flags.quality then return out end
	for _, q in pairs(prototypes.quality) do
		if not q.hidden and not q.parameter then out[#out + 1] = q end
	end
	table.sort(out, function(a, b) return a.level < b.level end)
	for i, q in ipairs(out) do out[i] = q.name end
	return out
end

--- Issue #803: the quality one step from `current` in `qualities` (names, lowest first, as the quality row lists them):
--- up for a positive `delta`, down for a negative one. It stops at both ends (no wrap); a `current` the list does not
--- hold (a hidden quality, none) gives the first one; an empty list gives `current` back. Pure.
function M.cycle_quality(qualities, current, delta)
	local n = #qualities
	if n == 0 then return current end
	local at
	for i, name in ipairs(qualities) do
		if name == current then at = i break end
	end
	if not at then return qualities[1] end
	local step = delta > 0 and 1 or delta < 0 and -1 or 0
	return qualities[math.max(1, math.min(n, at + step))]
end

--- Issue #291: the quality buttons wrap in a table. With a mod that adds many qualities (Infinite Quality Tiers) one row of
--- them ran past the picker and the screen. As many columns as fit in the bottom row at the picker's width (COLUMNS
--- entries: 424 px) next to the label and the check (10 tool buttons of 30 px), or next to the temperature field as well
--- (5); the game's five qualities stay one row either way.
--- Issue #380: the rows had no limit, so a mod with a hundred qualities still made the picker taller than the screen. More
--- than QUALITY_ROWS rows go into a scroll pane of that height (the picker keeps its size, every quality is a scroll
--- away); one column fewer leaves room for its scroll bar.
local QUALITY_COLUMNS, QUALITY_COLUMNS_WITH_TEMPERATURE = 10, 5
local QUALITY_ROWS = 2
local QUALITY_BUTTON, QUALITY_SPACING = 28, 2          -- (the game's tool_button is 28 px high)
function M.quality_columns(n, temperature)
	local c = temperature and QUALITY_COLUMNS_WITH_TEMPERATURE or QUALITY_COLUMNS
	if n > c * QUALITY_ROWS then c = c - 1 end
	return math.max(1, math.min(n, c))
end

--- Issue #380: the quality row of the picker into `parent` (its bottom row): the label and the buttons of `qualities` (names,
--- lowest first) in a table, in a scroll pane of QUALITY_ROWS rows when they need more. Returns the table and the pane (nil
--- without one).
function M.add_quality_row(parent, qualities, with_temperature)
	parent.add{ type = "label", caption = { "fork-me-picker.quality" } }
	local columns = M.quality_columns(#qualities, with_temperature)
	local holder, pane = parent, nil
	if #qualities > columns * QUALITY_ROWS then
		pane = parent.add{ type = "scroll-pane", name = "fork_me_pk_q_pane", style = "naked_scroll_pane",
			horizontal_scroll_policy = "never", vertical_scroll_policy = "auto-and-reserve-space" }
		pane.style.maximal_height = QUALITY_ROWS * (QUALITY_BUTTON + QUALITY_SPACING) - QUALITY_SPACING
		holder = pane
	end
	local q = holder.add{ type = "table", name = "fork_me_pk_q", column_count = columns }   -- (issue #291: rows, not one long line)
	q.style.horizontal_spacing = QUALITY_SPACING
	q.style.vertical_spacing = QUALITY_SPACING
	for _, name in ipairs(qualities) do
		local proto = prototypes.quality[name]
		q.add{ type = "sprite-button", style = "tool_button", sprite = "quality/" .. name,
			tooltip = proto and proto.localised_name or name, tags = G.act("pk_quality", { quality = name }) }
	end
	return q, pane
end

--------------------------------------------------------------------------------
--- the catalog: what the picker lists, derived from the prototypes only (kept outside storage, made again after a load)
--------------------------------------------------------------------------------

local catalog

--- { { name, order, subs = { { name, order, list = { { kind, name, order } } } } } }: the groups, their subgroups and the
--- items and fluids of each, in the game's order (not hidden, not parameters)
local function catalog_of()
	if catalog then return catalog end
	local groups, by = {}, {}
	local function add(kind, proto)
		if proto.hidden or proto.parameter then return end
		local g, sg = proto.group, proto.subgroup
		if not (g and sg) then return end
		local gr = by[g.name]
		if not gr then
			gr = { name = g.name, order = g.order, subs = {}, by = {} }
			by[g.name] = gr
			groups[#groups + 1] = gr
		end
		local s = gr.by[sg.name]
		if not s then
			s = { name = sg.name, order = sg.order, list = {} }
			gr.by[sg.name] = s
			gr.subs[#gr.subs + 1] = s
		end
		s.list[#s.list + 1] = { kind = kind, name = proto.name, order = proto.order }
	end
	for _, p in pairs(prototypes.item) do add("item", p) end
	for _, p in pairs(prototypes.fluid) do add("fluid", p) end
	local function by_order(a, b)
		if a.order ~= b.order then return a.order < b.order end
		return a.name < b.name
	end
	table.sort(groups, by_order)
	for _, gr in ipairs(groups) do
		table.sort(gr.subs, by_order)
		for _, s in ipairs(gr.subs) do table.sort(s.list, by_order) end
	end
	catalog = groups
	return groups
end

--- the search text as the terminal's search takes it: lower case, spaces as dashes, matched against the prototype name
--- (issue #295: and as it is against the name the player sees, Names.matches)
local function normal(text)
	return ((text or ""):lower():gsub("%s+", "-"))
end

--- is the entry `e` one of the allowed kinds (`kinds` = { item = bool, fluid = bool, only = a name of M.only or nil })?
local function allowed(kinds, e)
	if not kinds[e.kind] then return false end
	local only = kinds.only and M.only[kinds.only]
	return not only or only(e.kind, e.name)
end

--- the groups that have an entry of an allowed kind
local function groups_for(kinds)
	local out = {}
	for _, g in ipairs(catalog_of()) do
		local has = false
		for _, s in ipairs(g.subs) do
			for _, e in ipairs(s.list) do
				if allowed(kinds, e) then has = true break end
			end
			if has then break end
		end
		if has then out[#out + 1] = g end
	end
	return out
end

--- the entries the picker lists: { { kind, name, group } } of the allowed kinds, in the game's order, whose name
--- contains the search text (issue #295: the prototype name, or the translated name of player `index`). `group` (a
--- name): only that group's. For tests and the window.
function M.entries(kinds, filter, group, index)
	local dashed, lower = Names.search(filter)
	local names = Names.names_of(index)
	local out = {}
	for _, g in ipairs(catalog_of()) do
		if group == nil or g.name == group then
			for _, s in ipairs(g.subs) do
				for _, e in ipairs(s.list) do
					if allowed(kinds, e) and Names.matches(names, e.kind, e.name, dashed, lower) then
						out[#out + 1] = { kind = e.kind, name = e.name, group = g.name }
					end
				end
			end
		end
	end
	return out
end

--- the names of the groups that list something of the allowed kinds
function M.group_names(kinds)
	local out = {}
	for i, g in ipairs(groups_for(kinds)) do out[i] = g.name end
	return out
end

--- the group an item or fluid is listed in
local function group_of(kind, name)
	local proto = (kind == "fluid" and prototypes.fluid or prototypes.item)[name]
	return proto and proto.group and proto.group.name or nil
end

--------------------------------------------------------------------------------
--- the group a picker opens on (issue #800)
--------------------------------------------------------------------------------

--- the group player `index` used last (nil: none yet, or a save from before issue #800)
function M.remembered(index)
	local m = storage.fork_me_picker_group
	return m and index and m[index] or nil
end

--- `group` is the one player `index` used last: a click on its tab, or a confirmed choice of that group
function M.remember(index, group)
	if not (index and type(group) == "string") then return end
	local m = storage.fork_me_picker_group
	if not m then
		m = {}
		storage.fork_me_picker_group = m
	end
	m[index] = group
end

--- on_player_removed (fork-me-terminal.lua; fork-me-gui.lua cannot require this module: it would be circular)
function M.forget_player(index)
	local m = storage.fork_me_picker_group
	if m and index then m[index] = nil end
end

--- The group a picker of `kinds` opens on: the group of `preset` ({ kind, name }: a filled slot, when its kind is allowed
--- and the prototype exists), else `last` (the remembered group) when this picker lists it (a fluid-only picker may not),
--- else the first group it lists (nil when it lists none). Pure: the prototypes and its arguments only.
function M.initial_group(kinds, preset, last)
	if type(preset) == "table" and kinds[preset.kind] then
		local g = group_of(preset.kind, preset.name)
		if g then return g end
	end
	local groups = groups_for(kinds)
	if last then
		for _, g in ipairs(groups) do
			if g.name == last then return last end
		end
	end
	return groups[1] and groups[1].name or nil
end

--------------------------------------------------------------------------------
--- the frame
--------------------------------------------------------------------------------

local function button_name(kind, name) return kind:sub(1, 1) .. "/" .. name end

--- the tags of the picker frame, changed in place (a LuaGuiElement's tags are a copy)
local function set_tags(frame, fields)
	local t = frame.tags
	for k, v in pairs(fields) do t[k] = v end
	frame.tags = t
	return t
end

local function picker_of(player)
	local frame = player.gui.screen[M.NAME]
	if frame and frame.valid then return frame end
	return nil
end

--- Issue #800: the quality the item buttons of the grid show in their corner (`sprite-button.quality`, as the game's own
--- picker does): the chosen one; nil for normal, for a picker without quality and in a game without qualities
local function badge_of(t)
	local q = t.quality
	if t.plain or not q or q == "normal" or not script.feature_flags.quality or not prototypes.quality[q] then return nil end
	return q
end

--- the item buttons of the grid show the chosen quality (after a click on another one)
local function show_quality(frame)
	local body = G.find(frame, "fork_me_pk_body")
	if not body then return end
	local badge = badge_of(frame.tags)
	for _, tbl in pairs(body.children) do
		if tbl.type == "table" then
			for _, b in pairs(tbl.children) do
				if b.name:sub(1, 2) == "i/" then b.quality = badge end      -- (button_name: an item's)
			end
		end
	end
end

--- the list of the chosen group, or of every group for a search text
local function fill(frame)
	local t = frame.tags
	local body = G.find(frame, "fork_me_pk_body")
	if not body then return end
	body.clear()
	local badge = badge_of(t)
	local filter, lower = Names.search(t.filter)
	local names = Names.names_of(frame.player_index)               -- (issue #295: the names the player sees)
	local shown, more = 0, false
	for _, g in ipairs(groups_for(t.kinds)) do
		if filter ~= "" or g.name == t.group then
			for _, s in ipairs(g.subs) do
				local tbl
				for _, e in ipairs(s.list) do
					if allowed(t.kinds, e) and Names.matches(names, e.kind, e.name, filter, lower) then
						if shown >= MAX_SHOWN then more = true break end
						shown = shown + 1
						tbl = tbl or body.add{ type = "table", column_count = COLUMNS, style = "filter_slot_table" }
						local b = tbl.add{ type = "sprite-button", name = button_name(e.kind, e.name), style = "slot_button",
							sprite = e.kind .. "/" .. e.name, tags = G.act("pk_item", { kind = e.kind, name = e.name }) }
						b.elem_tooltip = { type = e.kind, name = e.name }
						b.toggled = t.kind == e.kind and t.name == e.name
						if badge and e.kind == "item" then b.quality = badge end
					end
				end
				if more then break end
			end
		end
		if more then break end
	end
	if shown == 0 then
		body.add{ type = "label", caption = { "fork-me-picker.no-match" } }
	elseif more then
		body.add{ type = "label", caption = { "fork-me-picker.more", MAX_SHOWN } }
	end
end

--- the group tabs, the quality row and the green check follow the tags
local function sync(frame)
	local t = frame.tags
	local tabs = G.find(frame, "fork_me_pk_groups")
	if tabs then
		tabs.visible = normal(t.filter) == ""
		for _, b in pairs(tabs.children) do b.toggled = b.tags.group == t.group end
	end
	local q = G.find(frame, "fork_me_pk_q")
	if q then
		for _, b in pairs(q.children) do
			b.toggled = b.tags.quality == t.quality
			b.enabled = t.kind ~= "fluid"
		end
	end
	local temp = G.find(frame, "fork_me_pk_temp_row")
	if temp then temp.visible = t.kind == "fluid" end
	local ok = G.find(frame, "fork_me_pk_ok")
	if ok then ok.enabled = t.name ~= nil end
end

--- issue #295: a player's names arrived: an open picker lists by them
Names.on_done[#Names.on_done + 1] = function(player)
	local frame = picker_of(player)
	if frame then
		fill(frame)
		sync(frame)
	end
end

--- Open the picker for `player`. `spec`: { callback = a name given to on_confirm, data = what the callback gets back (plain
--- data), kinds = { item = bool, fluid = bool, only = a name of M.only: just what that lists } (what can be chosen), preset = { kind, name, quality } (what is chosen
--- at first, optional), quality = false (the place takes no quality: no quality row, the choice has none), title = a
--- LocalisedString }. Returns false when no kind is allowed.
function M.open(player, spec)
	M.close(player)
	Names.ensure(player)                                          -- (issue #295: the names for the search)
	local kinds = { item = spec.kinds.item and true or false, fluid = spec.kinds.fluid and true or false,
		only = spec.kinds.only }
	if not (kinds.item or kinds.fluid) then return false end
	local t = { callback = spec.callback, data = spec.data or {}, kinds = kinds, filter = "", quality = "normal",
		plain = spec.quality == false }
	local preset = spec.preset
	if preset and kinds[preset.kind] and (preset.kind == "fluid" and prototypes.fluid or prototypes.item)[preset.name] then
		t.kind, t.name, t.group = preset.kind, preset.name, group_of(preset.kind, preset.name)
		if preset.kind == "item" and preset.quality and prototypes.quality[preset.quality] then t.quality = preset.quality end
		if preset.kind == "fluid" and tonumber(preset.temperature) then t.temperature = math.floor(tonumber(preset.temperature) + 0.5) end
	end
	local groups = groups_for(kinds)
	--- issue #800: a filled slot opens on its group (t.group above), an empty one on the group the player used last
	t.group = M.initial_group(kinds, t.name and { kind = t.kind, name = t.name } or nil, M.remembered(player.index))

	local frame = player.gui.screen.add{ type = "frame", name = M.NAME, direction = "vertical", tags = t }
	local bar = frame.add{ type = "flow", direction = "horizontal" }
	bar.drag_target = frame
	bar.style.horizontal_spacing = 8
	bar.add{ type = "label", caption = spec.title or { "fork-me-picker.title" }, style = "frame_title", ignored_by_interaction = true }
	local drag = bar.add{ type = "empty-widget", style = "draggable_space_header", ignored_by_interaction = true }
	drag.style.horizontally_stretchable = true
	drag.style.height = 24
	drag.style.right_margin = 4
	bar.add{ type = "sprite-button", style = "frame_action_button", sprite = "utility/close",
		tooltip = { "gui.close-instruction" }, tags = G.act("pk_cancel") }
	local inner = frame.add{ type = "frame", style = "inside_shallow_frame_with_padding", direction = "vertical" }
	local content = inner.add{ type = "flow", direction = "vertical" }
	content.style.vertical_spacing = 6

	local top = G.row(content)
	top.add{ type = "label", caption = { "fork-me-picker.search" } }
	local search = top.add{ type = "textfield", name = "fork_me_pk_search", tags = G.search_act("pk_search") }
	search.style.width = 200
	local tabs = content.add{ type = "table", name = "fork_me_pk_groups", column_count = 6 }
	tabs.style.horizontal_spacing = 0
	tabs.style.vertical_spacing = 0
	for _, g in ipairs(groups) do
		local b = tabs.add{ type = "sprite-button", style = "filter_group_button_tab_slightly_larger", sprite = "item-group/" .. g.name,
			tooltip = prototypes.item_group[g.name] and prototypes.item_group[g.name].localised_name or g.name,
			tags = G.act("pk_group", { group = g.name }) }
		b.toggled = g.name == t.group
	end
	local body = content.add{ type = "scroll-pane", name = "fork_me_pk_body", direction = "vertical" }
	body.style.minimal_width = COLUMNS * 40 + 24
	body.style.maximal_height = 380
	body.style.minimal_height = 200
	body.style.horizontally_stretchable = true

	local bottom = G.row(content)
	local qualities = M.qualities()
	local with_temperature = spec.temperature ~= false and kinds.fluid
	local qpane
	if #qualities > 1 and not t.plain then
		_, qpane = M.add_quality_row(bottom, qualities, with_temperature)
	end
	if with_temperature then                                      -- issue #159: a fluid's temperature (optional)
		local row = bottom.add{ type = "flow", name = "fork_me_pk_temp_row", direction = "horizontal" }
		row.style.vertical_align = "center"
		row.add{ type = "label", caption = { "fork-me-picker.temperature" }, tooltip = { "fork-me-picker.temperature-tooltip" } }
		local f = row.add{ type = "textfield", name = "fork_me_pk_temp", text = t.temperature and tostring(t.temperature) or "",
			numeric = false, lose_focus_on_confirm = true, tooltip = G.number_tooltip({ "fork-me-picker.temperature-tooltip" }),
			tags = G.act("pk_temp") }
		f.style.width = 70
	end
	local gap = bottom.add{ type = "empty-widget" }
	gap.style.horizontally_stretchable = true
	bottom.add{ type = "sprite-button", name = "fork_me_pk_ok", sprite = "utility/check_mark", style = "item_and_count_select_confirm",
		tooltip = { "fork-me-picker.confirm" }, tags = G.act("pk_ok") }

	frame.auto_center = true
	fill(frame)
	sync(frame)
	--- issue #800: the chosen item or fluid in view (a group can be longer than the list is high)
	if t.name then
		local chosen = G.find(body, button_name(t.kind, t.name))
		if chosen and chosen.valid then body.scroll_to_element(chosen, "top-third") end
	end
	--- issue #380: the chosen quality in view when the row scrolls
	if qpane then
		for _, b in pairs(G.find(qpane, "fork_me_pk_q").children) do
			if b.toggled then qpane.scroll_to_element(b, "top-third") break end
		end
	end
	return true
end

--- Issue #803: the game's "Increase quality" / "Decrease quality" key in the picker `frame`: the chosen quality moves one
--- step in the quality row (its buttons are the list: M.qualities() in M.open), as a click on that button would, and the
--- button scrolls into view when the row is in a scroll pane (issue #380). Nothing happens in a picker without a quality
--- row (a place that takes none, a game with one quality), while a fluid is chosen (the buttons are disabled then) and at
--- the ends of the row. Returns the new quality, nil when nothing changed.
--- Issue #812: only with an empty cursor (`cursor_empty`; nil counts as empty): the keys are not taken from the game, which
--- changes the quality of the stack or ghost the cursor holds, and one notch must not change that and the picker (the rule
--- of the ME Terminal's filter, issue #804). A fluid held with the pipette key is no cursor item.
function M.step_quality(frame, delta, cursor_empty)
	if cursor_empty == false then return nil end
	local t = frame.tags
	local row = G.find(frame, "fork_me_pk_q")
	if t.plain or t.kind == "fluid" or not row then return nil end
	local names, buttons = {}, {}
	for i, b in ipairs(row.children) do
		names[i] = b.tags.quality
		buttons[names[i]] = b
	end
	local to = M.cycle_quality(names, t.quality, delta)
	if to == nil or to == t.quality then return nil end
	set_tags(frame, { quality = to })
	show_quality(frame)                                             -- (issue #800: the item buttons show it)
	sync(frame)
	local pane = G.find(frame, "fork_me_pk_q_pane")
	if pane and buttons[to] then pane.scroll_to_element(buttons[to], "in-view") end
	return to
end

--- Issue #380 (tests: the harness has no player): the quality row built into `frame`, a stand-in of the picker's frame made
--- by the caller (its tags as M.open sets them, a flow `bottom` in it), then a click on quality `chosen` as the button's
--- handler takes it. Returns { columns, buttons (names in order), pane = the pane's maximal height or nil, toggled (names) }.
function M.quality_view(frame, bottom, qualities, with_temperature, chosen)
	local q, pane = M.add_quality_row(bottom, qualities, with_temperature)
	sync(frame)
	if chosen then
		set_tags(frame, { quality = chosen })
		sync(frame)
	end
	local out = { columns = M.quality_columns(#qualities, with_temperature), buttons = {}, toggled = {}, pane = pane and pane.style.maximal_height,
		parent = pane and "pane" or "row" }
	for _, b in ipairs(q.children) do
		out.buttons[#out.buttons + 1] = b.tags.quality
		if b.toggled then out.toggled[#out.toggled + 1] = b.tags.quality end
	end
	return out
end

--- Issue #800 (tests: the harness has no player): the grid filled into `frame`, a stand-in of the picker's frame made by the
--- caller (its tags as M.open sets them, a scroll pane "fork_me_pk_body" in it), then a click on quality `chosen` as the
--- button's handler takes it. Returns { item = { [quality or "none"] = buttons }, fluid = the same }: what the buttons show.
function M.grid_view(frame, chosen)
	fill(frame)
	if chosen then
		set_tags(frame, { quality = chosen })
		show_quality(frame)
	end
	local out = { item = {}, fluid = {} }
	for _, tbl in ipairs(G.find(frame, "fork_me_pk_body").children) do
		for _, b in ipairs(tbl.children or {}) do
			local kind = b.tags and b.tags.kind
			if out[kind] then
				local q = b.quality or "none"
				out[kind][q] = (out[kind][q] or 0) + 1
			end
		end
	end
	return out
end

--- Issue #677: `choice` goes to the callback of a picker that `spec` would open (as M.open takes it), without opening one: a slot
--- clicked with an item in the cursor. Any picker of the player closes. False when no callback has that name.
function M.choose(player, spec, choice)
	local cb = confirms[spec.callback]
	if not cb then return false end
	M.close(player)
	cb(player, spec.data or {}, choice)
	return true
end

do
	--- the items of the cursor a slot never takes from it (tools: the picker opens instead)
	local TOOLS = { ["blueprint"] = true, ["blueprint-book"] = true, ["deconstruction-item"] = true, ["upgrade-item"] = true,
		["selection-tool"] = true, ["copy-paste-tool"] = true, ["spidertron-remote"] = true }
	local WIRES = { ["red-wire"] = true, ["green-wire"] = true, ["copper-wire"] = true }   -- (the wire tools of the shortcut bar)

	--- Issue #677 (AE2's ghost slots, a vanilla filter slot): the picker's choice a slot of `spec` (as M.open takes it) gets
	--- from what `player` holds: { kind = "item", name, quality (nil where the slot takes none), cursor = true } for an item in
	--- the cursor or (issue #754) a ghost of one, as the game's pipette key leaves it for an item the player does not carry;
	--- { kind = "fluid", name, temperature, cursor = true } for the held fluid (issue #754, G.held_fluid) when the slot takes
	--- fluids. Nil (an empty hand, a tool or a blueprint in the cursor, a wire being dragged, a slot that takes neither) for the
	--- picker. The cursor stays as it is; an item in it lets a held fluid go (the hand has something else now).
	function M.cursor_choice(player, spec)
		local kinds = spec.kinds or {}
		if player.drag_target then return nil end
		local stack = player.cursor_stack           -- (a ghost or a library blueprint in the cursor: an empty stack)
		if stack and stack.valid_for_read then
			G.set_held(player, nil)
			if not kinds.item or TOOLS[stack.type] or WIRES[stack.name] or not prototypes.item[stack.name] then return nil end
			return { kind = "item", name = stack.name, quality = spec.quality ~= false and stack.quality.name or nil, cursor = true }
		end
		local ghost = player.cursor_ghost
		if ghost then
			G.set_held(player, nil)
			local name = type(ghost.name) == "string" and ghost.name or ghost.name.name
			local proto = prototypes.item[name]
			if not kinds.item or not proto or TOOLS[proto.type] then return nil end
			local q = ghost.quality
			q = q and (type(q) == "string" and q or q.name) or "normal"
			return { kind = "item", name = name, quality = spec.quality ~= false and q or nil, cursor = true }
		end
		local key = kinds.fluid and G.held_fluid(player)
		if key then
			local name, deg = N.split_fluid_key(key)
			if prototypes.fluid[name] then return { kind = "fluid", name = name, temperature = deg, cursor = true } end
		end
		return nil
	end
end

--- Issue #677: a key slot's left click: with an item in the cursor (issue #754: or its ghost, or a held fluid) the slot takes
--- it (the picker's callback, as if it was chosen there: what the slot refuses is refused as a choice of the picker), else
--- the picker opens as before
function M.pick(player, spec)
	local choice = M.cursor_choice(player, spec)
	if choice and M.choose(player, spec, choice) then return end
	M.open(player, spec)
end

function M.close(player)
	local frame = player.gui.screen[M.NAME]
	if frame and frame.valid then frame.destroy() end
end

--- The green check: what is chosen goes to the callback and the picker closes. Nothing chosen: it only closes.
function M.confirm(player)
	local frame = picker_of(player)
	if not frame then return false end
	local t = frame.tags
	local cb, choice = confirms[t.callback], nil
	if t.name then
		choice = { kind = t.kind, name = t.name, quality = t.kind == "item" and not t.plain and t.quality or nil,
			temperature = t.kind == "fluid" and t.temperature or nil }
	end
	local data = t.data
	frame.destroy()
	--- issue #800: the group of what was chosen is the one used last (a choice found through the search counts too)
	if choice then M.remember(player.index, group_of(choice.kind, choice.name)) end
	if cb and choice then cb(player, data, choice) end
	return true
end

--------------------------------------------------------------------------------
--- actions of its elements
--------------------------------------------------------------------------------

G.on("pk_group", function(event, player, el)
	if event.name ~= defines.events.on_gui_click then return end
	local frame = picker_of(player)
	if not frame then return end
	set_tags(frame, { group = el.tags.group })
	M.remember(player.index, el.tags.group)                         -- (issue #800: the next picker opens on it)
	fill(frame)
	sync(frame)
end)

G.on("pk_item", function(event, player, el)
	if event.name ~= defines.events.on_gui_click then return end
	local frame = picker_of(player)
	if not frame then return end
	local t = frame.tags
	if t.name then
		local old = G.find(frame, button_name(t.kind, t.name))
		if old and old.valid then old.toggled = false end
	end
	el.toggled = true
	set_tags(frame, { kind = el.tags.kind, name = el.tags.name })
	sync(frame)
end)

G.on("pk_quality", function(event, player, el)
	if event.name ~= defines.events.on_gui_click then return end
	local frame = picker_of(player)
	if not frame then return end
	set_tags(frame, { quality = el.tags.quality })
	show_quality(frame)                                             -- (issue #800: the item buttons show it)
	sync(frame)
end)

--- the search text (by name, as the terminal's search); Enter takes the chosen element in
G.on("pk_search", function(event, player, el)
	local frame = picker_of(player)
	if not frame then return end
	if event.name == defines.events.on_gui_confirmed then
		if frame.tags.name then M.confirm(player) end
		return
	end
	if event.name ~= defines.events.on_gui_text_changed then return end
	set_tags(frame, { filter = el.text })
	fill(frame)
	sync(frame)
end)

--- issue #159: the temperature field (empty: none); Enter takes the chosen fluid in
G.on("pk_temp", function(event, player, el)
	local frame = picker_of(player)
	if not frame then return end
	if event.name ~= defines.events.on_gui_text_changed and event.name ~= defines.events.on_gui_confirmed then return end
	--- (issue #844: `5k`, `300+15`; an unfinished text keeps the temperature, an invalid one on Enter gives way to it)
	local t = frame.tags
	local confirmed = event.name == defines.events.on_gui_confirmed
	if el.text:match("^%s*$") then
		t.temperature = nil
	else
		local n = G.field_number(event, player, el, { negative = true })
		if n == nil then
			if confirmed then el.text = t.temperature and tostring(t.temperature) or "" end
			return
		end
		t.temperature = n
	end
	frame.tags = t
	if confirmed then
		el.text = t.temperature and tostring(t.temperature) or ""
		if t.name then M.confirm(player) end
	end
end)

G.on("pk_ok", function(event, player)
	if event.name ~= defines.events.on_gui_click then return end
	M.confirm(player)
end)

G.on("pk_cancel", function(event, player)
	if event.name ~= defines.events.on_gui_click then return end
	M.close(player)
end)

--------------------------------------------------------------------------------
--- the close keys and the confirm key
---
--- The picker is a screen frame next to the ME window, which is the player's opened GUI, so Escape and "E" both close
--- that window. A window that is closed while a picker is open stays open instead (the game's rule: the popup goes
--- first): the picker is hidden and marked with the tick. Escape ends there (a hidden picker of an earlier tick is
--- removed with the next close or the next refresh); the confirm key (a custom input linked to the game's "confirm-gui",
--- fired in the same tick, before or after the close) takes the hidden or the shown picker's choice in.
--------------------------------------------------------------------------------

--- G.on_window_closed hook: the ME window was closed. True when it was for the picker (the window stays).
G.on_window_closed(function(player, window)
	local frame = picker_of(player)
	if frame then
		if frame.visible or frame.tags.cancel_tick == game.tick then
			G.focus(player, window)                      -- (the window is the opened GUI again)
			if frame.visible then
				frame.visible = false
				set_tags(frame, { cancel_tick = game.tick })
			end
			return true
		end
		frame.destroy()                                  -- a picker hidden by an earlier close: this close is the window's
	end
	if window.tags.keep_tick == game.tick then          -- the confirm key just took a picker in: the window stays
		G.focus(player, window)
		return true
	end
	return false
end)

script.on_event("fork-me-picker-confirm", function(event)
	local player = game.get_player(event.player_index)
	--- issue #953: "E" closes the Factoriopedia in front of the window (a GUI, and none of ours, under the cursor); without it
	--- the game opens the character's window next (G.pedia_other_gui)
	if player and event.in_gui and event.element == nil then G.pedia_close_key(player, false) end
	local frame = player and picker_of(player)
	if not frame then return end
	if not (frame.visible or frame.tags.cancel_tick == game.tick) then return end
	local window = G.window_of(player)
	if window and window.valid then
		local wt = window.tags
		wt.keep_tick = game.tick
		window.tags = wt
		G.focus(player, window)
	end
	M.confirm(player)
end)

--- Issue #803: the game's quality keys (custom inputs linked to "cycle-quality-up" / "cycle-quality-down", Alt + mouse
--- wheel by default, not consumed: the game's own cycling goes on) step the quality of the shown picker. A picker that
--- Escape hid does not count. Issue #812: with something in the cursor the shown picker stays as it is (the key is the
--- game's then), and the terminal's filter behind it is not stepped either.
--- Issue #804: with no picker shown the keys go to `M.on_quality_key(player, delta)` when a module set it (the ME
--- Terminal's quality filter; it requires this module, so it registers here instead of the other way round).
M.on_quality_key = nil
for name, delta in pairs({ ["fork-me-picker-quality-up"] = 1, ["fork-me-picker-quality-down"] = -1 }) do
	script.on_event(name, function(event)
		local player = game.get_player(event.player_index)
		local frame = player and picker_of(player)
		if frame and frame.visible then
			M.step_quality(frame, delta, player.is_cursor_empty())
		elseif player and M.on_quality_key then
			M.on_quality_key(player, delta)
		end
	end)
end

--- Issue #873: whether the search key is the mod's to take. The key is linked to the game's "focus-search" without
--- consuming it, and the mod must only take it while its window is the GUI in front. Factorio 2.1 tells a script neither that
--- the Factoriopedia is open nor which element has the text focus: the Factoriopedia has no defines.gui_type and leaves
--- `player.opened` (our window) as it is. So the rule is the safest one the API allows, rather a missed focus than a stolen
--- one:
---   * `ours`: the ME window is the player's opened GUI (`player.opened`; the picker is not opened itself, it sits next
---     to its window and counts through it).
---   * `in_gui`, `over_ours` (CustomInputEvent.in_gui and .element): a cursor over a GUI that is not the mod's window or
---     picker (the Factoriopedia, any other GUI on top) means that GUI is the one the player works in; the key is left
---     to it. A cursor over the world or over the mod's window takes the key.
--- Seen in the game (2.1.28, issue #953): `element` is set over every part of an ME window (labels, slots, the empty parts of
--- a frame, a scroll pane or a flow, the inventory pane), and nil over a GUI of the game, also where it hides our elements.
--- (2.1.25 left it nil over the empty parts, issue #876.) While the Factoriopedia is open `in_gui` is true everywhere, also
--- with the cursor over the world.
--- Leaving the key alone is not enough: as long as a script's GUI is `player.opened`, the game does not give the key to the
--- Factoriopedia either, with or without the text focus in our field. So the window is released while the Factoriopedia
--- is in front (G.release): when the mod opens it (Alt + click on a slot, issue #954) and when the player opens it from an item
--- or entity under the mouse (scripts/fork-me-pedia.lua). What the API does not tell is that it was opened without one, by its
--- button in the tool bar: the first Ctrl + F then only releases the window and the second one works.
function M.takes_search_key(ours, in_gui, over_ours)
	if not ours then return false end
	if in_gui and not over_ours then return false end
	return true
end

--- How long the window stays released after a search key that was not the mod's when nothing else says that the Factoriopedia is
--- open: the GUI under the mouse can be the game's tool bar as well, and Escape must close the ME window then
local SEARCH_TICKS = 600

--- Focus the search field of the player's open ME picker, else of the open ME window, and select its text so that
--- typing replaces the old search (issue #148). Returns true when a field was focused. The picker sits on top of its
--- window, so it comes first; a hidden picker (Escape) does not count. Issue #874: the field is the one tagged with
--- G.SEARCH_TAG (G.search_field), so every ME window with a search field has it (the ME Terminal, the wireless terminal,
--- the ME Chest, the ME Interface Terminal). `event` (the key's CustomInputEvent, optional) decides with
--- M.takes_search_key whether the key is the mod's (issue #873).
function M.focus_search(player, event)
	local window = G.window_of(player)
	local released = G.is_released(player, window)
	if not (window and (player.opened == window or released)) then return false end
	local frame = picker_of(player)
	if frame and not frame.visible then frame = nil end
	if event then
		local el = event.element
		local over_ours = G.is_below(el, window) or (frame ~= nil and G.is_below(el, frame))
		--- the mouse still over the slot that opened the Factoriopedia, which does not cover it (issue #953)
		if released and over_ours then
			local _, name = G.shown_prototype(el)
			if G.is_pedia_slot(player, name) then over_ours = false end
		end
		if not M.takes_search_key(true, event.in_gui, over_ours) then
			if event.in_gui and (el == nil or released) then
				local due = window.tags.pedia
				G.release(player, { ticks = (not released or due > 0) and SEARCH_TICKS or nil, key = window.tags.pedia_key, search = released or nil })
			end
			return false
		end
	end
	G.retake(player)
	local field = frame and G.search_field(frame) or G.search_field(window)
	if not (field and field.valid) then return false end
	field.focus()
	field.select_all()
	return true
end

script.on_event("fork-me-focus-search", function(event)
	local player = game.get_player(event.player_index)
	if player then M.focus_search(player, event) end
end)

return M
