--- The Factoriopedia and the ME windows (issues #953 and #954).
---
--- The key that opens the Factoriopedia (the game's "open-factoriopedia", Alt + left click by default; a rebound key works as
--- well) does nothing over a slot of a mod's window, so M.open opens the page of the item or fluid the slot shows. The quality is
--- left out: a page is for all qualities (FactoriopediaID is a prototype). In both cases, and when the game itself opens
--- the Factoriopedia from what is under the mouse (the inventory pane, the quickbar, an entity), the ME window is released, so
--- that the search key reaches the Factoriopedia (scripts/fork-me-gui.lua, M.release).

local G = require("scripts.fork-me-gui")
local picker = require("scripts.fork-me-picker")

local M = {}

--- what has a page (the game's names of the prototypes' base types): with one of these under the mouse the key opens it
local PAGES = {}
for _, name in ipairs{ "item", "fluid", "recipe", "entity", "tile", "space-location", "ammo-category", "space-connection",
	"asteroid-chunk", "virtual-signal", "surface" } do PAGES[name] = true end

--- The key was pressed (`event`: its CustomInputEvent). Returns the name of the slot's page it opened ("item/iron-plate"), "game"
--- when the game opened one in front of the ME window, else nil.
function M.open(player, event)
	local window = G.window_of(player)
	if not window then return nil end
	local el = event.element
	if G.is_below(el, window) or G.is_below(el, player.gui.screen[picker.NAME]) then
		local proto, name = G.shown_prototype(el)
		if proto then
			G.release(player, { key = name, click = true })
			player.open_factoriopedia_gui(proto)
			return name
		end
	end
	local selected = event.selected_prototype
	if selected and PAGES[selected.base_type] then
		G.release(player)
		return "game"
	end
	return nil
end

script.on_event("fork-me-factoriopedia", function(event)
	local player = game.get_player(event.player_index)
	if player then M.open(player, event) end
end)

script.on_event("fork-me-toggle-menu", function(event)
	local player = game.get_player(event.player_index)
	if player then G.pedia_close_key(player, true) end
end)

return M
