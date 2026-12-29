--- Runtime test of me-network issue #918: a crafting job never hands a machine less fluid than its crafts need, and loses none.
--- The engine rounds what set_fluid gets down to a grid of 2^-24, and a recipe of 200 does not start with one grid step less.
--- The jobs' extra 0.01 was not on that grid: every hand-over left a remainder of 1e-8 that the job's pool dropped, so a stock
--- of 300 was 99.999999990463 after a craft of 200. The next job (that stock and one craft of 100) counted it as 200, handed
--- the machine 199.999999940395 and waited for it until it failed.
--- Recipes of runtimemod's data.lua: 200 water + 1 iron plate -> 1 token, 1 iron plate -> 100 water, the same two of steam. Each
--- lane is a network of its own (a CPU, a provider with both patterns, two or three machines), with a stock and jobs one after the other:
---   * 300, two jobs of one token: exactly 100 left after the first, the second makes 100 more and ends, 0 left;
---   * a stock that is too small already (99.999999990463 and 199.999999940395, as saves hold them): the job ends, and the
---     second amount needs no craft of water;
---   * 12 tokens from 2399.999999940395 in two machines (several crafts per hand-over, runs added to working machines) and in
---     three; from 3000 exactly 600 are left;
---   * steam at 15 and at 200 °C, each a little short;
--- each as crafting and as processing patterns. No machine keeps fluid.
---   * a processing pattern of 14.4 whose recipe takes 14.400000035762787 (14.4 rounded up to the grid): the 35 crafts of a
---     stock of exactly 504 need 1.25e-6 more than that, the job ends all the same.
---   * the boxes (T.insert_fluid): an export bus fills a machine's box that lacks one grid step up to its capacity (a box as
---     large as one craft would wait for ever), and the network pays exactly that.
--- Loaded by control.lua: require("fluidfloor")(H) returns { setup, tick, running }.

local NET, AC, IO = "gregtorio-me-network", "gregtorio-me-autocraft", "gregtorio-me-io"
local BX, BY = 1320, -100                 -- (outside the cleared test area: its own ground)
local DX, DY, COLS = 32, 26, 4
local START, TIMEOUT = 760, 550        -- (after the timed test of feeding.lua, which more jobs at once slow down)
local MACHINE, TOKEN = "zz-devcheck-918-machine", "zz-devcheck-918-token"
local STEP = 1 / 16777216
local HOT = 200

