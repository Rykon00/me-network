--- Runtime test of me-network issue #935: jobs of a network share the machines they both can use (M.claim of fork-me-autocraft.lua).
--- One network, Crafting CPUs without co-processors, recipes of 9.15 s a craft, 9 machines per group (their progress is pushed on each
--- tick, so that a craft takes FAST ticks; the crafting speed the mod reads stays 1, so a hand-over is 3 crafts):
---   * t60 to t1000, proc: a first job of that many crafts holds all 9 machines, a second one of 10 crafts starts 60 ticks later. It gets
---     its first machine within about one hand-over and ends long before the first one, which loses no more than the time of the
---     second one's crafts; proc: the same with a processing pattern;
---   * player: a player's job at the machines of an automation job gets all but one of them;
---   * auto: an automation job at the machines of a player's job gets one, never two;
---   * lack: a second job whose ingredient is still being made takes no machine from the first one before that;
---   * turn: two jobs at a single machine: the second one gets it after the time of a turn (TURN here) and the hand-over that is in it, and the first one gets it back.
---   * three, mixed, drop (issue #959, MORE): three jobs at two machines, three of automation or two of them and a player's: a job whose
---     only machine was promised to another one looked for the next turn and stopped the game. Every job gets a machine, and
---     in mixed one that gave its machine away gets one again; drop: one machine, and the job it is promised to is cancelled: the first one keeps it
---     and no longer counts as waiting.
--- In every group the products and ingredients are exact at the end, also of the jobs that are cancelled then.
--- Loaded by control.lua: require("sharejobs")(H) returns { setup, tick, on_tick, running }.

local NET, AC = "gregtorio-me-network", "gregtorio-me-autocraft"
local BX, BY = 1320, 60                  -- (outside the cleared test area: its own ground)
--- true: the numbers of docs/PERFORMANCE.md, in real time (nothing pushed) and with every first job (`devcheck.py runtime --ticks 17600`; the
--- test itself then fails, it expects the ticks of the sped-up crafts)
local MEASURE = false
local T0 = MEASURE and 1500 or 620       -- (late: the timed jobs of other tests)
local TURN = 100                         -- the time of a turn in this test (in a game M.TURN_TICKS, 1200)
local WAIT = MEASURE and 14500 or 660    -- ticks after T0 when what still runs is cancelled
local P = "zz-devcheck-935-"
local MACHINE = "zz-devcheck-929-machine"
local MACHINES, SECOND, FAST, LATE = 9, 10, MEASURE and 549 or 45, 60
local HANDOVER = 200                     -- ticks: a hand-over of 3 crafts, half of one on top (the top-up), the jobs' steps
local STOCK = 1300
local GROUPS = {
	{ id = "t60", x = 3, y = 12, first = 60, table = true, ends = true },
	{ id = "t100", x = 3, y = 17, first = 100, table = true, ends = true, measure = true },
	{ id = "t144", x = 3, y = 22, first = 144, table = true, measure = true },
	{ id = "t200", x = 3, y = 27, first = 200, table = true },
	{ id = "t1000", x = 3, y = 32, first = 1000, table = true, measure = true },
	{ id = "proc", x = 12, y = 12, first = 100, table = true, ends = true, processing = true },
	{ id = "player", x = 12, y = 17, first = 1000, second = 100, player = 2 },
	{ id = "auto", x = 12, y = 22, first = 1000, second = 100, player = 1 },
	{ id = "lack", x = 12, y = 27, first = 1000, second = 3 },
	{ id = "turn", x = 12, y = 32, first = 200, second = 20, n = 1, craft = 20 },
}

--- issue #959: `jobs` ("auto": automation, "player") of 200 crafts each; the next one starts when all before it have a machine. They run from
--- MORE_T0 to MORE_END, between the timed jobs of feeding.lua and of furnacefluid.lua (with more jobs at once each is stepped less often),
--- with a turn of their own (MORE_TURN): every machine is old enough for one. While the third job waits a craft takes SLOW ticks: the
--- job that gives its machine away looks for another one (every M.CLAIM_TICKS) before that machine is done.
local MORE_T0, MORE_END, MORE_TURN, SLOW = 440, 710, 1, 32
local MORE = {
	{ id = "three", x = 21, y = 12, n = 2, craft = 12, jobs = { "auto", "auto", "auto" } },
	{ id = "mixed", x = 21, y = 17, n = 2, craft = 12, jobs = { "auto", "auto", "player" } },
	{ id = "drop", x = 21, y = 22, n = 1, craft = 45, jobs = { "auto", "auto" } },
}

if not MEASURE then
	for i = #GROUPS, 1, -1 do if GROUPS[i].measure then table.remove(GROUPS, i) end end
end

return function(H)
	local me_place, me_report, power = H.me_place, H.me_report, H.power
	local T = {}
	local function line(t) return serpent.line(t, { comment = false }) end

	function T.setup(s)
		local fails = {}
		local what = "share jobs 935"
		local tiles = {}
		for x = BX - 4, BX + 50 do
			for y = BY - 8, BY + 40 do tiles[#tiles + 1] = { name = "grass-1", position = { x, y } } end
		end
		s.set_tiles(tiles)
		for _, e in pairs(s.find_entities_filtered{ area = { { BX - 4, BY - 8 }, { BX + 50, BY + 40 } }, force = { "neutral", "enemy" } }) do
			if e.type ~= "resource" then e.destroy() end
		end
		local function place(name, x, y) return me_place(s, fails, what, name, BX + x, BY + y) end
		power(s, fails, what, BX, BY)
		local ctrl = place("me-network-controller", 7, 0)
		local stock = { [P .. "mid-raw"] = STOCK }
		for _, g in ipairs(GROUPS) do stock[P .. g.id .. "-raw"] = STOCK end
		for _, g in ipairs(MORE) do stock[P .. g.id .. "-raw"] = STOCK end
		local members = { ctrl, H.me_drive(s, fails, what, BX + 8.5, BY - 0.5, stock, "16k") }
		for i = 1, 2 * #GROUPS + 8 do members[#members + 1] = place("me-256k-crafting-storage", 6.5 + 2 * i, 4.5) end
		local groups = {}
		local function row(name, x, y, n, defs)
			local list = {}
			for i = 1, math.ceil(n / 2) do
				list[#list + 1] = place(MACHINE, x + i + 0.5, y - 0.5)
				if #list < n then list[#list + 1] = place(MACHINE, x + i + 0.5, y + 1.5) end
				local prov = place("me-pattern-provider", x + i + 0.5, y + 0.5)
				if prov then H.give_patterns(prov, defs, fails) end
				members[#members + 1] = prov
			end
			for _, m in ipairs(list) do if m then m.set_recipe(P .. name) end end
			return list
		end
		for _, g in ipairs(GROUPS) do
			local def = { kind = "crafting", recipe = P .. g.id }
			if g.processing then
				def = { kind = "processing", inputs = { { key = P .. g.id .. "-raw", amount = 1 } }, outputs = { { key = P .. g.id, amount = 1 } } }
			end
			groups[g.id] = row(g.id, g.x, g.y, g.n or MACHINES, g.id == "lack" and { def, { kind = "crafting", recipe = P .. "late" } } or { def })
		end
		for _, g in ipairs(MORE) do groups[g.id] = row(g.id, g.x, g.y, g.n, { { kind = "crafting", recipe = P .. g.id } }) end
		groups.mid = row("mid", 21, 27, 1, { { kind = "crafting", recipe = P .. "mid" } })
		H.me_connect(fails, what, members)
		storage.sharejobs935_scene = { ctrl = ctrl, groups = groups }
		return fails
	end

	--- every tick: the clock, every machine that works is pushed on
	function T.on_tick()
		local st, sc = storage.sharejobs935, storage.sharejobs935_scene
		if MEASURE or not ((st or storage.sharejobs959) and not (st and st.done) and sc) then return end
		for i = 1, #GROUPS + #MORE + 1 do
			local g = GROUPS[i] or MORE[i - #GROUPS] or { id = "mid", craft = 200 }
			local third = g.jobs and (storage.sharejobs959[g.id] or {})[3]
			local step = 1 / (third and third.leases == 0 and SLOW or g.craft or FAST)
			for _, m in ipairs(sc.groups[g.id]) do
				local p = m.valid and m.crafting_progress or 0
				if p > 0 then m.crafting_progress = math.min(0.99999, p + step) end
			end
		end
	end

	--- issue #959, every 10 ticks from MORE_T0 to MORE_END: per job how often it got a machine (`gets`) and its longest time without one
	local function more(tick, sc)
		local st = storage.sharejobs959
		if not st then
			st = { problems = {} }
			storage.sharejobs959 = st
			remote.call(AC, "test_turn_ticks", MORE_TURN)
		end
		if st.over then return end
		local function expect(ok, msg) if not ok then st.problems[#st.problems + 1] = msg end end
		for n, g in ipairs(MORE) do
			local list = st[g.id] or {}
			st[g.id] = list
			local ready = tick < MORE_END
			for _, r in ipairs(list) do ready = ready and r.leases > 0 end
			if ready and #list < #g.jobs then
				local owner = g.jobs[#list + 1] == "auto" and 99959000 + 10 * n + #list or nil
				local id, why = remote.call(AC, "start", sc.ctrl, P .. g.id, 200, owner)
				expect(id ~= nil, g.id .. ": job " .. #list + 1 .. " did not start: " .. tostring(why))
				list[#list + 1] = { id = id, at = tick, gets = 0, longest = 0, leases = 0, claims = 0 }
			end
			for _, r in ipairs(list) do
				local j = r.id and remote.call(AC, "job", r.id) or {}
				if r.leases == 0 and (j.leases or 0) > 0 then r.gets = r.gets + 1 end
				r.leases, r.claims, r.hungry = j.leases or 0, j.claims or 0, j.hungry
				if r.leases > 0 then r.had = tick end
				r.longest = math.max(r.longest, tick - (r.had or r.at))
			end
			if g.id == "drop" and #list == 2 and not list.dropped and list[2].claims > 0 and list[1].hungry then
				list.dropped = tick
				remote.call(AC, "cancel", list[2].id)
				local j = remote.call(AC, "job", list[1].id)
				expect(j.leases == 1 and not j.hungry, "drop: the first job keeps its machine and waits for none: " .. line({ leases = j.leases, hungry = j.hungry }))
			end
			if list.dropped and tick > list.dropped and (list[1].leases ~= 1 or list[1].hungry) then list.lost = list.lost or tick end
			if tick >= MORE_END then
				for _, r in ipairs(list) do if r.id then pcall(remote.call, AC, "cancel", r.id) end end
			end
		end
		if tick >= MORE_END then
			st.over = true
			remote.call(AC, "test_turn_ticks", TURN)           -- (before the second job of `turn` can ask for the machine)
		end
	end

	--- every 10 ticks
	function T.tick()
		local tick = game.tick
		if not MEASURE and tick >= MORE_T0 and storage.sharejobs935_scene then more(tick, storage.sharejobs935_scene) end
		local st = storage.sharejobs935
		if tick < T0 or (st and st.done) then return end
		local sc = storage.sharejobs935_scene
		if not st then
			st = { problems = {}, jobs = {} }
			storage.sharejobs935 = st
		end
		local problems = st.problems
		local function expect(ok, msg) if not ok then problems[#problems + 1] = msg end end
		if not (sc and sc.ctrl and sc.ctrl.valid) then
			expect(false, "the scene is missing")
			st.done = true
			return me_report("SHAREJOBS", "jobs share the machines of a network (issue #935)", problems)
		end
		local function count(key) return remote.call(NET, "count", sc.ctrl, key) end
		local function start(g, which)
			local item = P .. (g.id == "lack" and which == 2 and "late" or g.id)
			local owner = 99935000 + #st.jobs + 1
			if g.player == which then owner = nil end
			local id, why = remote.call(AC, "start", sc.ctrl, item, which == 1 and g.first or g.second or SECOND, owner)
			expect(id ~= nil, g.id .. ": job " .. which .. " did not start: " .. tostring(why))
			st.jobs[#st.jobs + 1] = { id = id }
			return { id = id, at = tick, item = item }
		end
		st.groups = st.groups or {}
		local open = 0
		for _, g in ipairs(GROUPS) do
			local r = st.groups[g.id]
			if not r then
				r = { first = start(g, 1) }
				st.groups[g.id] = r
			elseif r and not r.second and tick >= r.first.at + LATE then
				r.second = start(g, 2)
			end
			if r and r.second and r.first.id and r.second.id then
				local a, b = remote.call(AC, "job", r.first.id) or {}, remote.call(AC, "job", r.second.id) or {}
				r.first.leases, r.second.leases = a.leases or 0, b.leases or 0
				if not r.second.lease and r.second.leases > 0 then
					if g.id ~= "lack" then r.second.lease = tick - r.second.at end
				end
				for _, x in ipairs({ { r.first, a }, { r.second, b } }) do
					if x[2].status == "done" and not x[1].took then x[1].took = tick - x[1].at end
				end
				if not r.second.took then r.most = math.max(r.most or 0, r.second.leases) end
				if g.id == "lack" and tick > r.second.at + 60 then
					--- (its own first lease is the one that makes the intermediate product)
					local late = b.steps and b.steps[#b.steps] or {}
					if count(P .. "mid") + (b.pool and b.pool[P .. "mid"] or 0) == 0 and (late.issued or 0) == 0 then
						r.waited = true
						if (b.claims or 0) > 0 or r.first.leases ~= MACHINES then r.early = r.early or line({ claims = b.claims, first = r.first.leases }) end
					else
						r.made = r.made or tick
						if (late.issued or 0) > 0 and not r.second.lease then r.second.lease = tick - r.made end
					end
				end
				if r.swap and r.first.leases > 0 then r.back = r.back or tick - r.second.at end
				if g.id == "turn" and r.second.lease and not r.swap then
					r.swap = line({ first = a.status, wait = a.wait, leases = a.leases, second = b.status })
					expect(a.status == "running" and r.first.leases == 0, "turn: when the second job has the machine the first one waits: " .. r.swap)
				end
			end
			if not (r and r.second and r.second.took and (r.first.took or not g.ends)) then open = open + 1 end
		end
		if tick < T0 + WAIT and open > 0 then return end
		--- the time is over: what is left is cancelled, and once more later counted
		if not st.cancelled then
			st.cancelled = tick
			for _, j in ipairs(st.jobs) do if j.id then pcall(remote.call, AC, "cancel", j.id) end end
			return
		end
		if tick < st.cancelled + 2 * FAST + 60 then return end
		st.done = true
		remote.call(AC, "test_turn_ticks")
		local notes = {}
		for _, g in ipairs(GROUPS) do
			local r = st.groups[g.id]
			local a, b = r.first, r.second or {}
			notes[#notes + 1] = g.id .. " " .. tostring(a.took) .. "/" .. tostring(b.lease) .. "/" .. tostring(b.took)
			if g.id == "turn" then
				expect(b.lease and b.lease >= TURN - LATE and b.lease <= TURN + HANDOVER, "turn: the second job got the machine after " .. tostring(b.lease) .. " ticks")
				expect(r.back and r.back >= b.lease + TURN and r.back <= b.lease + TURN + HANDOVER + 60, "turn: the first job got the machine back after " .. tostring(r.back) .. " ticks")
			else
				expect(b.lease and b.lease <= HANDOVER, g.id .. ": the second job got its first machine after " .. tostring(b.lease) .. " ticks")
			end
			if g.table then
				expect(b.took and b.took <= HANDOVER + 5 * FAST, g.id .. ": the second job of " .. SECOND .. " crafts took " .. tostring(b.took) .. " ticks")
				if g.ends then
					local best = math.ceil((g.first + SECOND) / MACHINES) * FAST
					expect(a.took and a.took <= best + 90, g.id .. ": the first job took " .. tostring(a.took) .. " ticks, both jobs' crafts are " .. best)
				end
			elseif g.id == "player" then
				expect(r.most == MACHINES - 1, "player: the player's job had at most " .. tostring(r.most) .. " machines, " .. MACHINES - 1 .. " expected")
			elseif g.id == "auto" then
				expect(r.most == 1, "auto: the automation job had " .. tostring(r.most) .. " machines of a player's job, 1 expected")
			elseif g.id == "lack" then
				expect(r.waited and not r.early, "lack: a machine was asked for before the ingredient was there: " .. tostring(r.early))
			end
			local left = 0
			for _, m in ipairs(sc.groups[g.id]) do
				left = left + m.get_item_count(P .. g.id .. "-raw") + m.get_item_count(P .. g.id) + (m.crafting_progress > 0 and 1 or 0)
			end
			local sum = count(P .. g.id .. "-raw") + count(P .. g.id) + left
			expect(sum == STOCK, g.id .. ": " .. sum .. " ingredients and products, " .. STOCK .. " expected")
		end
		for _, msg in ipairs(MEASURE and {} or storage.sharejobs959.problems) do problems[#problems + 1] = msg end
		for _, g in ipairs(MEASURE and {} or MORE) do
			local list, gets, left, all = storage.sharejobs959[g.id], {}, 0, 0
			expect(#list == #g.jobs, g.id .. ": only " .. #list .. " of " .. #g.jobs .. " jobs started")
			for i, r in ipairs(list) do
				gets[i] = r.gets .. " (" .. r.longest .. ")"
				if g.id ~= "drop" then
					all = all + r.gets
					expect(r.gets > 0, g.id .. ": job " .. i .. " got no machine")
					expect(r.longest <= MORE_TURN + HANDOVER, g.id .. ": job " .. i .. " had no machine for " .. r.longest .. " ticks")
				end
			end
			if g.id == "mixed" then
				expect(all > #g.jobs, "mixed: no job that gave its machine away got one again")
			elseif g.id == "drop" then
				expect(list.dropped, "drop: the machine was never promised to the second job")
				expect(not list.lost, "drop: the first job had no machine or counted as waiting at tick " .. tostring(list.lost))
			end
			for _, m in ipairs(sc.groups[g.id]) do
				left = left + m.get_item_count(P .. g.id .. "-raw") + m.get_item_count(P .. g.id) + (m.crafting_progress > 0 and 1 or 0)
			end
			local sum = count(P .. g.id .. "-raw") + count(P .. g.id) + left
			expect(sum == STOCK, g.id .. ": " .. sum .. " ingredients and products, " .. STOCK .. " expected")
			notes[#notes + 1] = g.id .. " machines (longest wait) " .. table.concat(gets, "/")
		end
		for _, list in pairs(sc.groups) do
			for _, m in pairs(list) do if m.valid then m.destroy{ raise_destroy = true } end end
		end
		me_report("SHAREJOBS", "jobs share the machines of a network (issue #935)", problems,
			"ticks of the first job / until the second one's first machine / of the second one: " .. table.concat(notes, ", "))
	end

	function T.running(check) check(storage.sharejobs935 and storage.sharejobs935.done, "jobs share the machines of a network") end

	return T
end
