--- Runtime test of me-network issue #844: the number fields take SI suffixes and arithmetic, as the vanilla ones do.
--- * the parser (remote gregtorio-me-gui parse_number): 5k, 5K, 1.5M, 2g, 2b, 64*5, 16k/4, (3+2)*50, 2^10, a negative
---   number where the field allows one and not where it does not, and nothing for 64*, abc, 5kk, an empty text and 1/0;
--- * the fields, through a stand-in player with a GUI and the windows' own handlers (remote stand_in_type): the terminal's
---   craft amount, an ME Interface's stock amount and its priority, the Level Emitter's amount, the ME Drive's priority,
---   the ME Quantum Bridge's frequency (Enter only), a Pattern Terminal amount with a fraction and the picker's temperature:
---   2k typed and confirmed sets 2000 and the field shows 2000; 64* typed (text changed) keeps the stored value; an invalid
---   text confirmed keeps it, says so and the field shows the stored value again.
--- Loaded by control.lua like cursorslot.lua.

local GUI, IO, EM, QB, PT = "gregtorio-me-gui", "gregtorio-me-io", "gregtorio-me-emitter", "gregtorio-me-qbridge",
	"gregtorio-me-pattern-terminal"
local BX, BY = 330, 100                  -- (inside the cleared test area, TEST_RADIUS of control.lua; clear of the other tests)
local CHECK = 150
local WHO = "numinput844"
local INDEX = 9844