--- { name, fluid, stock, tokens of each job, water left after each job (nil: about nothing), machines, hot (steam at 200 °C) }
local CASES = {
	{ "300, one after the other", "water", 300, { 1, 1 }, { 100, 0 }, 2 },
	{ "99.99999999", "water", 99.999999990463, { 1 }, {}, 2 },
	{ "199.99999994", "water", 199.999999940395, { 1 }, {}, 2 },
	{ "12 crafts", "water", 2399.999999940395, { 12 }, {}, 2, fed = true },
	{ "12 crafts at three machines", "water", 1799.999999940395, { 12 }, {}, 3 },
	{ "12 crafts of 3000", "water", 3000, { 12 }, { 600 }, 2 },
	{ "two temperatures", "steam", 99.999999990463, { 1 }, {}, 2, hot = 99.999999940395 },
}
local LANES = {}
for _, kind in ipairs({ "crafting", "processing" }) do
	for _, c in ipairs(CASES) do LANES[#LANES + 1] = { kind = kind, case = c } end
end
--- a pattern of 14.4 for a recipe of 14.400000035762787 (14.4 on the grid, as Gregtorio has it)
LANES[#LANES + 1] = { kind = "processing", case = { "35 crafts of 14.4", "grid", 504, { 35 }, {}, 2, name = "water", per = 14.4 } }

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}
	local function exact(n) return type(n) == "number" and string.format("%.12f", n) or "none" end
	local function origin(i) return BX + ((i - 1) % COLS) * DX, BY + math.floor((i - 1) / COLS) * DY end

	local function patterns(kind, c)
		local fluid = c[2]
		local use, make = "zz-devcheck-918-use-" .. fluid, "zz-devcheck-918-make-" .. fluid
		if kind == "crafting" then return { { kind = kind, recipe = use }, { kind = kind, recipe = make } } end
		local plate = { key = "iron-plate", amount = 1 }
		if c.per then
			return { { kind = kind, recipe = use, inputs = { plate, { key = "fluid/" .. c.name, amount = c.per } },
				outputs = { { key = TOKEN, amount = 1 } } } }
		end
		return { { kind = kind, recipe = use, inputs = { plate, { key = "fluid/" .. fluid, amount = 200 } },
				outputs = { { key = TOKEN, amount = 1 } } },
			{ kind = kind, recipe = make, inputs = { plate }, outputs = { { key = "fluid/" .. fluid, amount = 100 } } } }
	end

	function T.setup(s)
		local fails, lanes = {}, {}
		local rows = math.ceil((#LANES + 1) / COLS)
		for x = BX, BX + COLS * DX, 32 do
			for y = BY, BY + rows * DY, 32 do s.request_to_generate_chunks({ x, y }, 1) end
		end
		s.force_generate_chunk_requests()
		local tiles = {}
		for x = BX - 4, BX + COLS * DX do
			for y = BY - 6, BY + rows * DY do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		for _, e in pairs(s.find_entities_filtered{ area = { { BX - 4, BY - 6 }, { BX + COLS * DX, BY + rows * DY } } }) do
			if e.type ~= "character" then e.destroy() end
		end
		for i, l in ipairs(LANES) do
			local c = l.case
			local what = "fluidfloor " .. l.kind .. " " .. c[1]
			local x, y = origin(i)
			power(s, fails, what, x, y)
			me_place(s, fails, what, "substation", x + 10, y + 9)
			local ctrl = me_place(s, fails, what, "me-network-controller", x + 7, y)
			local drive = me_drive(s, fails, what, x + 8.5, y - 0.5, { ["iron-plate"] = 100 })
			local tank = me_drive(s, fails, what, x + 8.5, y + 3.5, {}, "16k", true)
			if tank then
				remote.call(NET, "store_fluid_in_drive", tank, c.name or c[2], c[3])
			end
			local cpu = place_cpu(s, fails, what, x + 11, y)
			local p = me_place(s, fails, what, "me-pattern-provider", x + 14.5, y + 5.5)
			local ms = {}
			for m = 1, c[6] do
				local d = ({ { 2, 0 }, { -2, 0 }, { 0, 2 } })[m]
				ms[m] = me_place(s, fails, what, MACHINE, x + 14.5 + d[1], y + 5.5 + d[2])
			end
			if p then give_patterns(p, patterns(l.kind, c), fails) end
			me_connect(fails, what, { ctrl, drive, tank, cpu, p })
			lanes[i] = { ctrl = ctrl, ms = ms }
		end
		--- the export bus at a machine
		local x, y = origin(#LANES + 1)
		local what = "fluidfloor bus"
		power(s, fails, what, x, y)
		local ctrl = me_place(s, fails, what, "me-network-controller", x + 7, y)
		local tank = me_drive(s, fails, what, x + 8.5, y - 0.5, {}, "16k", true)
		if tank then remote.call(NET, "store_fluid_in_drive", tank, "water", 5000) end
		local bus = me_place(s, fails, what, "me-export-bus", x + 12.5, y + 0.5, { direction = defines.direction.south })
		local m = me_place(s, fails, what, MACHINE, x + 12.5, y + 2.5)
		if m then m.set_recipe("zz-devcheck-918-use-water") end
		me_connect(fails, what, { ctrl, tank, bus })
		storage.fluidfloor918_scene = { lanes = lanes, bus = { ctrl = ctrl, bus = bus, m = m } }
		return fails
	end

	function T.tick()
		local tick = game.tick
		local st = storage.fluidfloor918
		if tick < START or (st and st.done) then return end
		local sc = storage.fluidfloor918_scene
		local first = not st
		if first then
			st = { problems = {}, lanes = {}, fed = 0 }
			storage.fluidfloor918 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end

		if first then
			local b = sc.bus
			if b.ctrl and b.bus and b.m then
				local cap = b.m.get_fluid_capacity(1)
				b.m.set_fluid(1, { name = "water", amount = cap - STEP })
				local have, stock = b.m.get_fluid(1).amount, remote.call(NET, "fluid_count", b.ctrl, "water")
				expect(have < cap, "bus: the box is not one step short: " .. exact(have) .. " of " .. exact(cap))
				remote.call(IO, "set_bus_filters", b.bus, { "fluid/water" })
				remote.call(IO, "step", b.bus)
				local now, left = b.m.get_fluid(1).amount, remote.call(NET, "fluid_count", b.ctrl, "water")
				expect(now == cap, "bus: a box of " .. exact(cap) .. " that lacks a grid step was not filled: " .. exact(now))
				expect(stock - left == now - have, "bus: the network gave " .. exact(stock - left) .. ", the box got " .. exact(now - have))
			else
				expect(false, "bus: entities missing")
			end
		end

		if first then
			for i, l in ipairs(LANES) do
				local c, e = l.case, sc.lanes[i]
				if c.hot and e.ctrl then
					local got = remote.call(NET, "insert_fluid", e.ctrl, c[2], c.hot, HOT)
					expect(got == c.hot, l.kind .. ", " .. c[1] .. ": the hot steam did not go in: " .. exact(got))
				end
			end
		end

		local open = false
		for i, l in ipairs(LANES) do
			local c, e = l.case, sc.lanes[i]
			local ls = st.lanes[i]
			if not ls then
				ls = { n = 0 }
				st.lanes[i] = ls
			end
			local what = l.kind .. ", " .. c[1] .. ": "
			if not ls.over then
				local function stock()
					return remote.call(NET, "fluid_count", e.ctrl, c.name or c[2]) + (c.hot and remote.call(NET, "fluid_count", e.ctrl, c[2], HOT) or 0)
				end
				local job = ls.job and (remote.call(AC, "job", ls.job) or { status = "gone" })
				if not (e.ctrl and e.ctrl.valid and #e.ms == c[6]) then
					expect(false, what .. "entities missing")
					ls.over = true
				elseif not job or job.status == "done" then
					if job then
						if c.fed then ls.fed = job.fed end
						local left, want = stock(), c[5][ls.n]
						if want then
							expect(left == want, what .. "left after job " .. ls.n .. ": " .. exact(left) .. ", expected exactly " .. want)
						else
							expect(math.abs(left) < 1e-6, what .. "left after job " .. ls.n .. ": " .. exact(left) .. ", expected nothing")
						end
						local made, all = remote.call(NET, "count", e.ctrl, TOKEN), 0
						for k = 1, ls.n do all = all + c[4][k] end
						expect(made == all, what .. "tokens made: " .. made .. ", expected " .. all)
						for _, m in ipairs(e.ms) do
							local held = 0
							for _, n in pairs(m.get_fluid_contents()) do held = held + n end
							expect(held == 0, what .. "a machine kept " .. exact(held))
						end
					end
					ls.n = ls.n + 1
					if c[4][ls.n] then
						local id, why, missing = remote.call(AC, "start", e.ctrl, TOKEN, c[4][ls.n])
						expect(id, what .. "job " .. ls.n .. " did not start: " .. serpent.line({ why, missing }))
						ls.job, ls.at = id, tick
						if not id then ls.over = true end
					else
						ls.over = true
					end
				elseif job.status == "failed" or job.status == "cancelled" or job.status == "gone" or tick > ls.at + TIMEOUT then
					local held = {}
					for _, m in ipairs(e.ms) do held[#held + 1] = exact(m.fluids_count > 0 and (m.get_fluid(1) or {}).amount) end
					expect(false, what .. "job " .. ls.n .. " hangs: " .. serpent.line({ job.status, job.wait, job.done, job.total }, { comment = false })
						.. "; in the machines " .. table.concat(held, " / "))
					ls.over = true
				end
			end
			if not ls.over then open = true end
		end
		if open then return end
		local fed = {}
		for i, l in ipairs(LANES) do
			if l.case.fed and st.lanes[i].fed then
				fed[#fed + 1] = l.kind .. " " .. st.lanes[i].fed
				expect(st.lanes[i].fed > 0, l.kind .. ": no runs were added to a working machine, the test misses M.top_up")
			end
		end
		st.done = true
		me_report("FLUIDFLOOR", "jobs hand out the full amount of a fluid and lose none (issue #918)", problems, #LANES
			.. " networks: stocks of 300 and 3000 exact after the jobs, stocks a grid step short finish; runs added to working machines: "
			.. table.concat(fed, ", ") .. "; an export bus fills the last grid step of a box")
	end

	function T.running(check) check(storage.fluidfloor918 and storage.fluidfloor918.done, "the full amount of a fluid at a hand-over") end

	return T
end
