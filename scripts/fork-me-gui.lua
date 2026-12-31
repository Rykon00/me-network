--------------------------------------------------------------------------------
--- FORK AE2: SHARED GUI OF THE ME WINDOWS (issue #68, step R3; docs/ME-REWORK.md, "GUIs (R3)")
---   * One window style: a screen frame with a title bar (caption, drag handle, close button) and a light
---     content frame, opened as the player's `opened` GUI (E and Escape close it like any window).
---   * Amounts are formatted with k/M/G everywhere (items and fluids): fmt().
---   * Routing: an element that acts carries the tag `fork_me_act` (an action name) and its data in its tags;
---     the modules register their actions with on(name, fn) at load time, and the terminal module sends every
---     GUI event of the mod to dispatch(). Windows are registered with window(name, def): def.open(player,
---     entity), def.refresh(player, frame) for the bounded refresh of open windows, def.entities (names whose
---     click opens it). open_entity() is called by the open key (simple entities have no vanilla GUI) and by
---     on_gui_opened (lamps, combinators, tanks, containers: the vanilla window is replaced at once).
---   * Issue #28, since issue #542 with Factorio 2.1's GUI element `inventory` (docs/ME-REWORK.md "Windows with the
---     player's inventory"): every window is one frame with the player's real inventory on the left (the pane: an
---     `inventory` element bound to it, drawn and clicked by the game: pick up, put down, swap, half a stack, the tooltips)
---     and the ME content on the right. The game raises on_gui_inventory_action for what it cannot do itself: shift +
---     click sends the stack to the block (the window's `shift`), control + click every stack of the item
---     (inventory_action). The block's slots in the content are buttons (block_click: the window's `click` refuses a
---     wrong item before anything moves).
--- State: what a window shows lives in its elements' tags; nothing of the pane is kept.
--------------------------------------------------------------------------------

local M = {}

local actions = {}          -- action name -> function(event, player, element)
local windows = {}          -- window name -> { refresh, open }
local openers = {}          -- entity name or ME kind (scripts/fork-me-network.lua kind_of) -> function(player, entity)
local REFRESH_MAX = 30      -- open windows refreshed per step (one per player at most: player.opened)

--------------------------------------------------------------------------------
--- entities by unit number
--------------------------------------------------------------------------------

--- The entity of an ME window by its unit number. game.get_entity_by_unit_number returns nil for most entity
--- types (simple entities, lamps, containers, ...: every ME block), so the ME graph's node registry
--- (storage.fork_me_net.nodes) is asked first, then the lookups of the blocks that are no graph nodes (the ME Cell
--- Workbench: entity_lookup). A block with a window that neither finds gets an empty window that the next refresh
--- closes; the runtime test "ME partitions and windows" checks every block of its map.
local lookups = {}          -- function(unit) -> entity or nil

function M.entity_lookup(fn) lookups[#lookups + 1] = fn end

function M.entity_by_unit(unit)
	if not unit then return nil end
	--- (an ME Controller another mod moved has a new unit number: scripts/fork-me-move.lua keeps the old one as a forward)
	local moved = storage.fork_me_move and storage.fork_me_move.units
	local hops = 0
	while moved and moved[unit] and hops < 64 do
		unit = moved[unit]
		hops = hops + 1
	end
	local s = storage.fork_me_net
	local node = s and s.nodes and s.nodes[unit]
	if node and node.entity and node.entity.valid then return node.entity end
	local marked = s and s.decon and s.decon[unit]          -- (a member out of the graph for its deconstruction mark)
	if marked and marked.valid then return marked end
	for _, fn in ipairs(lookups) do
		local found = fn(unit)
		if found and found.valid then return found end
	end
	local e = game.get_entity_by_unit_number(unit)
	if e and e.valid then return e end
	return nil
end

--------------------------------------------------------------------------------
--- formatting
--------------------------------------------------------------------------------

--- "999", "12.3", "1.2k", "12k", "123k", "1.2M", ..., "1.2G"
function M.fmt(n)
	n = tonumber(n) or 0
	local neg = n < 0
	if neg then n = -n end
	local out
	if n < 1000 then
		out = n == math.floor(n) and string.format("%d", n) or string.format("%.1f", n)
	else
		local units = { "k", "M", "G", "T" }
		local i = 0
		while n >= 1000 and i < #units do n = n / 1000 i = i + 1 end
		out = (n < 10 and string.format("%.1f", math.floor(n * 10) / 10) or string.format("%d", math.floor(n))) .. units[i]
	end
	return (neg and "-" or "") .. out
end

--- a power in W as the game writes it: "950 W", "124 kW", "1.9 MW" (issue #149)
function M.fmt_power(w)
	w = tonumber(w) or 0
	local units = { "W", "kW", "MW", "GW", "TW" }
	local i = 1
	while w >= 1000 and i < #units do w = w / 1000 i = i + 1 end
	local text = w == math.floor(w) and string.format("%d", w) or string.format("%.1f", w)
	return text .. " " .. units[i]
end

--------------------------------------------------------------------------------
--- number input (issue #844: SI suffixes and arithmetic, as in the vanilla number fields)
--------------------------------------------------------------------------------

local SUFFIX = { k = 1e3, K = 1e3, m = 1e6, M = 1e6, g = 1e9, G = 1e9, b = 1e9, B = 1e9 }

--- The number a field's text stands for, or nil (empty, unfinished or invalid): `5k` 5000, `1.5M` 1500000, `2G` and `2b`
--- 2e9 (case-insensitive, mega is M or m, there is no milli), and `+ - * / ^ ( )` between them (`64*5`, `16k/4`,
--- `(3+2)*50`, `2^10`), evaluated by the game (helpers.evaluate_expression, never `load`). `opts` = { decimal = keep a
--- fraction (else rounded to a whole number), negative = a result below 0 is allowed (else nil), min, max = clamped }.
function M.parse_number(text, opts)
	if type(text) ~= "string" then return nil end
	opts = opts or {}
	local s = text:match("^%s*(.-)%s*$")
	if s == "" or #s > 100 or s:find("[^%w%s%.%+%-%*/%^%(%)]") then return nil end
	local bad = false
	--- a number and the letters right behind it: none, or one suffix
	s = s:gsub("([%d%.]+)(%a*)", function(digits, letters)
		if not tonumber(digits) then bad = true return "" end
		if letters == "" then return digits end
		local f = SUFFIX[letters]
		if not f then bad = true return "" end
		return "(" .. digits .. "*" .. string.format("%d", f) .. ")"
	end)
	if bad or s:find("%a") then return nil end              -- (a letter without a number in front of it)
	local ok, v = pcall(helpers.evaluate_expression, s)
	if not ok or type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return nil end
	if not opts.decimal then v = math.floor(v + 0.5) end
	if v < 0 and not opts.negative then return nil end
	if opts.min and v < opts.min then v = opts.min end
	if opts.max and v > opts.max then v = opts.max end
	if v == 0 then v = 0 end                                 -- (no -0)
	return v
end

--- a stored number as a field shows it: a whole number written out (5000, not 5k), a fraction as Lua writes it
function M.number_text(v)
	v = tonumber(v) or 0
	if v == math.floor(v) and math.abs(v) < 2 ^ 53 then return string.format("%d", v) end
	return tostring(v)
end

--- Issue #844: a number field's text event: the number to set, or nil (the handler then sets nothing: an unfinished text
--- while it is typed, an invalid one on confirm, which says so); and true when it is the confirm (Enter), after which the
--- handler shows the stored value (M.show_number). `opts` as M.parse_number takes them.
function M.field_number(event, player, el, opts)
	local confirmed = event.name == defines.events.on_gui_confirmed
	if not confirmed and event.name ~= defines.events.on_gui_text_changed then return nil, false end
	local n = M.parse_number(el.text, opts)
	if n == nil and confirmed and player and player.create_local_flying_text then
		player.create_local_flying_text{ text = { "fork-me-gui.number-invalid" }, create_at_cursor = true }
	end
	return n, confirmed
end

--- the field shows `value` (after a confirm: what was stored, `5k` as 5000; an invalid text gives way to it)
function M.show_number(el, value)
	if el and el.valid and value ~= nil then el.text = M.number_text(value) end
end

--- a number field's tooltip: `tooltip` (nil: none) and the line about suffixes and arithmetic
function M.number_tooltip(tooltip)
	if tooltip == nil then return { "fork-me-gui.number-input" } end
	return { "", tooltip, "\n", { "fork-me-gui.number-input" } }
end

--------------------------------------------------------------------------------
--- building blocks
--------------------------------------------------------------------------------

--- breadth first search for a named element below `root`
function M.find(root, name)
	local queue, i = { root }, 1
	while queue[i] do
		for _, child in pairs(queue[i].children) do
			if child.name == name then return child end
			queue[#queue + 1] = child
		end
		i = i + 1
	end
end

--- tags for an acting element: { fork_me_act = act, ...data }
function M.act(act, data)
	local t = { fork_me_act = act }
	for k, v in pairs(data or {}) do t[k] = v end
	return t
end

--- Issue #874: the search field that the search key (Ctrl + F, scripts/fork-me-picker.lua M.focus_search) focuses carries
--- this tag, so no window's field name is written down there: a new window with a search field takes `M.search_act`.
M.SEARCH_TAG = "fork_me_search_field"

--- tags for a search field: M.act plus the search tag
function M.search_act(act, data)
	local t = M.act(act, data)
	t[M.SEARCH_TAG] = true
	return t
end

--- issue #874: the first shown search field below `root` (breadth first; a hidden element hides its children), or nil
function M.search_field(root)
	if not (root and root.valid and root.visible ~= false) then return nil end
	local queue, i = { root }, 1
	while queue[i] do
		for _, child in pairs(queue[i].children) do
			if child.visible ~= false then                   -- (`~= false`: the tests' stand-in elements may leave it out)
				if child.type == "textfield" and child.enabled ~= false and child.tags[M.SEARCH_TAG] then return child end
				queue[#queue + 1] = child
			end
		end
		i = i + 1
	end
	return nil
end

--- issue #873: true when `el` is one of the mod's elements below the screen frame `root` (or `root` itself)
function M.is_below(el, root)
	if not (el and el.valid and root and root.valid) then return false end
	while el do
		if el == root then return true end
		el = el.parent
	end
	return false
end

--------------------------------------------------------------------------------
--- windows: one screen frame; issue #28: with the player's inventory on the left (the pane; issue #542: the game's
--- own `inventory` element)
--------------------------------------------------------------------------------

local PANE_COLUMNS = 10
local PANE_HEIGHT = 600

--- Issue #469: the height in GUI pixels that a part of a window may take on the player's screen: the screen's height at its
--- UI scale (display_resolution over display_scale) less `reserve` for the rest of the window, at most `max` (nil: no limit)
--- and at least `min`
function M.fit_height(player, reserve, max, min)
	local ok, h = pcall(function() return player.display_resolution.height / player.display_scale end)
	h = (ok and type(h) == "number") and math.floor(h - reserve) or max or min
	if max and h > max then h = max end
	if h < min then h = min end
	return h
end

--- Issue #943: the game centres a window when it opens; one that grows later grows downwards only. Moves the window up when
--- `height` GUI pixels from its top end below the player's screen; the title bar stays on the screen.
function M.keep_on_screen(player, frame, height)
	local at = frame.location
	local ok, screen, scale = pcall(function() return player.display_resolution.height, player.display_scale end)
	if not (ok and type(screen) == "number" and at) then return end
	local y = math.max(0, math.floor(screen - height * scale))
	if (at.y or at[2]) > y then frame.location = { x = at.x or at[1], y = y } end
end

--------------------------------------------------------------------------------
--- Issues #176 and #177: in remote view (a space platform: defines.controllers.remote) the hand holds nothing and
--- player.get_main_inventory() is nil. The pane then shows the character's inventory (player_inventory) with the game's
--- cursor handling off: every click on a stack sends it to the block as if shift were held (inventory_action), and what
--- is taken out of a block goes into that inventory with a flying text (hand hands the windows their cursor, inventory
--- and "remote"). Without an inventory nothing moves and the window says why. give_back never spills from remote view:
--- what has no place is parked (storage.fork_me_gui_parked[player_index]) and returned by return_parked.
--- Issue #950: the character's inventory is there only when the character reaches the window's block, or through a wireless
--- terminal (M.inventory_access, the one place of that rule); else the window is as without an inventory.
--------------------------------------------------------------------------------

local PARK_SLOTS = 20

--- the player's open ME window (or nil), and its name
function M.window_of(player)
	local frame = player.gui.screen.fork_me_window
	if frame and frame.valid then return frame, frame.tags.fork_me_window end
	return nil
end

--- Issue #639: the flow of a window's circuit and logistic network panel (right of the window; G.open_window)
function M.side_of(frame)
	return frame and frame.valid and frame.fork_me_side or nil
end

--- make the player's ME window the opened GUI again (the picker keeps a window open on the close keys)
function M.focus(player, frame)
	if player.opened ~= frame then player.opened = frame end
end

--------------------------------------------------------------------------------
--- Issues #953 and #954: the Factoriopedia on top of an ME window
---
--- Measured in the game (2.1.28): while a script's GUI is `player.opened`, the game's search key (Ctrl + F) never reaches
--- the Factoriopedia on top of it, whatever mod the GUI is from and whether or not a field in it has the text focus. With
--- `player.opened` nil it does. Letting go of it in the key's own event is too late for that key press; it works from the
--- next one on. The Factoriopedia, its search and the ME window stay as they are when `opened` changes under them. So the ME
--- window is *released* while the Factoriopedia is in front: it stays on the screen and is refreshed, but it is not the
--- opened GUI (M.release). The game does not tell when the Factoriopedia closes, so the window becomes the opened GUI again
--- (M.retake) with the first sign that the player is back at it: a click, a text or another event of its elements, the mouse
--- over one of them, Escape or "E" (both close the Factoriopedia, with the window opened or released), or the search key
--- with the cursor over the world (while the Factoriopedia is open every point of the screen counts as a GUI).
--- The state is in the window's tags, so it is saved, the same for every player of a game and gone with the window:
---   pedia        the tick at which the window takes itself back (0: never)
---   pedia_key    the slot the Factoriopedia was opened from ("item/iron-plate"): the mouse still over it is no sign
---   pedia_click  the tick of that key press, whose mouse click the slot must not take (M.is_pedia_click)
---   pedia_search the search key went to the Factoriopedia: the next Escape closes its search, not the Factoriopedia
--------------------------------------------------------------------------------

local PEDIA_CLICK_TICKS = 300        -- how long an Alt + click may be held
local confirm_tick = {}              -- [player index] = the tick "E" gave the window back (read in the same tick only)
local releasing = false              -- true only inside M.release (on_gui_closed is raised within it)

local function set_pedia(frame, values)
	local t = frame.tags
	for _, name in ipairs{ "pedia", "pedia_key", "pedia_click", "pedia_search" } do t[name] = values[name] end
	frame.tags = t
end

--- the item, fluid or other prototype an element of an ME window shows, and its name as "item/iron-plate"; nil for an element
--- that shows none (its data is what M.slot, M.render_slot and the picker give it: the fluid tag, else the game's tooltip)
function M.shown_prototype(el)
	if not (el and el.valid) then return nil end
	local kind, name
	local fluid = el.tags and el.tags.fork_me_fluid
	local tip = el.elem_tooltip
	if fluid then
		local _, of = M.fluid_label(fluid)
		kind, name = "fluid", of
	elseif tip and tip.name then
		kind, name = tip.type == "item-with-quality" and "item" or tip.type, tip.name
	end
	if kind ~= "item" and kind ~= "fluid" then return nil end
	local proto = prototypes[kind][name]
	if not proto then return nil end
	return proto, kind .. "/" .. name
end

--- Every element of the window below `root` tells when the mouse comes over it, not only the slots. Set when a window is
--- released, so an open window as such raises no more events than before (the game raises none for frames, flows and panes).
local function watch_mouse(root)
	local queue, i = { root }, 1
	while queue[i] do
		for _, child in pairs(queue[i].children) do
			if not child.raise_hover_events then child.raise_hover_events = true end
			queue[#queue + 1] = child
		end
		i = i + 1
	end
end

--- the player's ME window is released: on the screen, but not the opened GUI
function M.is_released(player, frame)
	return frame ~= nil and frame.valid and frame.tags.pedia ~= nil and player.opened == nil
end

--- The Factoriopedia (or another GUI of the game) is in front of the player's ME window: the window is no longer the opened
--- GUI. `opts`: { ticks = take it back after so many ticks, key = the slot's name, click = true: opened by a click on that slot,
--- search = true }. True when the window is released.
function M.release(player, opts)
	local frame = M.window_of(player)
	if not (frame and (player.opened == frame or M.is_released(player, frame))) then return false end
	opts = opts or {}
	set_pedia(frame, { pedia = opts.ticks and game.tick + opts.ticks or 0, pedia_key = opts.key,
		pedia_click = opts.click and game.tick or nil, pedia_search = opts.search })
	if player.opened == frame then
		watch_mouse(frame)
		if player.gui.screen.fork_me_picker then watch_mouse(player.gui.screen.fork_me_picker) end
		releasing = true
		player.opened = nil
		releasing = false
	end
	return true
end

--- the player is back at their ME window: it is the opened GUI again (nothing happens when it was not released)
function M.retake(player)
	local frame = M.window_of(player)
	if not (frame and frame.tags.pedia) then return false end
	set_pedia(frame, {})
	if player.opened ~= nil then return false end
	player.opened = frame
	return true
end

--- the slot `name` ("item/iron-plate") is the one the Factoriopedia in front of the player's released window was opened from
function M.is_pedia_slot(player, name)
	local frame = M.window_of(player)
	return name ~= nil and frame ~= nil and frame.tags.pedia_key == name
end

--- The mouse click of the key press that opened the Factoriopedia (Alt + left click by default): the game sends it to the slot as
--- well, which must not take anything then. With another key than a click there is none; a later click on the slot is a real one.
function M.is_pedia_click(event, player, el)
	if event.name ~= defines.events.on_gui_click then return false end
	local frame = M.window_of(player)
	local at = frame and frame.tags.pedia_click
	if not at or not (event.alt and game.tick - at <= PEDIA_CLICK_TICKS or game.tick - at <= 30) then return false end
	local _, name = M.shown_prototype(el)
	return M.is_pedia_slot(player, name)
end

--- The mouse came over an element: one of the released window (or its picker) is a sign that the player is back, unless it is
--- the slot they just used. Rather too early than too late: without any opened GUI the game's search key opens the map's search, "E" the character
--- and Escape the menu; too early only means that the search key has to be pressed twice in the Factoriopedia.
function M.pedia_hover(player, el)
	local frame = M.window_of(player)
	if not (frame and frame.tags.pedia and (M.is_below(el, frame) or M.is_below(el, player.gui.screen.fork_me_picker))) then return end
	local _, name = M.shown_prototype(el)
	if not M.is_pedia_slot(player, name) then M.retake(player) end
end

--- Escape or "E": it closed the Factoriopedia in front of a released window, or (after the search key) only its search
function M.pedia_close_key(player, escape)
	local frame = M.window_of(player)
	if not M.is_released(player, frame) then return end
	local t = frame.tags
	if escape and t.pedia_search then
		set_pedia(frame, { pedia = t.pedia, pedia_key = t.pedia_key })
	else
		if not escape then confirm_tick[player.index] = game.tick end
		M.retake(player)
	end
end

--- on_gui_opened: another GUI while the window is released (the Factoriopedia raises no such event) replaces the window, as it
--- does when the window is the opened GUI. "E" with the Factoriopedia already closed by its X means the window, which
--- the game does not know, so it opens the character's window: both close then.
function M.pedia_other_gui(player, event)
	local frame = M.window_of(player)
	local released = frame ~= nil and frame.tags.pedia ~= nil
	if event.gui_type == defines.gui_type.controller then
		if not released and confirm_tick[player.index] ~= game.tick then return end
		M.close_window(player, true)                         -- (nothing when the game closed it for the character's window)
		player.opened = nil
	elseif released and event.element ~= frame and player.opened ~= nil and player.opened ~= frame then
		M.close_window(player)
	end
end

--- Issue #177: what could not go to a player in remote view waits here, never spilled and never lost (give_back);
--- return_parked() hands it over as soon as the player has an inventory in reach. Script inventories are saved.
local function parked_of(player, create)
	local s = storage.fork_me_gui_parked
	if not s then
		if not create then return nil end
		s = {}
		storage.fork_me_gui_parked = s
	end
	local p = s[player.index]
	if p and not (p.inv and p.inv.valid) then
		s[player.index] = nil
		p = nil
	end
	if not p and create then
		p = { inv = game.create_inventory(PARK_SLOTS), told = -1 }
		s[player.index] = p
	end
	return p
end

--- `stack` into the player's parked items (all of it, the stack is empty afterwards); says so once per tick to a
--- connected player
local function park(player, stack)
	local p = parked_of(player, true)
	if not p.inv.can_insert(stack) then p.inv.resize(#p.inv + PARK_SLOTS) end
	p.inv.insert(stack)
	stack.clear()
	if p.told ~= game.tick and player.connected ~= false then
		p.told = game.tick
		player.create_local_flying_text{ text = { M.kept_inventory(player) and "fork-me-gui.parked-full" or "fork-me-gui.parked" },
			create_at_cursor = true }
	end
end

--- the number of items parked for the player
function M.parked_count(player)
	local p = parked_of(player, false)
	local n = 0
	for i = 1, p and #p.inv or 0 do
		if p.inv[i].valid_for_read then n = n + p.inv[i].count end
	end
	return n
end

--- Hand the player what was parked into their inventory (what does not fit stays parked). Returns the number of
--- stacks still parked. Called when a window opens or closes and at the refresh, outside remote view (or with an inventory).
function M.return_parked(player)
	local p = parked_of(player, false)
	if not p then return 0 end
	local inv = M.kept_inventory(player)
	if inv then
		for i = 1, #p.inv do
			local st = p.inv[i]
			if st.valid_for_read then
				local n = inv.insert(st)
				if n >= st.count then st.clear() elseif n > 0 then st.count = st.count - n end
			end
		end
	end
	if p.inv.is_empty() then
		p.inv.destroy()
		storage.fork_me_gui_parked[player.index] = nil
		return 0
	end
	local n = 0
	for i = 1, #p.inv do if p.inv[i].valid_for_read then n = n + 1 end end
	return n
end

--- Issue #542: the hand-over buffer of issues #150 and #168 is gone (the inventory element replaced it). A save of 0.5.10 may
--- hold one per player, storage.fork_me_gui_buffer[player_index] = { inv, ... } (a script inventory that was the player's
--- opened GUI), and the ME frame anchored beside it in player.gui.relative. Its stacks go back to the player, never onto the
--- ground: into their inventory, what does not fit is parked (return_parked hands it over later). The frame goes. Called by
--- close_window (the old buffer's own close, on_closed) and through it by close_all (a mod update). Returns the number of
--- stacks handed back.
function M.drop_buffer(player)
	local s = storage.fork_me_gui_buffer
	local b = s and s[player.index]
	local n = 0
	if b then
		s[player.index] = nil
		if next(s) == nil then storage.fork_me_gui_buffer = nil end
		local inv = b.inv
		if inv and inv.valid then
			local to = M.kept_inventory(player)
			for i = 1, #inv do
				local st = inv[i]
				if st.valid_for_read then
					n = n + 1
					local put = to and to.insert(st) or 0
					if put >= st.count then st.clear()
					else
						if put > 0 then st.count = st.count - put end
						park(player, st)
					end
				end
			end
			inv.destroy()
		end
	end
	local gui = player.gui
	local rel = gui and gui.relative and gui.relative.fork_me_window
	if rel and rel.valid then rel.destroy() end
	return n
end

--- Issue #545: the game's machine window sounds (Factorio 2.1.13), for the player alone (play_sound without a position)
local SOUND_OPEN, SOUND_CLOSE = "utility/machine_gui_open", "utility/machine_gui_close"

--- Close the player's ME window. `sound`: the window is closed for good (the close button, E, Escape, another GUI, the
--- refresh), so the close sound plays when there was one; never when a window is replaced by another (open_window) or on
--- a mod update (close_all).
--- functions(player) run when a player's window closes (issue #602: the terminal forgets its rows kept at 0)
M.close_hooks = {}

function M.close_window(player, sound)
	local frame = player.gui.screen.fork_me_window
	local had = frame and frame.valid
	if had then frame.destroy() end
	for _, hook in ipairs(M.close_hooks) do hook(player) end
	if had and sound then player.play_sound{ path = SOUND_CLOSE } end
	M.drop_buffer(player)                                 -- (issue #542: a buffer of a 0.5.10 save)
	local picker = player.gui.screen.fork_me_picker       -- the picker (scripts/fork-me-picker.lua) belongs to the window
	if picker and picker.valid then picker.destroy() end
	M.return_parked(player)
end

--- the pane's inventory element (named "fork_me_inv"), or nil
local function pane_element(frame)
	local main = frame and frame.valid and frame.fork_me_main
	local body = main and main.fork_me_body
	local pane = body and body.fork_me_pane
	local scroll = pane and pane.fork_me_inv_scroll
	return scroll and scroll.fork_me_inv
end

--- Issue #75: an item with tags (a storage cell, an encoded pattern) has a description of its own (the stack's
--- `custom_description`) that the game's inventory shows and the item's prototype tooltip (`elem_tooltip`) does not
--- know. Which items can have one is prototype data, so it is looked up once per name (never saved) and the engine is
--- asked about a stack only when its item is one.
local tagged_names = {}

local function is_tagged(name)
	local t = tagged_names[name]
	if t == nil then
		local proto = prototypes.item[name]
		t = proto ~= nil and proto.type == "item-with-tags"
		tagged_names[name] = t
	end
	return t
end

--- What a slot shows of its stack beyond the item's name and count, as a piece of its signature ("" for every item
--- but an item with tags): the stack's item_number. Every write of a cell or pattern (set_stack) gives the stack a
--- new one, so a slot whose description changed is noticed without reading the description.
function M.stack_ident(s)
	if is_tagged(s.name) then return "#" .. tostring(s.item_number) end
	return ""
end

--- The tooltip a slot with the stack `s` has next to the item's own (`elem_tooltip`, which the game shows above it):
--- the stack's description when it has one, then `base` (the slot's own hint, or nil). A stack without a description
--- gets `base` alone, as before.
function M.stack_tooltip(s, base)
	local desc = s and s.valid_for_read and is_tagged(s.name) and s.custom_description or nil
	if desc == nil or desc == "" then return base end
	if base == nil then return desc end
	return { "", desc, "\n", base }
end

--- Show a stack on a slot button: sprite, count, quality, the game's item tooltip and the stack's own description
--- (stack_tooltip); `hand`: the empty slot the cursor's stack came from (the game's hand mark); `base`: the
--- slot's own tooltip. `s` may be nil or empty.
function M.render_slot(btn, s, hand, base)
	if s and s.valid_for_read then
		local name = s.name
		local q = script.feature_flags.quality and s.quality.name or "normal"
		btn.sprite = "item/" .. name
		btn.number = (s.count > 1 or s.prototype.stack_size > 1) and s.count or nil
		btn.quality = q ~= "normal" and q or nil
		btn.elem_tooltip = { type = "item-with-quality", name = name, quality = q }
		btn.tooltip = M.stack_tooltip(s, base)
	else
		btn.sprite = hand and "utility/hand" or ""
		btn.number = nil
		btn.quality = nil
		btn.elem_tooltip = nil
		btn.tooltip = base
	end
end

--- a slot button for the stack `s` (a block's slot), acting with `tags`; `tooltip`: its own hint
function M.stack_button(parent, s, tags, tooltip)
	local btn = parent.add{ type = "sprite-button", style = "slot_button", tags = tags }
	M.render_slot(btn, s, nil, tooltip)
	return btn
end

--- what a slot's tooltip function gets for the empty slots of an inventory element (issue #543)
local EMPTY_SLOT = { valid_for_read = false }

--- Issue #28: the slots `first` .. `last` of a block's inventory `inv` in the flow `name` of `frame`; `tip(slot, stack)` gives
--- a slot's tooltip, `offset` is added to the slot numbers the window's click gets. Issue #543: when the window shows the whole
--- inventory, it is the game's `inventory` element (the game's tooltips, quality, the hand) with the game's handling off: every
--- click comes as on_gui_inventory_action and goes through the window's `click`, which refuses a wrong item before anything
--- moves (block_action); the empty slots' tooltip is `tip`'s for an empty slot, set again when it changed (the workbench's card
--- slots say whether a cell is there, issue #579). A part of an inventory stays slot buttons (block_slot), rebuilt when a stack
--- changed.
function M.block_slots(frame, name, inv, first, last, tip, offset)
	local box = M.find(frame, name)
	if not (box and inv and inv.valid) then return end
	if first == 1 and last == #inv then
		local el = box.children[1]
		if not (el and el.valid and el.type == "inventory") then
			box.clear()
			box.tags = { sig = "inventory" }
			el = box.add{ type = "inventory", name = "fork_me_block_inv", slots_per_row = #inv,
				tags = M.act("block_inventory", { offset = offset or 0 }), handle_cursor_transfer = false,
				handle_cursor_split = false, handle_open_item = false, handle_open_mod_item = false,
				handle_send_stack_to_trash = false, handle_send_stacks_to_trash = false }
		end
		local empty = tip and tip(1, EMPTY_SLOT)
		local key = empty and helpers.table_to_json({ empty }) or ""
		if box.tags.empty ~= key then
			if empty then el.empty_slot_info = { text = empty } end
			box.tags = { sig = "inventory", empty = key }
		end
		if el.inventory ~= inv then el.inventory = inv end
		if el.slots_per_row ~= #inv then el.slots_per_row = #inv end
		return
	end
	local sig = { tostring(first), tostring(last) }
	for i = first, last do
		local st = inv[i]
		sig[#sig + 1] = st.valid_for_read and (st.name .. "#" .. st.count .. "@" .. st.quality.name .. M.stack_ident(st)) or "-"
	end
	sig = table.concat(sig, ",")
	if box.tags.sig == sig then return end
	box.clear()
	box.tags = { sig = sig }
	for i = first, last do M.stack_button(box, inv[i], M.act("block_slot", { slot = i + (offset or 0) }), tip and tip(i, inv[i]) or nil) end
end

--- Issue #542: the handling flags of the pane's inventory element. Outside remote view the game moves stacks between the
--- slots and the hand itself (left and right click, drag), opens an item (a blueprint book, an armor's grid) and trashes
--- a stack; shift + click and control + click it cannot do (it does not know where they go): they raise
--- on_gui_inventory_action for the mod. In remote view (issues #176, #177) the hand holds nothing, so the cursor moves are
--- the mod's too: a click sends the stack to the block.
function M.pane_flags(remote)
	return { handle_cursor_transfer = not remote, handle_cursor_split = not remote, handle_open_item = true,
		handle_open_mod_item = true, handle_send_stack_to_trash = true, handle_send_stacks_to_trash = true }
end

--- what the pane says about remote view (issues #176, #177): the key of its line, nil outside remote view
local function remote_line(player, robots)
	if not M.in_remote_view(player) then return nil end
	local access, how = M.inventory_access(player)
	if access then
		return how == "hub" and "hub-help" or how == "wireless" and "remote-help-wireless" or "remote-help"
	end
	return (how == "too-far" and "remote-too-far" or "remote-no-inventory") .. (robots and "-cells" or "")
end

--- the hint and the `robots` of the window `name` for the block `unit` (issues #835, #891)
local function pane_words(name, unit)
	local def = windows[name]
	local hint, robots = def and def.hint, def and def.robots
	if type(hint) == "function" then hint = hint(M.entity_by_unit(unit)) end   -- (issue #835: the block's own line)
	if type(robots) == "function" then robots = robots(M.entity_by_unit(unit)) end
	return hint, robots
end

--- the left pane: "Character" (`hint`: what shift + click does there, as its tooltip and a line below), a scroll pane,
--- the inventory element bound to the player's inventory (issue #542: the game draws and updates its slots)
--- (`robots`, issue #891: robots bring and fetch the block's storage cells, which the line for a player without an inventory says)
local function fill_pane(box, hint, player, robots)
	local line = remote_line(player, robots)
	local inv = M.player_inventory(player)
	if not inv then hint = nil end                     -- (issue #951: no inventory on the left, nothing to shift + click)
	box.tags = { line = line or "" }                   -- (issue #950: follow_inventory builds the pane again when it changes)
	local hub = M.platform_hub(player) ~= nil          -- (issue #749: on a space platform the pane is the hub's inventory)
	box.add{ type = "label", name = "fork_me_pane_title", caption = { hub and "fork-me-gui.platform-hub" or "fork-me-gui.character" },
		style = "caption_label", tooltip = hint }
	if hint then M.label(box, hint, PANE_COLUMNS * 40) end
	local remote = M.in_remote_view(player)
	if line then M.label(box, { "fork-me-gui." .. line }, PANE_COLUMNS * 40, nil, "fork_me_remote_help") end
	if not inv then return end                         -- (no element: there is nothing to show)
	local scroll = box.add{ type = "scroll-pane", name = "fork_me_inv_scroll", horizontal_scroll_policy = "never" }
	--- (issue #469: at most what the screen leaves below the title bar, the caption and the hint: a 1080p screen at 150 % UI
	--- scale has 720 GUI pixels)
	scroll.style.maximal_height = M.fit_height(player, 220, PANE_HEIGHT, 200)
	local def = { type = "inventory", name = "fork_me_inv", slots_per_row = PANE_COLUMNS, tags = M.act("inventory") }
	for k, v in pairs(M.pane_flags(remote)) do def[k] = v end
	local el = scroll.add(def)
	el.inventory = inv
end

local function build_pane(parent, hint, player, robots)
	fill_pane(parent.add{ type = "frame", name = "fork_me_pane", style = "inside_shallow_frame_with_padding", direction = "vertical" },
		hint, player, robots)
end

--- Issue #542: the pane follows the player at the refresh (once a second): another inventory (the character died, remote
--- view was entered or left) is bound and the handling flags are set for it. Nothing to do per slot: the game draws them.
--- Issue #950: when the inventory came or went (the character moved, the wireless terminal ran empty) the pane is built again.
local function follow_inventory(player, frame)
	local main = frame.fork_me_main
	local pane = main and main.fork_me_body and main.fork_me_body.fork_me_pane
	if pane then
		local hint, robots = pane_words(frame.tags.fork_me_window, frame.tags.unit)
		if (remote_line(player, robots) or "") ~= pane.tags.line then
			pane.clear()
			fill_pane(pane, hint, player, robots)
			return
		end
	end
	local el = pane_element(frame)
	if not el then return end
	local inv = M.player_inventory(player)
	if inv and el.inventory ~= inv then el.inventory = inv end
	local remote = M.in_remote_view(player)
	if el.handle_cursor_transfer == remote then
		el.handle_cursor_transfer = not remote
		el.handle_cursor_split = not remote
	end
end

--- A window: closes the player's ME window, builds frame, title bar and content frame; the frame is the player's
--- opened GUI. Returns the frame and the content flow. `tags` go onto the frame (fork_me_window = name is added).
--- Issue #28: every window has the pane, the player's inventory on the left of the content (`pane` false: none; issue
--- #542: the game's inventory element). Issue #545: the open sound plays unless the same window (name and unit) is only
--- built again; a window that replaces another plays it alone (no close sound).
function M.open_window(player, name, caption, tags, pane)
	local old, old_name = M.window_of(player)
	local rebuilt = old ~= nil and old_name == name and old.tags.unit == (tags and tags.unit)
	M.close_window(player)
	local t = { fork_me_window = name, opened_tick = game.tick }
	for k, v in pairs(tags or {}) do t[k] = v end
	--- issue #639: the screen element is a frame without graphics holding the window (`fork_me_main`) and, to its right, the
	--- circuit and logistic network panel (`fork_me_side`, M.side_of; hidden until a window's refresh fills it), so the panel
	--- moves, opens and closes with the window as the game's own does (a script cannot read a window's width to place a frame
	--- of its own next to it)
	local frame = player.gui.screen.add{ type = "frame", name = "fork_me_window", direction = "horizontal", style = "invisible_frame",
		tags = t }
	local main = frame.add{ type = "frame", name = "fork_me_main", direction = "vertical" }
	local side = frame.add{ type = "flow", name = "fork_me_side", direction = "vertical", visible = false }
	side.style.left_margin = 4
	local bar = main.add{ type = "flow", direction = "horizontal" }
	bar.drag_target = frame
	bar.style.horizontal_spacing = 8
	bar.add{ type = "label", name = "fork_me_title", caption = caption, style = "frame_title", ignored_by_interaction = true }
	bar.add{ type = "label", name = "fork_me_held", caption = "", ignored_by_interaction = true }   -- (issue #754: the held fluid)
	local drag = bar.add{ type = "empty-widget", style = "draggable_space_header", ignored_by_interaction = true }
	drag.style.horizontally_stretchable = true
	drag.style.height = 24
	drag.style.right_margin = 4
	bar.add{ type = "sprite-button", style = "frame_action_button", sprite = "utility/close",
		tooltip = { "gui.close-instruction" }, tags = M.act("close") }
	local body = main.add{ type = "flow", name = "fork_me_body", direction = "horizontal" }
	body.style.horizontal_spacing = 12
	if pane ~= false then
		local hint, robots = pane_words(name, t.unit)
		build_pane(body, hint, player, robots)
	end
	local inner = body.add{ type = "frame", style = "inside_shallow_frame_with_padding", direction = "vertical" }
	inner.style.vertically_stretchable = true
	local content = inner.add{ type = "flow", name = "fork_me_content", direction = "vertical" }
	content.style.vertical_spacing = 6
	frame.auto_center = true
	player.opened = frame
	if not rebuilt then player.play_sound{ path = SOUND_OPEN } end
	M.show_held(player)
	return frame, content
end

--------------------------------------------------------------------------------
--- Issue #754: the held fluid. The game's pipette key puts an item shown in a window into the cursor, and a config slot
--- takes an item from the cursor (issue #677); a fluid cannot be in the cursor. So the pipette key over a fluid slot of an
--- ME window (M.slot: the terminal's grid, a plan, a pattern slot, a config slot) holds that fluid for the player, and the
--- next click on a slot that takes fluids sets it (scripts/fork-me-picker.lua, cursor_choice). It stays held over the
--- windows (picked in the terminal, set in a bus), shown in the title bar of every ME window, until the pipette key is
--- pressed over anything else or an item comes into the cursor.
---   storage.fork_me_held[player_index] = { key = the held fluid's key, hover = the key of the fluid slot under the mouse,
---                                          el = that slot }
--------------------------------------------------------------------------------

local function held_of(index, make)
	local s = storage.fork_me_held
	if not s then
		if not make then return nil end
		s = {}
		storage.fork_me_held = s
	end
	local h = s[index]
	if not h and make then
		h = {}
		s[index] = h
	end
	return h
end

--- the key of the fluid the player holds, or nil
function M.held_fluid(player)
	local h = held_of(player.index)
	return h and h.key or nil
end

--- the title bar of the player's ME window names the held fluid
function M.show_held(player)
	local frame = M.window_of(player)
	local label = frame and M.find(frame, "fork_me_held")
	if not label then return end
	local key = M.held_fluid(player)
	if key then
		local text, name = M.fluid_label(key)
		label.caption = { "fork-me-gui.held-title", prototypes.fluid[name] and ("[fluid=" .. name .. "]") or "", text }
		label.tooltip = { "fork-me-gui.held-tooltip" }
	else
		label.caption = ""
	end
end

--- hold `key` (nil: let go); says so when something changed
function M.set_held(player, key)
	local h = held_of(player.index, key ~= nil)
	if not h or h.key == key then return end
	h.key = key
	if key then
		local text, name = M.fluid_label(key)
		player.create_local_flying_text{ text = { "fork-me-gui.held-fluid", prototypes.fluid[name] and ("[fluid=" .. name .. "]") or "", text },
			create_at_cursor = true }
	end
	M.show_held(player)
end

--- on_gui_hover / on_gui_leave of a slot M.slot made: what is under the player's mouse, a fluid's key ("fluid/...") or
--- (issue #768) an item's ("name", "name@quality"); `key` nil: none
function M.hover_fluid(index, key, el)
	local h = held_of(index, key ~= nil)
	if not h then return end
	if key == nil and el ~= nil and h.el ~= nil and h.el ~= el then return end   -- (a leave of a slot left before: the newer hover stays)
	h.hover, h.el = key, key and el or nil
end

--- The pipette key: the fluid of the slot under the mouse is held; over anything else (another element, the world) what was
--- held is let go. A slot that is gone (its window was closed under the mouse: no leave event) counts as nothing. Returns
--- the held key.
--- Issue #768: over an item slot the item goes into the cursor as the game's own pipette puts one there (the stack when
--- the player carries it, a ghost of it else: LuaPlayer.pipette). The game's pipette does nothing over a slot of a mod's
--- window (measured with a real key in Task-Ingame #765), so until then only fluids could be picked. With something in the
--- cursor already the key does nothing here (the game clears the cursor with it). Returns the item's key then.
function M.pipette(player)
	local h = held_of(player.index)
	local key = h and h.hover
	if key and h.el ~= nil and not h.el.valid then key, h.hover, h.el = nil, nil, nil end
	local item
	if key and key:sub(1, 6) ~= "fluid/" then item, key = key, nil end
	if key then
		local name = key:match("^fluid/([^@]+)")
		if not (name and prototypes.fluid[name]) then key = nil end
	end
	if key or (h and h.key) then M.set_held(player, key) end
	if item then
		local name, q = item:match("^([^@#]+)@?([^#]*)")
		q = (q and q ~= "") and q or "normal"
		local stack = player.cursor_stack
		if prototypes.item[name] and prototypes.quality[q] and not (stack and stack.valid_for_read) and not player.cursor_ghost then
			local ok, done = pcall(player.pipette, prototypes.item[name], q, true)
			if not (ok and done) then pcall(function() player.cursor_ghost = { name = name, quality = q } end) end
		end
		return item
	end
	return key
end

function M.forget_held(index)
	if storage.fork_me_held then storage.fork_me_held[index] = nil end
end

--- `count` items of `stack` to the block through `def.shift` (a part goes through a stack of its own; what the block does not
--- take comes back into `stack`). Returns the reason of a refusal.
local function shift_part(def, entity, stack, inv, count)
	if count >= stack.count then return def.shift(entity, stack, inv) end
	local tmp = game.create_inventory(1)
	tmp[1].transfer_stack(stack, count)
	local why = def.shift(entity, tmp[1], inv)
	if tmp[1].valid_for_read then stack.transfer_stack(tmp[1]) end
	if tmp[1].valid_for_read then M.give_back(inv, tmp[1]) end   -- (never: the stack had room for it)
	tmp.destroy()
	return why
end

--- every stack of `inv` with the item and quality of `stack` to the block, each whole or (`half`) half of it; the reason
--- of a refusal when nothing went
local function shift_every(def, entity, stack, inv, half)
	local name, q = stack.name, stack.quality.name
	local filter = { name = name, quality = q }
	local before, why = inv.get_item_count(filter), nil
	for i = 1, #inv do
		local s = inv[i]
		if s.valid_for_read and s.name == name and s.quality.name == q then
			why = shift_part(def, entity, s, inv, half and math.ceil(s.count / 2) or s.count) or why
		end
	end
	if inv.get_item_count(filter) < before then return nil end
	return why
end

--- What an action of on_gui_inventory_action on slot `slot` of the pane does (the event handler's work and the tests'):
--- `action` is a defines.inventory_actions value. stack_transfer (shift + click) sends the stack to the block
--- (`def.shift(entity, stack, inv)`), stack_split (shift + right click) half of it, inventory_transfer (control + click) every
--- stack of the item (`def.control`, else `def.shift` per stack), inventory_split (control + right click) half of each.
--- `remote` (remote view, issue #177): a click (cursor_transfer, cursor_split; the game raises them only with its handling
--- off) sends the stack as shift + click does. Every other action is the game's. Returns the reason the block refused.
function M.inventory_action(inv, slot, action, def, entity, remote)
	local A = defines.inventory_actions
	if remote and (action == A.cursor_transfer or action == A.cursor_split) then action = A.stack_transfer end
	if not (action == A.stack_transfer or action == A.stack_split or action == A.inventory_transfer or action == A.inventory_split) then
		return nil
	end
	local stack = inv and inv.valid and slot and slot >= 1 and slot <= #inv and inv[slot]
	if not (stack and stack.valid_for_read) then return nil end
	if not (def and def.shift and entity and entity.valid) then return "no-target" end
	if action == A.stack_transfer then return def.shift(entity, stack, inv) end
	if action == A.stack_split then return shift_part(def, entity, stack, inv, math.ceil(stack.count / 2)) end
	if action == A.inventory_transfer and def.control then return def.control(entity, stack, inv) end
	return shift_every(def, entity, stack, inv, action == A.inventory_split)
end

--- A click on slot `slot` of the block in the window (its cards, its cell): `def.click(entity, slot, cursor, inv,
--- shift)` puts the cursor's item in (refused before anything moves when it does not belong there), takes the item into
--- the cursor or (shift) into the inventory. Returns the reason of a refusal.
function M.block_click(def, entity, slot, cursor, inv, shift)
	if not (def and def.click and entity and entity.valid) then return "no-target" end
	return def.click(entity, slot, cursor, inv, shift)
end

--- Issue #543: an action of on_gui_inventory_action on slot `slot` of a block's inventory element (`binv`; the window's slot
--- number is slot + `offset`), with the player's cursor, inventory and remote view as G.hand gives them. A click or right
--- click is the window's click (with an item in the hand: put in, refused before anything moves; else into the hand; in remote
--- view into the inventory); shift + click (and shift + right click) takes the slot's item into the inventory whatever the
--- hand holds; control + click (and control + right click) every slot with that item. Opening and trashing do nothing. Returns
--- the reason of a refusal and "out" when an item went into the inventory.
function M.block_action(def, entity, binv, slot, action, cursor, inv, remote, offset)
	local A = defines.inventory_actions
	offset = offset or 0
	if action == A.cursor_transfer or action == A.cursor_split then
		return M.block_click(def, entity, slot + offset, cursor, inv, remote)
	elseif action == A.stack_transfer or action == A.stack_split then
		return M.block_click(def, entity, slot + offset, nil, inv, true)
	elseif action == A.inventory_transfer or action == A.inventory_split then
		local st = binv and binv.valid and binv[slot]
		if not (st and st.valid_for_read) then return nil end
		local name, q = st.name, st.quality.name
		local why, out
		for i = 1, #binv do
			local s = binv[i]
			if s.valid_for_read and s.name == name and s.quality.name == q then
				local w, o = M.block_click(def, entity, i + offset, nil, inv, true)
				why, out = why or w, out or o
			end
		end
		return why, out
	end
	return nil
end

--- the short message of a refusal: the window's own text for its reasons (def.message), else fork-me-gui.refused-*
local function refused(player, why, def)
	if not why then return end
	why = M.reason(player, why)
	local text = def and def.message and def.message(why) or { "fork-me-gui.refused-" .. why }
	player.create_local_flying_text{ text = text, create_at_cursor = true }
end

--- Where an item that may not be in a slot goes, never deleted: `to` a LuaPlayer (their inventory, else the ground at
--- the player; in remote view never the ground: what the inventory does not take is parked, issue #177), a LuaInventory
--- (else the ground at `entity`) or nil (the ground at `entity`). `count`: only that many of the stack (default all).
--- The stack is empty or `count` smaller afterwards.
function M.give_back(to, stack, entity, count)
	if not (stack and stack.valid_for_read) then return end
	count = math.min(count or stack.count, stack.count)
	if count <= 0 then return end
	if count < stack.count then                        -- a part: through a stack of its own
		local tmp = game.create_inventory(1)
		tmp[1].transfer_stack(stack, count)
		M.give_back(to, tmp[1], entity)
		if tmp[1].valid_for_read then stack.transfer_stack(tmp[1]) end   -- (nothing is lost if it did not go)
		tmp.destroy()
		return
	end
	local surface, position
	if to and to.valid and to.object_name == "LuaPlayer" then
		local inv = M.kept_inventory(to)
		if inv then
			local n = inv.insert(stack)
			if n >= stack.count then stack.clear() return end
			if n > 0 then stack.count = stack.count - n end
		end
		if M.in_remote_view(to) then                   -- (the character can be on another planet than the one in view)
			park(to, stack)
			return
		end
		local c = to.character
		if c and c.valid then surface, position = c.surface, c.position else surface, position = to.surface, to.position end
	elseif to and to.valid and to.object_name == "LuaInventory" then
		local n = to.insert(stack)
		if n >= stack.count then stack.clear() return end
		if n > 0 then stack.count = stack.count - n end
	end
	if not surface and entity and entity.valid then surface, position = entity.surface, entity.position end
	if surface then
		surface.spill_item_stack{ position = position, stack = stack, allow_belts = false }
		stack.clear()
	end
end

--- a label that wraps at `width` pixels
function M.label(parent, caption, width, style, name)
	local l = parent.add{ type = "label", name = name, caption = caption, style = style }
	if width then
		l.style.single_line = false
		l.style.maximal_width = width
	end
	return l
end

--- a heading line
function M.heading(parent, caption)
	return parent.add{ type = "label", caption = caption, style = "caption_label" }
end

--- a horizontal flow with centered children
function M.row(parent, name)
	local r = parent.add{ type = "flow", name = name, direction = "horizontal" }
	r.style.vertical_align = "center"
	r.style.horizontal_spacing = 6
	return r
end

--- Issue #79: the key of an item with tags (a storage cell, an encoded pattern) kept in the network is
--- "name@quality#<json>", the json being { tags, description } as `N.storable` made it from the stack (a damaged item's
--- has its health too, issues #102 and #481; a labelled item's its label, issue #485). The description is
--- therefore a function of the key (a stack written anew is another key), and the grid's buttons, which are made again
--- when their key changes, never show an old one. Read from the json once per key, cached for this load only (never
--- saved; emptied when it grows large). Returns the description (a localised string) or nil.
local description_cache, description_count = {}, 0

--- Issue #850: items whose description is made from their tags (the encoded pattern: scripts/fork-me-patterns.lua
--- registers it): { item name -> function(tags) -> LocalisedString or nil }. Their description is no part of the key
--- (N.storable leaves it out), so a description that changes with a mod update (the pattern's machine line) neither splits
--- one item into two keys nor shows an old text: the terminal and every stack taken out of the network get it made anew.
--- (Here because this module is the leaf both the network and the terminal use.)
M.describers = {}

--- the description of an item with tags made from its tags by its describer (M.describers), or nil
function M.described(name, tags)
	local f = M.describers[name]
	if not (f and type(tags) == "table") then return nil end
	local ok, d = pcall(f, tags)
	if ok and d ~= nil and d ~= "" then return d end
	return nil
end

function M.key_description(key)
	local at = key:find("#", 1, true)
	if not at then return nil end
	local d = description_cache[key]
	if d == nil then
		local data = helpers.json_to_table(key:sub(at + 1))
		d = type(data) == "table" and data.description or false
		if type(data) == "table" and M.describers[key:sub(1, at - 1):match("^[^@]*")] then     -- (issue #850)
			d = M.described(key:sub(1, at - 1):match("^[^@]*"), data.tags) or d
		end
		if d == "" or (type(d) ~= "table" and type(d) ~= "string") then d = false end
		--- issue #481: a damaged item with tags keeps its own description in the key; the damage text below it is made from its
		--- health (a damaged item without tags has the damage text as its description, issue #102)
		local h = type(data) == "table" and data.health
		if type(h) == "number" and not (type(d) == "table" and d[1] == "fork-me-net.damaged-item") then
			local damage = { "fork-me-net.damaged-item", math.floor(h * 100 + 0.5) }
			d = d and { "", d, "\n", damage } or damage
		end
		--- issue #485: a label (Quality Turrets Reworked's "<name> (N Kills)") is the first line, so that stacks of one item that
		--- differ in their label can be told apart
		local label = type(data) == "table" and data.label
		if type(label) == "string" and label ~= "" then
			local line = { "fork-me-net.item-label", label }
			d = d and { "", line, "\n", d } or line
		end
		if description_count >= 2000 then description_cache, description_count = {}, 0 end
		description_cache[key] = d
		description_count = description_count + 1
	end
	return d or nil
end

--- Issue #159: the fluid name and the degrees (nil: none) of a fluid key ("fluid/<name>", "fluid/<name>@<degrees>"),
--- and its name as a LocalisedString ("Steam (250 °C)"). (This module is a leaf: the network's own parser is not used.)
local function fluid_parts(key)
	local body = key:sub(7)
	local name, deg = body:match("^(.+)@(%-?%d+)$")
	if name and prototypes.fluid[name] then return name, tonumber(deg) end
	return body, nil
end
function M.fluid_label(key)
	local name, deg = fluid_parts(key)
	local proto = prototypes.fluid[name]
	local ln = proto and proto.localised_name or name
	if deg then return { "fork-me-gui.fluid-at-temperature", ln, tostring(deg) }, name, deg end
	return ln, name, nil
end

--- A slot button for an item or fluid (`key`: item name, "name@quality" or "fluid/<name>"; for an item with tags
--- the key's description is the first lines of the tooltip, below the item's own), with the amount formatted in the
--- tooltip and the button's number. `style` defaults to slot_button. `index`: the place among the parent's children
--- (default: last).
function M.slot(parent, key, amount, tags, style, extra_tooltip, index)
	local def = { type = "sprite-button", style = style or "slot_button", tags = tags, index = index }
	if key then
		if key:sub(1, 6) == "fluid/" then
			local label, name = M.fluid_label(key)
			if prototypes.fluid[name] then def.sprite = "fluid/" .. name end
			def.tooltip = { "", label, amount and (": " .. M.fmt(amount)) or "", extra_tooltip or "" }
			--- issue #754: the slot tells when the mouse is over it and names its fluid, for the pipette key (the held fluid)
			def.raise_hover_events = true
			local with = { fork_me_fluid = key }
			for k, v in pairs(tags or {}) do with[k] = v end
			def.tags = with
		else
			local name, q = key:match("^([^@#]+)@?([^#]*)")
			q = (q and q ~= "") and q or "normal"
			if prototypes.item[name] and prototypes.quality[q] then
				def.sprite = "item/" .. name
				if q ~= "normal" then def.quality = q end    -- (issue #352: the quality's badge)
				def.elem_tooltip = { type = "item-with-quality", name = name, quality = q }
				def.raise_hover_events = true           -- (issue #768: the pipette key over the slot picks its item)
				local desc = M.key_description(key)
				if desc and extra_tooltip then def.tooltip = { "", desc, "\n", extra_tooltip }
				else def.tooltip = desc or extra_tooltip end
			else
				def.tooltip = key                     -- the prototype is gone (a mod was removed)
			end
		end
	end
	if amount then def.number = math.floor(amount) end
	return parent.add(def)
end

--- Issue #70: a slot button for a key that a window sets (an interface row, a filter, the maintainer's target, a
--- partition slot), or an empty one (`key` nil), acting with `tags`: the item with its quality badge, the game's tooltip
--- and `tooltip` (the hint) below it; a fluid's name and the hint. Clicking it opens the picker (scripts/fork-me-picker.lua),
--- right click empties it: the windows' handlers do that.
function M.key_button(parent, key, tags, tooltip)
	local b = M.slot(parent, key, nil, tags)
	if key and key:sub(1, 6) ~= "fluid/" then
		local name, q = key:match("^([^@#]+)@?([^#]*)")
		if q and q ~= "" and q ~= "normal" and prototypes.quality[q] and script.feature_flags.quality then b.quality = q end
		if prototypes.item[name] then b.tooltip = tooltip else b.tooltip = { "", key, "\n", tooltip or "" } end
	elseif key then
		local label, _, deg = M.fluid_label(key)
		b.tooltip = { "", label, "\n", tooltip or "" }
		if deg then b.number = deg end                 -- issue #159: a filter of one temperature shows it
	else
		b.tooltip = tooltip
	end
	return b
end

--- Issue #50, lever 8: a new amount on a button M.slot made for the same key (the number, and a fluid's tooltip, which
--- holds the amount): the button is then what M.slot would make for the new amount.
function M.slot_amount(button, key, amount, extra_tooltip)
	button.number = amount and math.floor(amount) or nil
	if key and key:sub(1, 6) == "fluid/" then
		button.tooltip = { "", (M.fluid_label(key)), amount and (": " .. M.fmt(amount)) or "", extra_tooltip or "" }
	end
end

--- a number text field that acts on change and on confirm; since issue #844 a plain text field (`numeric` refuses letters
--- and operators), read through M.field_number: `5k`, `1.5M`, `64*5` (`negative` stays in the signature: the handler's
--- parse decides). Its tooltip names the input; a caller that sets its own passes it through M.number_tooltip.
function M.number_field(parent, value, tags, width, negative, name)
	local f = parent.add{ type = "textfield", name = name, text = M.number_text(value or 0), numeric = false,
		lose_focus_on_confirm = true, tooltip = M.number_tooltip(nil), tags = tags }
	f.style.width = width or 80
	return f
end

--- a slot table with `columns` columns
function M.grid(parent, columns, name)
	local scroll = parent.add{ type = "scroll-pane", horizontal_scroll_policy = "never" }
	scroll.style.maximal_height = 6 * 40 + 8
	local t = scroll.add{ type = "table", name = name, column_count = columns, style = "filter_slot_table" }
	return t, scroll
end

--------------------------------------------------------------------------------
--- registry and routing
--------------------------------------------------------------------------------

function M.on(act, fn) actions[act] = fn end

--- a window: { open = function(player, entity, opts), refresh = function(player, frame), entities = { entity names
--- or ME kinds } }; refresh returns false to close the window. Issue #28, a window with the inventory pane and slots of
--- its block: shift = function(entity, stack, inventory) (where a shift-clicked stack of the player's inventory goes;
--- returns the reason when the block takes none of it) and click = function(entity, slot, cursor, inventory, shift)
--- (a click on the block's slot; returns the reason of a refusal, nothing moves then); optional hint (a line under
--- the pane's caption; issue #835: or function(entity) returning it, for a window two kinds of block open), control = function(entity,
--- stack, inventory) (control + click: every stack of that item) and message = function(reason) (the refusal's text);
--- robots = true or function(entity): construction robots bring and fetch the block's storage cells (issue #890)
function M.window(name, def)
	windows[name] = def
	for _, entity_name in pairs(def.entities or {}) do openers[entity_name] = def.open end
end

--- true when the entity opens an ME window (click or open key)
function M.has_window(entity)
	if not (entity and entity.valid) then return false end
	return (openers[entity.name] or (M.kind_of and openers[M.kind_of(entity.name) or ""])) ~= nil
end

--- open a registered window by name: def.open(player, entity, opts)
function M.open(name, player, entity, opts)
	local def = windows[name]
	if def then def.open(player, entity, opts) end
end

--- Show the vanilla window of an entity once (the ME Interface's "Open inventory"): the next on_gui_opened of
--- this player for it is let through. Kept in storage (multiplayer safe), cleared by the open key.
function M.open_vanilla(player, entity)
	storage.fork_me_gui_bypass = storage.fork_me_gui_bypass or {}
	storage.fork_me_gui_bypass[player.index] = entity.unit_number
	player.opened = entity
end

function M.clear_bypass(player)
	local b = storage.fork_me_gui_bypass
	if b then b[player.index] = nil end
end

--------------------------------------------------------------------------------
--- the open key and the cursor
--------------------------------------------------------------------------------

--- item types whose click acts on the world (build, select, throw, command a spidertron); the game opens no entity
--- window then
local TOOL_TYPES = {
	["blueprint"] = true, ["blueprint-book"] = true, ["deconstruction-item"] = true, ["upgrade-item"] = true,
	["copy-paste-tool"] = true, ["selection-tool"] = true, ["spidertron-remote"] = true, ["rail-planner"] = true,
	["capsule"] = true,
}
--- the wires of the shortcut bar are plain items (only in the cursor); a click with one connects a wire
local WIRES = { ["red-wire"] = true, ["green-wire"] = true, ["copper-wire"] = true }

--- What click_opens() needs to know about a player's cursor besides its stack: a blueprint (also one from the
--- blueprint library, whose cursor stack is not valid for reading), a library record, a ghost, a wire being dragged.
--- `entity`: the clicked block (a repair pack repairs a damaged one).
--- Is the player in remote view (the remote controller: a space platform, the map)? There the hand holds nothing and
--- player.get_main_inventory() is nil (issues #176, #177).
function M.in_remote_view(player)
	return player.controller_type == defines.controllers.remote
end

--- Issue #749: the inventory of the hub of the space platform the player looks at in remote view, or nil. A player on a
--- platform is in the remote controller (their character sits in the hub: `player.hub`), and a rocket takes nobody with
--- items, so the character's inventory is empty there; what a platform has lies in its hub.
function M.platform_hub(player)
	if not (player and player.valid and M.in_remote_view(player)) then return nil end
	local s = player.surface
	local platform = s and s.valid and s.platform
	local hub = platform and platform.valid and platform.hub
	return hub and hub.valid and hub.get_inventory(defines.inventory.hub_main) or nil
end

--- The player's own inventory: their main inventory, else (remote view) their character's, else nil (no character:
--- remote view without one, spectator; the map editor has an inventory of its own). Issue #176.
function M.own_inventory(player)
	if not (player and player.valid) then return nil end
	local inv = player.get_main_inventory()
	if inv then return inv end
	local c = player.character
	return c and c.valid and c.get_inventory(defines.inventory.character_main) or nil
end

--- Where items that are the player's already go back to (give_back, return_parked, a 0.5.10 buffer: issue #177): their main
--- inventory, the platform hub's (issue #749) or their character's, wherever the character is; else nil. Never for a click
--- that moves items in or out of a block: that is M.player_inventory.
function M.kept_inventory(player)
	if not (player and player.valid) then return nil end
	local inv = player.get_main_inventory()
	if inv then return inv end
	return M.platform_hub(player) or M.own_inventory(player)
end

--- Issue #950: functions(player, block) -> true when the player's wireless terminal gives them the network of `block`
--- (scripts/fork-me-wireless.lua)
M.remote_links = {}

--- Issue #950, the one place of the rule: may the windows use the player's inventory for `block` (nil: the block of the open
--- window and the one it was opened through, tag `via`)? Outside remote view always, and on a space platform (the hub's
--- inventory, issue #749). In remote view the character's inventory only when the character itself reaches one of the blocks
--- (player.can_reach_entity answers for the remote controller, which reaches everything it sees; asked of the character, as
--- LuaControl has it for an entity too, it is the character's reach), or through their wireless terminal, or in the window of
--- a ghost (its stand-in belongs to the player, issue #659). Returns true and how ("own", "hub", "reach", "ghost",
--- "wireless"), or false and "no-inventory" (no character) or "too-far".
function M.inventory_access(player, block)
	if not M.in_remote_view(player) then return true, "own" end
	if M.platform_hub(player) then return true, "hub" end
	if not M.own_inventory(player) then return false, "no-inventory" end
	local blocks = { block }
	if not block then
		local frame = player.gui and M.window_of(player)
		blocks[1] = frame and M.entity_by_unit(frame.tags.unit)
		blocks[#blocks + 1] = frame and M.entity_by_unit(frame.tags.via)
	end
	local c = player.character
	for _, b in ipairs(blocks) do
		if b.valid then
			if M.ghost_of(b) then return true, "ghost" end
			if c and c.valid and c.surface == b.surface and c.can_reach_entity(b) then return true, "reach" end
		end
	end
	for _, b in ipairs(blocks) do
		for _, linked in ipairs(b.valid and M.remote_links or {}) do
			if linked(player, b) then return true, "wireless" end
		end
	end
	return false, "too-far"
end

--- The inventory the windows work with for the player: their main inventory; in remote view of a space platform the
--- platform hub's (issue #749: the window's block stands there, and so does everything the platform has); else in remote
--- view their character's, when inventory_access lets them (issue #950; `block` as there); else nil.
function M.player_inventory(player, block)
	if not (player and player.valid and M.inventory_access(player, block)) then return nil end
	return M.kept_inventory(player)
end

--- the reason `why` of a refused click for the player: "no-inventory" is "too-far" when they have one that is out of reach
--- (issue #950)
function M.reason(player, why)
	if why ~= "no-inventory" then return why end
	local ok, how = M.inventory_access(player)
	return not ok and how or why
end

--- What a click in a window works with: the cursor stack, the player's inventory (nil when there is none) and whether
--- the player is in remote view. There the cursor is nil (the hand holds nothing: items never go through it, the game
--- would move them into the character's inventory unannounced) and the caller treats every take-out as a shift + click.
--- (`block`: as M.inventory_access takes it)
function M.hand(player, block)
	if M.in_remote_view(player) then return nil, M.player_inventory(player, block), true end
	return player.cursor_stack, M.player_inventory(player), false
end

--- the line that tells a player in remote view where a taken item went (issue #177)
function M.moved_text(player)
	player.create_local_flying_text{ text = { M.platform_hub(player) and "fork-me-gui.moved-to-hub" or "fork-me-gui.moved-to-inventory" },
		create_at_cursor = true }
end

function M.cursor_flags(player, entity)
	local ratio = entity and entity.valid and entity.get_health_ratio()
	return {
		blueprint = player.is_cursor_blueprint(),
		record = player.cursor_record ~= nil,
		ghost = player.cursor_ghost ~= nil,
		wire = player.drag_target ~= nil,
		damaged = ratio ~= nil and ratio < 1,
	}
end

--- Whether a click on an ME block opens its window: exactly when the game opens the window of an entity with one
--- (a chest) for the same cursor. The click is the game's "open GUI" control, which is also the build and use
--- click: with a tool in the cursor the game uses the tool and opens nothing, so the ME window must not open either
--- (opening it would end the tool's action). `stack`: the cursor stack (or any item stack, nil for none); `flags`:
--- cursor_flags(). Returns the answer and a short reason.
function M.click_opens(stack, flags)
	flags = flags or {}
	if flags.blueprint or flags.record then return false, "blueprint" end
	if flags.ghost then return false, "ghost" end
	if flags.wire then return false, "wire" end
	if not (stack and stack.valid_for_read) then return true, "empty" end
	local proto = stack.prototype
	if TOOL_TYPES[proto.type] or stack.is_selection_tool then return false, proto.type end
	if WIRES[stack.name] then return false, "wire" end
	if proto.flags and proto.flags["only-in-cursor"] then return false, "cursor-tool" end
	if proto.place_result or proto.place_as_tile_result then return false, "build" end
	if proto.type == "repair-tool" and flags.damaged then return false, "repair" end
	return true, "item"
end

--- The open key on an entity, or the vanilla window of an entity that has one: open the ME window instead.
--- Returns true when the entity has an ME window.
--- issue #659: function(player, ghost) -> true when it opened the ME window of a ghost (scripts/fork-me-ghostwin.lua)
M.ghost_open = nil
--- issue #659: the ghost whose stand-in `entity` is (nil: none; scripts/fork-me-ghostwin.lua sets it)
M.ghost_of = function(entity) return nil end

function M.open_entity(player, entity)
	if not (entity and entity.valid) then return false end
	if entity.type == "entity-ghost" then return M.ghost_open ~= nil and M.ghost_open(player, entity) or false end
	local open = openers[entity.name] or (M.kind_of and openers[M.kind_of(entity.name) or ""])
	if not open then return false end
	local b = storage.fork_me_gui_bypass
	if b and b[player.index] == entity.unit_number then
		b[player.index] = nil
		return true                                   -- the vanilla window, asked for by the ME window
	end
	if not player.can_reach_entity(entity) then return true end
	local frame, name = M.window_of(player)
	if frame and frame.tags.unit == entity.unit_number and not frame.tags.via and windows[name] and open == windows[name].open then
		player.opened = frame                         -- already open (the open key and on_gui_opened both fire)
		return true
	end
	open(player, entity)
	return true
end

--- The "Back" button: the window of the block `unit` that the open window came from. `M.back_hooks`: functions(player, via)
--- asked first; one that opened something returns true (issue #902: the wireless terminal's window is not the one its access
--- point opens on a click, and the access point is out of reach as a rule).
M.back_hooks = {}
function M.go_back(player, unit)
	local via = M.entity_by_unit(unit)
	if not (via and via.valid) then M.close_window(player, true) return end
	for _, hook in ipairs(M.back_hooks) do
		if hook(player, via) then return end
	end
	M.open_entity(player, via)
end

--- every GUI event of the mod (click, text, elem, checked, switch, selection, confirmed)
function M.dispatch(event)
	local el = event.element
	if not (el and el.valid) then return false end
	local act = el.tags and el.tags.fork_me_act
	if not act then return false end
	local player = game.get_player(event.player_index)
	if M.is_pedia_click(event, player, el) then return true end          -- (issue #954)
	M.retake(player)                                                      -- (issue #953: the player is back at the window)
	if act == "close" then
		M.close_window(player, true)
		return true
	elseif act == "back" then                       -- back to the terminal a drive or cell window came from
		M.go_back(player, el.tags.via)
		return true
	elseif act == "block_slot" then                 -- issue #28: the block's slots
		if event.name ~= defines.events.on_gui_click then return true end
		local frame, name = M.window_of(player)
		local def = name and windows[name]
		local entity = frame and M.entity_of(player, frame)
		local cursor, inv, remote = M.hand(player)
		if not entity then return true end
		local why, out = M.block_click(def, entity, el.tags.slot, cursor, inv, event.shift or remote)
		if remote and not why and out then M.moved_text(player) end
		refused(player, why, def)
		M.refresh_one(player)
		return true
	end
	local fn = actions[act]
	if not fn then return false end
	fn(event, player, el)
	return true
end

--- Issue #585 (tests): the handler of element `el`'s action called for `player` (a stand-in: dispatch looks the player up by
--- index), as dispatch calls it. False when the element has no registered action.
function M.run_action(event, player, el)
	if M.is_pedia_click(event, player, el) then return true end                                             -- (issue #954)
	M.retake(player)
	if el.tags and el.tags.fork_me_act == "back" then M.go_back(player, el.tags.via) return true end      -- (issue #902)
	local fn = actions[el.tags and el.tags.fork_me_act]
	if not fn then return false end
	fn(event, player, el)
	return true
end

--- Issue #542: on_gui_inventory_action of the pane's inventory element: what the game leaves to the mod (shift + click,
--- control + click, their right click halves; in remote view every click) goes to the window's block (inventory_action),
--- a refusal says why. Returns true when the element is the mod's.
function M.on_inventory_action(event)
	local el = event.element
	local act = el and el.valid and el.tags and el.tags.fork_me_act
	if act ~= "inventory" and act ~= "block_inventory" then return false end
	M.retake(game.get_player(event.player_index))                    -- (issue #953)
	M.pane_click(game.get_player(event.player_index), el.tags, el.inventory, event.slot, event.action)
	return true
end

--- what on_inventory_action does for `player` (or a stand-in): the element's `tags`, its inventory, the slot and the action
function M.pane_click(player, tags, shown, slot, action)
	local frame, name = M.window_of(player)
	local def = name and windows[name]
	local entity = frame and M.entity_of(player, frame)
	if not entity then return end
	local why
	if tags.fork_me_act == "block_inventory" then                     -- issue #543: a block's slots
		local cursor, inv, remote = M.hand(player)
		local out
		why, out = M.block_action(def, entity, shown, slot, action, cursor, inv, remote, tags.offset)
		if remote and not why and out then M.moved_text(player) end
	elseif not M.player_inventory(player) then           -- (issue #950: out of reach since the pane was built)
		why = "no-inventory"
	else
		why = M.inventory_action(shown, slot, action, def, entity, M.in_remote_view(player))
	end
	refused(player, why, def)
	M.refresh_one(player)
end

--- Hooks that see an ME window being closed before it is treated as closed: fn(player, window) returns true when the
--- window is to stay (the picker of issue #94 takes the close keys of the popup above it)
local closed_hooks = {}
function M.on_window_closed(fn) closed_hooks[#closed_hooks + 1] = fn end

--- on_gui_closed: our window was closed (E, Escape, another GUI opened)
function M.on_closed(event)
	if event.gui_type == defines.gui_type.script_inventory then
		--- issue #542: the hand-over buffer of a window opened by 0.5.10 (a save loaded without on_configuration_changed, which
		--- closes it) was closed: its stacks go back to the player, its anchored frame goes (drop_buffer); and the frame anchored
		--- to a script inventory of a save made with #30
		local player = game.get_player(event.player_index)
		if player then M.drop_buffer(player) end
		return false
	end
	local el = event.element
	if el and el.valid and el.name == "fork_me_window" then
		if releasing then return true end                   -- (issue #953: it stays, behind the Factoriopedia)
		--- the open key's own game action can close the window in the tick it was opened (an entity without a
		--- vanilla window): keep it open then
		local player = game.get_player(event.player_index)
		if el.tags.opened_tick == game.tick and player then
			player.opened = el
			return true
		end
		if player then
			for _, hook in ipairs(closed_hooks) do
				if hook(player, el) then return true end
			end
		end
		if player then M.close_window(player, true) else el.destroy() end
		return true
	end
	return false
end

--- the refresh of one open window: the hooks, the window's own, the pane; false when it is to close
function M.refresh_window(player, frame, def)
	local ok = true
	for _, hook in ipairs(M.refresh_hooks) do
		if hook(player, frame) == false then ok = false end
	end
	ok = ok and (def.refresh and def.refresh(player, frame))
	if ok == false then return false end
	if frame.valid then follow_inventory(player, frame) end
	return true
end

--- every 60 ticks (terminal module): refresh the open windows (one per player), close those whose entity is
--- gone or out of reach; the pane follows the player's inventory (follow_inventory)
function M.refresh_all()
	local n = 0
	for _, player in pairs(game.connected_players) do
		if storage.fork_me_gui_parked then M.return_parked(player) end
		local picker = player.gui.screen.fork_me_picker      -- one that an Escape hid (scripts/fork-me-picker.lua)
		if picker and picker.valid and not picker.visible and picker.tags.cancel_tick ~= game.tick then picker.destroy() end
		for _, hook in ipairs(M.player_hooks) do hook(player) end
		local frame, name = M.window_of(player)
		if frame and n < REFRESH_MAX then
			n = n + 1
			local def = windows[name]
			local due = frame.tags.pedia                         -- (issue #953: released for a time only)
			if due and due > 0 and game.tick >= due then M.retake(player) end
			if not def then
				M.close_window(player, true)
			elseif player.opened ~= frame and not M.is_released(player, frame) then
				M.close_window(player)                     -- dying or another GUI closed it without an event
			elseif not M.refresh_window(player, frame, def) then
				M.close_window(player, true)
			end
		end
	end
end

--- refresh the player's window now (after a button changed something)
function M.refresh_one(player)
	local frame, name = M.window_of(player)
	local def = frame and windows[name]
	if def and def.refresh and def.refresh(player, frame) == false and frame.valid then M.close_window(player, true) end
end

--- Issue #179: a player was removed from the game: what the windows kept for them goes (the parked items of remote view and a
--- hand-over buffer of a 0.5.10 save, like the game drops a removed player's own inventory)
function M.forget_player(index)
	for _, key in ipairs({ "fork_me_gui_parked", "fork_me_gui_buffer" }) do
		local list = storage[key]
		local p = list and list[index]
		if p then
			if p.inv and p.inv.valid then p.inv.destroy() end
			list[index] = nil
		end
	end
end

--- a player left the game: the window closes
function M.on_left(player)
	if player and player.valid then M.close_window(player) end
end

--- The window's entity (by the unit number in its tags), nil when gone or out of reach. A window opened from a
--- terminal (tag `via`: the terminal's unit number) needs the terminal in reach, not the entity.
function M.entity_of(player, frame)
	local e = M.entity_by_unit(frame.tags.unit)
	if not (e and e.valid) then return nil end
	local via = M.entity_by_unit(frame.tags.via)
	if not M.reachable(player, (via and via.valid) and via or e) then return nil end
	return e
end

--- Issue #206: may the player use the window of `anchor` from where they stand? In reach, or by a hook of `remote_reach` (the
--- wireless terminal: `anchor` is an access point in range of the player's linked terminal, which has energy).
M.remote_reach = {}
function M.reachable(player, anchor)
	if player.can_reach_entity(anchor) then return true end
	for _, f in ipairs(M.remote_reach) do
		if f(player, anchor) then return true end
	end
	return false
end

--- Issue #206: functions(player, frame) run at the refresh of every open window before the window's own (the wireless terminal
--- pays its energy there); one that returns false closes the window. And functions(player, entity) the open key tries first
--- (the wireless terminal: an item in the cursor is linked to the network of the clicked block); one that returns true ends it.
M.refresh_hooks = {}
M.open_key_hooks = {}
--- Issue #322: functions(player) run at the refresh for every connected player, window or not (the ME Interface's
--- tooltip in the world follows the entity the player points at)
M.player_hooks = {}

--- a "Back" button to the terminal for a window opened from one
function M.back_button(parent, via)
	if not via then return nil end
	return parent.add{ type = "button", caption = { "fork-me-gui.back" }, tags = M.act("back", { via = via }) }
end

--- after a mod update every open ME window is closed (a window built by an older version may lack elements; the
--- frames anchored beside a script inventory of #30 and the hand-over buffers of 0.5.10 too: close_window hands their
--- stacks back, issue #542); the pane's slot signatures of 0.5.10 and before (storage.fork_me_gui_pane) are dropped
function M.close_all()
	for _, player in pairs(game.players) do
		M.close_window(player)
	end
	local bs = storage.fork_me_gui_buffer                  -- (a buffer of a player that is gone: forget_player's rule)
	for index in pairs(bs or {}) do M.forget_player(index) end
	storage.fork_me_gui_buffer = nil
	storage.fork_me_gui_open = nil
	storage.fork_me_gui_pane = nil
end

--- the text of a reason of the network module ([fork-me-net]: the network's state is a status-*, the rest error-*)
local NET_STATUS = { ["no-network"] = true, ["no-controller"] = true, ["conflict"] = true, ["no-power"] = true }
function M.net_message(why) return { "fork-me-net." .. (NET_STATUS[why] and "status-" or "error-") .. why } end

--- the definition of the window `name` (the tests' clicks in a window that no entity opens, the cell window)
function M.def_named(name) return windows[name] end

--- every registered window and what its pane does (the test that no window stays without one)
function M.window_list()
	local out = {}
	for name, def in pairs(windows) do
		out[name] = { pane = true, shift = def.shift ~= nil, control = def.control ~= nil, message = def.message ~= nil }
	end
	return out
end

--- issue #659: the name and definition of the window of entities named `entity_name` (nil: none)
function M.window_for(entity_name)
	local open = openers[entity_name] or (M.kind_of and openers[M.kind_of(entity_name) or ""])
	if not open then return nil end
	for name, def in pairs(windows) do if def.open == open then return name, def end end
	return nil
end

--- the window definition of an entity's window (the tests' clicks)
function M.def_of(entity)
	if not (entity and entity.valid) then return nil end
	local open = openers[entity.name] or (M.kind_of and openers[M.kind_of(entity.name) or ""])
	for _, def in pairs(windows) do if def.open == open then return def end end
	return nil
end

return M
