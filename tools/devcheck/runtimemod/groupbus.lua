--- Runtime test of me-network issue #363: the Group Filter Card on the ME Import Bus and ME Export Bus. A network with iron and
--- copper plates, gears and stone; an export bus on chest A and an import bus on chest B, each with the card:
---   * the export bus with the text "*-plate" puts plates into A and no gears or stone, a key that comes into the network later
---     ("steel-plate") too; with no text it exports nothing;
---   * the import bus with the text "stone|iron-ore" takes the stone and the iron ore from B and leaves the wood; with no text
---     it takes everything;
---   * the text goes with a blueprint tag and a settings paste;
---   * issue #860: a text of more than 200 characters (the old limit) whose deciding term is past character 200 is kept whole
---     and decides (the export bus leaves the iron plates out), and goes with a paste and a blueprint tag; a text over the
---     limit (1000, GF.MAX_LENGTH) is cut to it, never inside a UTF-8 character; the last bus keeps a long text for the
---     save and load of control.lua's schedule digest;
---   * issue #860, the window (a stand-in player): a long text typed into the field is stored whole and the refresh leaves it,
---     the count says its length; a text of spaces only is not written over by the refresh; a text over the limit is cut in
---     the field at once, with a flying text, and the count is at the limit;
---   * issue #867: GF.fit_edit cuts only what an edit put in (a character typed into a text at the limit is refused, a paste
---     into the middle keeps what fits and the text after it), never inside a UTF-8 character, and gives the caret behind the
---     kept part; in the window a character typed into the middle of a full text leaves the text as it was.
--- Loaded by control.lua: require("groupbus")(H) returns { setup, tick, running }.