local BLOCKS = {
	{ "term", "me-terminal" },
	{ "interface", "me-network-interface" },
	{ "emitter", "me-level-emitter" },
	{ "drive", "me-drive" },
	{ "qbridge", "me-quantum-bridge" },
	{ "pattern", "me-pattern-terminal" },
}

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}

	function T.setup(s)
		local fails = {}
		local what = "number input"
		power(s, fails, what, BX, BY)
		local ctrl = me_place(s, fails, what, "me-network-controller", BX + 7, BY)
		local list, scene = { ctrl }, { ctrl = ctrl }
		for i, b in ipairs(BLOCKS) do
			local e = me_place(s, fails, what, b[2], BX + 8.5 + 4 * i, BY + 0.5)
			scene[b[1]] = e
			list[#list + 1] = e
		end
		H.me_connect(fails, what, list)
		storage.numinput844_scene = scene
		return fails
	end

	function T.tick()
		if game.tick ~= CHECK then return end
		local st = { problems = {}, done = true }
		storage.numinput844 = st
		local problems = st.problems
		local function finish(note) me_report("NUMINPUT", "number fields: suffixes and arithmetic (issue #844)", problems, note) end
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		local function line(t) return serpent.line(t, { comment = false }) end
		local g = function(fn, ...) return remote.call(GUI, fn, ...) end

		--- the parser
		local INT, NEG, DEC = {}, { negative = true }, { decimal = true }
		for _, c in ipairs({
			{ "5k", INT, 5000 }, { "5K", INT, 5000 }, { "1.5M", INT, 1500000 }, { "1.5m", INT, 1500000 }, { "2g", INT, 2e9 },
			{ "2G", INT, 2e9 }, { "2b", INT, 2e9 }, { "2B", INT, 2e9 }, { "64*5", INT, 320 }, { "16k/4", INT, 4000 },
			{ "(3+2)*50", INT, 250 }, { "2^10", INT, 1024 }, { " 42 ", INT, 42 }, { "-5", NEG, -5 }, { "-5", INT, nil },
			{ "10-3", INT, 7 }, { "7/2", INT, 4 }, { "7/2", DEC, 3.5 }, { "0.5k", INT, 500 }, { ".5k", INT, 500 },
			{ "64*", INT, nil }, { "5k+", INT, nil }, { "abc", INT, nil }, { "5kk", INT, nil }, { "", INT, nil },
			{ "   ", INT, nil }, { "1/0", INT, nil }, { "5x", INT, nil }, { "1e5", INT, nil }, { "x", INT, nil },
			{ "2..5", INT, nil }, { "5;", INT, nil },
		}) do
			local got = g("parse_number", c[1], c[2])
			expect(got == c[3], "parse " .. line(c[1]) .. " " .. line(c[2]) .. ": " .. tostring(got) .. ", expected " .. tostring(c[3]))
		end
		expect(g("parse_number", "5000", { max = 1000 }) == 1000, "parse 5000 with max 1000: clamped")

		local sc = storage.numinput844_scene or {}
		for _, b in ipairs(BLOCKS) do
			if not (sc[b[1]] and sc[b[1]].valid) then return finish("the test blocks were not built") end
		end
		local inv = game.create_inventory(10)
		g("stand_in", WHO, { main = inv, index = INDEX, gui = true })
		local function open(e, what)
			local ok, err = pcall(g, "stand_in_open_entity", WHO, e)
			expect(ok and err ~= nil, what .. ": the window did not open: " .. tostring(err))
			return ok and err ~= nil
		end
		local function close() g("stand_in_close_window", WHO, false) end
		local function typed(what, act, text, confirm, field, value)
			local r = g("stand_in_type", WHO, act, text, confirm, field, value)
			expect(r, what .. ": no field " .. act)
			return r or {}
		end
		local function texts() return #g("stand_in_texts", WHO) end
		--- 2k confirmed: `get` gives 2000 and the field shows it; 64* while typing and "abc" on Enter keep it
		local function field_test(what, act, get, field, value, two_k)
			two_k = two_k or 2000
			local r = typed(what, act, "2k", true, field, value)
			expect(get() == two_k, what .. ": 2k confirmed: " .. line(get()))
			expect(r.text == tostring(two_k), what .. ": the field after 2k confirmed: " .. line(r.text))
			typed(what, act, "64*", false, field, value)
			expect(get() == two_k, what .. ": 64* typed changed it: " .. line(get()))
			local n = texts()
			r = typed(what, act, "abc", true, field, value)
			expect(get() == two_k, what .. ": abc confirmed changed it: " .. line(get()))
			expect(r.text == tostring(two_k), what .. ": the field after abc confirmed: " .. line(r.text))
			expect(texts() == n + 1, what .. ": abc confirmed said nothing")
			typed(what, act, "3*5", false, field, value)
			expect(get() == 15 or act == "qb_freq", what .. ": 3*5 typed: " .. line(get()))
		end

		--- the terminal's craft amount
		if open(sc.term, "terminal") then
			field_test("terminal amount", "term_amount", function() return remote.call("gregtorio-me-terminal", "player_amount", INDEX) end)
			close()
		end

		--- the ME Interface's stock amount (a row with an item) and its priority
		remote.call(IO, "set_interface_key", sc.interface, 1, "iron-plate", 10)
		if open(sc.interface, "interface") then
			field_test("interface amount", "if_amount", function()
				local c = remote.call(IO, "get_interface_config", sc.interface)[1]
				return c and c.amount
			end, "index", 1)
			field_test("interface priority", "if_priority", function()
				return remote.call(IO, "get_interface_priority", sc.interface)
			end, nil, nil, 1000)                                              -- (2k: clamped to the limit, 1000)
			typed("interface priority", "if_priority", "-2*3", true)
			expect(remote.call(IO, "get_interface_priority", sc.interface) == -6, "interface priority -2*3: "
				.. line(remote.call(IO, "get_interface_priority", sc.interface)))
			close()
		end

		--- the Level Emitter's amount
		if open(sc.emitter, "level emitter") then
			field_test("level emitter amount", "em_amount", function() return remote.call(EM, "get", sc.emitter).amount end)
			close()
		end

		--- the ME Drive's priority
		if open(sc.drive, "drive") then
			field_test("drive priority", "drive_priority", function() return remote.call("gregtorio-me-network", "get_priority", sc.drive) end,
				nil, nil, 1000)
			close()
		end

		--- the ME Quantum Bridge's frequency (set on Enter only)
		if open(sc.qbridge, "quantum bridge") then
			local function freq() return remote.call(QB, "info", sc.qbridge).freq end
			field_test("quantum bridge frequency", "qb_freq", freq)
			typed("quantum bridge frequency", "qb_freq", "", true)
			expect(freq() == 0, "quantum bridge frequency: empty confirmed unlinks: " .. line(freq()))
			close()
		end

		--- a Pattern Terminal amount with a fraction (a processing editor of 2 iron plates -> 1 gear)
		local ed = remote.call(PT, "new_editor")
		ed.mode = "processing"
		ed.inputs[1] = { key = "iron-plate", amount = 2 }
		ed.outputs[1] = { key = "iron-gear-wheel", amount = 1 }
		remote.call(PT, "set_player_editor", INDEX, ed)
		if open(sc.pattern, "pattern terminal") then
			local function amount()
				local e = remote.call(PT, "player_editor", INDEX)
				return e and e.inputs[1] and e.inputs[1].amount
			end
			field_test("pattern amount", "pat_amount", amount, "which", "inputs")
			local r = typed("pattern amount", "pat_amount", "1.5k/4", true, "which", "inputs")
			expect(amount() == 375, "pattern amount 1.5k/4: " .. line(amount()))
			r = typed("pattern amount", "pat_amount", "7/2", true, "which", "inputs")
			expect(amount() == 3.5 and r.text == "3.5", "pattern amount 7/2 (a fraction): " .. line({ amount(), r.text }))
			close()
		end
		remote.call(PT, "set_player_editor", INDEX, nil)

		--- the picker's temperature (negative allowed; empty: none)
		local function temp(tags, text, confirm) return g("picker_temp_view", WHO, tags, text, confirm) end
		local v = temp({ temperature = 15 }, "2k", true)
		expect(v.temperature == 2000 and v.text == "2000", "temperature 2k confirmed: " .. line(v))
		v = temp({ temperature = 15 }, "64*", false)
		expect(v.temperature == 15, "temperature 64* typed: " .. line(v))
		v = temp({ temperature = 15 }, "abc", true)
		expect(v.temperature == 15 and v.text == "15", "temperature abc confirmed: " .. line(v))
		v = temp({ temperature = 15 }, "-10*2", true)
		expect(v.temperature == -20, "temperature -10*2 confirmed: " .. line(v))
		v = temp({ temperature = 15 }, "", false)
		expect(v.temperature == nil, "temperature emptied: " .. line(v))

		g("stand_in_forget", WHO)
		inv.destroy()
		finish("the parser; 2k, 64* and an invalid text in the terminal amount, interface amount and priority, level emitter "
			.. "amount, drive priority, quantum bridge frequency, pattern amount (a fraction) and the picker's temperature")
	end

	function T.running(check) check(storage.numinput844 and storage.numinput844.done, "number fields: suffixes and arithmetic") end

	return T
end