local NET, IO, GUI = "gregtorio-me-network", "gregtorio-me-io", "gregtorio-me-gui"
local BX, BY = -150, -70              -- (inside the cleared test area, TEST_RADIUS of control.lua; clear of the other tests)
local START = 140
local CARD = "me-group-filter-card"
local MAX_LENGTH = 1000               -- (scripts/fork-me-groupfilter.lua, GF.MAX_LENGTH; issue #860)
local GF = require("__me-network__/scripts/fork-me-groupfilter")   -- (issue #867: fit_edit; the module needs no other)

--- issue #860: n terms that match nothing, negated and joined by &: true for every key, about 17 characters a term
local function pad(n)
	local t = {}
	for i = 1, n do t[i] = string.format("!no-such-item-%02d", i) end
	return table.concat(t, "&")
end

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}
	local SOUTH = { direction = defines.direction.south }

	function T.setup(s)
		local fails = {}
		local what = "group filter buses"
		power(s, fails, what, BX, BY)
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local drive = H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, { ["iron-plate"] = 200, ["copper-plate"] = 200,
			["iron-gear-wheel"] = 50, stone = 50, [CARD] = 4 })
		local members = { ctrl, drive }
		for _, x in pairs({ 10.5, 12.5, 14.5 }) do
			local name = x == 12.5 and "me-import-bus" or "me-export-bus"
			members[#members + 1] = me_place(s, fails, what, name, BX + x, BY + 0.5, SOUTH)
			me_place(s, fails, what, "iron-chest", BX + x, BY + 1.5)
		end
		for x = 9.5, 14.5 do me_place(s, fails, what, "me-cable", BX + x, BY - 0.5) end
		H.me_connect(fails, what, members)
		return fails
	end

	function T.tick()
		local st = storage.groupbus363
		if (st and st.done) or game.tick < START then return end
		st = { problems = {}, done = true }
		storage.groupbus363 = st
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local s = game.surfaces[1]
		local function find(name, x, y) return s.find_entity(name, { BX + x, BY + y }) end
		local function report()
			me_report("GROUPBUS", "Group Filter Card on the import and export bus", problems, "export by a text, a new key too, no "
				.. "text exports nothing; import by a text, no text imports everything; blueprint tag and paste; a text over 200 "
				.. "characters, the limit, the window's field")
		end
		local ctrl, E, I, E2 = find("me-network-controller", 7, 0), find("me-export-bus", 10.5, 0.5), find("me-import-bus", 12.5, 0.5),
			find("me-export-bus", 14.5, 0.5)
		local A, B = find("iron-chest", 10.5, 1.5), find("iron-chest", 12.5, 1.5)
		if not (ctrl and E and I and E2 and A and B) then expect(false, "entities missing") return report() end
		local inv = game.create_inventory(2)
		local function put(bus)
			inv[1].set_stack{ name = CARD, count = 1 }
			local why = remote.call(IO, "bus_card_click", bus, 1, inv[1], inv, false)
			return why == nil and not inv[1].valid_for_read
		end
		local a, b = A.get_inventory(defines.inventory.chest), B.get_inventory(defines.inventory.chest)
		local function step(bus, n) for _ = 1, n or 1 do remote.call(IO, "step", bus) end end
		--- the export bus
		expect(put(E), "the card goes into the export bus")
		remote.call(IO, "set_bus_gtext", E, "*-plate")
		step(E, 4)
		expect(a.get_item_count("iron-plate") > 0 and a.get_item_count("copper-plate") > 0, "the export bus put plates into A: "
			.. a.get_item_count("iron-plate") .. ", " .. a.get_item_count("copper-plate"))
		expect(a.get_item_count("iron-gear-wheel") == 0 and a.get_item_count("stone") == 0, "the export bus put gears or stone into A")
		remote.call(NET, "insert", ctrl, "steel-plate", 20)
		step(E, 6)
		expect(a.get_item_count("steel-plate") > 0, "a plate new in the network is exported too: " .. a.get_item_count("steel-plate"))
		a.clear()
		remote.call(IO, "set_bus_gtext", E, "")
		step(E, 2)
		expect(a.is_empty(), "with no text the export bus exports nothing")
		--- issue #860: a long text whose "!iron-plate" is past character 200
		local long = pad(30) .. "&!iron-plate&*-plate"
		remote.call(NET, "insert", ctrl, "iron-plate", 20)
		remote.call(NET, "insert", ctrl, "copper-plate", 20)
		remote.call(IO, "set_bus_gtext", E, long)
		local got = (remote.call(IO, "get_bus", E) or {}).gtext
		expect(#long > 200 and got == long, "the bus keeps the whole text of " .. #long .. " characters: " .. tostring(got and #got))
		step(E, 6)
		expect(a.get_item_count("copper-plate") > 0 and a.get_item_count("iron-plate") == 0 and a.get_item_count("iron-gear-wheel") == 0,
			"the long text exports copper plates, no iron plates (its term past character 200) nor gears: "
			.. a.get_item_count("copper-plate") .. ", " .. a.get_item_count("iron-plate") .. ", " .. a.get_item_count("iron-gear-wheel"))
		a.clear()
		remote.call(IO, "paste", E, E2)
		expect((remote.call(IO, "get_bus", E2) or {}).gtext == long, "a settings paste carries the long text")
		remote.call(IO, "built", E2, { fork_me_bus = { filters = {}, gtext = long .. "&*" } })
		expect((remote.call(IO, "get_bus", E2) or {}).gtext == long .. "&*", "a blueprint tag carries the long text")
		local over = string.rep("a", MAX_LENGTH + 200)
		remote.call(IO, "set_bus_gtext", E2, over)
		got = (remote.call(IO, "get_bus", E2) or {}).gtext
		expect(got == over:sub(1, MAX_LENGTH), "a text over the limit is cut to " .. MAX_LENGTH .. ": " .. tostring(got and #got))
		remote.call(IO, "set_bus_gtext", E2, string.rep("a", MAX_LENGTH - 1) .. "\195\164")   -- (an a-umlaut: 2 bytes)
		got = (remote.call(IO, "get_bus", E2) or {}).gtext
		expect(got == string.rep("a", MAX_LENGTH - 1), "the cut does not split a UTF-8 character: " .. tostring(got and #got))
		remote.call(IO, "set_bus_gtext", E, "")
		remote.call(IO, "set_bus_gtext", E2, "")
		--- issue #867: an edit over the limit keeps the text around it
		local full, A = string.rep("a", MAX_LENGTH), string.rep("a", 500)
		local t, caret, cut = GF.fit_edit(full, A .. "Y" .. A)
		expect(cut and t == full and caret == 500, "a character typed into a text at the limit is refused, the caret stays: "
			.. serpent.line({ cut, t == full, caret }))
		local some = string.rep("a", MAX_LENGTH - 2)
		t, caret, cut = GF.fit_edit(some, some:sub(1, 10) .. "XYZ" .. some:sub(11))
		expect(cut and t == some:sub(1, 10) .. "XY" .. some:sub(11) and caret == 12, "a paste into the middle keeps what fits "
			.. "and the text after it: " .. serpent.line({ cut, t and t:sub(1, 14), caret }))
		t, caret, cut = GF.fit_edit("abc", string.rep("b", MAX_LENGTH + 100))
		expect(cut and t == string.rep("b", MAX_LENGTH) and caret == MAX_LENGTH, "a paste over the whole text keeps its start: "
			.. serpent.line({ cut, t and #t, caret }))
		local nine = string.rep("a", MAX_LENGTH - 1)
		t, caret, cut = GF.fit_edit(nine, nine .. "\195\164")
		expect(cut and t == nine and caret == MAX_LENGTH - 1, "a 2-byte character with room for 1 byte is refused whole: "
			.. serpent.line({ cut, t and #t, caret }))
		t, caret, cut = GF.fit_edit(nil, full .. "b")
		expect(cut and t == full and caret == MAX_LENGTH, "without the text before, the end is cut: " .. serpent.line({ cut, caret }))
		t, caret, cut = GF.fit_edit(full, "short")
		expect(not cut and t == "short" and caret == nil, "a text within the limit stays: " .. serpent.line({ cut, t, caret }))
		--- the import bus
		b.insert{ name = "stone", count = 30 }
		b.insert{ name = "iron-ore", count = 30 }
		b.insert{ name = "wood", count = 30 }
		expect(put(I), "the card goes into the import bus")
		remote.call(IO, "set_bus_gtext", I, "stone|iron-ore")
		step(I, 4)
		expect(b.get_item_count("stone") == 0 and b.get_item_count("iron-ore") == 0 and b.get_item_count("wood") == 30,
			"the import bus took " .. 30 - b.get_item_count("stone") .. " stone, " .. 30 - b.get_item_count("iron-ore")
			.. " iron ore, " .. 30 - b.get_item_count("wood") .. " wood (the text stone|iron-ore)")
		remote.call(IO, "set_bus_gtext", I, "")
		step(I, 4)
		expect(b.get_item_count("wood") == 0, "with no text the import bus takes everything: wood left " .. b.get_item_count("wood"))
		--- copying
		remote.call(IO, "set_bus_gtext", E, "*-plate")
		remote.call(IO, "paste", E, E2)
		expect((remote.call(IO, "get_bus", E2) or {}).gtext == "*-plate", "a settings paste carries the text: "
			.. serpent.line((remote.call(IO, "get_bus", E2) or {}).gtext))
		remote.call(IO, "built", E2, { fork_me_bus = { filters = {}, gtext = "copper-*" } })
		expect((remote.call(IO, "get_bus", E2) or {}).gtext == "copper-*", "a blueprint tag carries the text")
		remote.call(IO, "set_bus_gtext", E2, pad(40) .. "&copper-*")           -- (issue #860: kept for the save and load)
		--- issue #860: the window
		local FIELD = "fork_me_bus_gtext"
		remote.call(GUI, "stand_in", "groupbus860", { main = inv, index = 9860, gui = true })
		remote.call(GUI, "stand_in_open_entity", "groupbus860", E)
		local function typed(text)
			local v = remote.call(GUI, "stand_in_type", "groupbus860", "bus_gtext", text, false, nil, nil, true) or {}
			v.typed = v.text
			v.count = ((remote.call(GUI, "stand_in_named", "groupbus860", FIELD .. "_len") or {})[FIELD .. "_len"] or {}).caption
			return v
		end
		local function count(v) return type(v.count) == "table" and v.count[1] == "fork-me-gui.gfilter-length" and tonumber(v.count[2]) end
		local v = typed(long)
		expect(v.typed == long and v.refreshed == long and (remote.call(IO, "get_bus", E) or {}).gtext == long and count(v) == #long
			and tonumber(v.count[3]) == MAX_LENGTH, "a long text typed into the window is stored and kept by the refresh: "
			.. serpent.line({ v.refreshed and #v.refreshed, v.count }))
		v = typed("   ")
		expect(v.refreshed == "   " and (remote.call(IO, "get_bus", E) or {}).gtext == nil, "a text of spaces only is no filter "
			.. "and the refresh leaves it in the field: " .. serpent.line(v.refreshed))
		v = typed(long .. string.rep("&*", MAX_LENGTH))
		local texts = v.texts or {}
		local last = texts[#texts]
		expect(v.typed and #v.typed == MAX_LENGTH and v.refreshed == v.typed and (remote.call(IO, "get_bus", E) or {}).gtext == v.typed
			and count(v) == MAX_LENGTH, "a text over the limit is cut in the field: " .. serpent.line({ v.typed and #v.typed, v.count }))
		expect(type(last) == "table" and last[1] == "fork-me-gui.gfilter-cut" and tonumber(last[2]) == MAX_LENGTH,
			"a flying text says that the text was cut: " .. serpent.line(last))
		typed(string.rep("a", MAX_LENGTH))                                    -- (issue #867)
		v = typed(string.rep("a", 500) .. "Y" .. string.rep("a", MAX_LENGTH - 500))
		expect(v.typed == string.rep("a", MAX_LENGTH) and (remote.call(IO, "get_bus", E) or {}).gtext == v.typed,
			"a character typed into the middle of a full text leaves it as it was: " .. serpent.line({ v.typed and #v.typed,
			v.typed and v.typed:find("Y") }))
		remote.call(GUI, "stand_in_close_window", "groupbus860")
		remote.call(GUI, "stand_in_forget", "groupbus860")
		inv.destroy()
		return report()
	end

	function T.running(check) check(storage.groupbus363 and storage.groupbus363.done, "Group Filter Card on the import and export bus") end

	return T
end
