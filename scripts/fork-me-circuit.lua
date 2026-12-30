--------------------------------------------------------------------------------
--- FORK AE2: LEVEL MAINTAINER AND CIRCUIT INTERFACE (issue #38; runtime, see
--- prototypes/autocrafting.lua)
---   * ME Level Maintainer: keeps N of one item or fluid in its ME network. When the network holds
---     less, it starts a crafting job for the difference (scripts/fork-me-autocraft.lua), provided a
---     pattern exists and a powered CPU has a free job slot. It starts no second job while a job of
---     that network crafts the same resource (its own or anyone's). The lamp's circuit condition
---     (kept on the lamp entity, copied and blueprinted by the game) switches it off; "amount from the circuit"
---     takes the target amount from the signal of the resource on its wires. Resource, amount and the
---     circuit option are set in its ME window (scripts/fork-me-windows.lua), which also edits the condition.
---   * ME Circuit Interface: a constant combinator. The runtime writes its first section: every item
---     (with its quality) and fluid of its ME network, or only the filtered resources. Other sections
---     are removed, so the output always equals the network contents. Issue #159: a signal has no temperature, so a
---     fluid's signal is the sum of its temperatures (with filters: of those the filters take; a fluid filter without
---     a temperature takes every one). A level maintainer's fluid is one temperature (its key, "fluid/<name>" for the
---     default one): it counts and crafts that key.
---     Issue #809: its second mode "missing" writes what the network's failed crafting starts lack instead (the notes of
---     issue #532, autocraft.waiting_needs: level maintainer rows and Crafting Cards; never a player's request): one signal
---     per item (with its quality) or fluid, the value the need now (what they lacked plus what the network had then,
---     less what it has now). The filters apply in both modes. A record without `mode` writes the contents.
---   * Settings of both are copied by settings paste and cloning and kept in blueprints (entity tags
---     "fork_me_maintainer" and "fork_me_circuit").
--- Work (issue #5, a tick hook of fork-me-autocraft.lua, scripts/fork-me-schedule.lua): every maintainer and circuit
--- interface is due at a tick (queues s.mq and s.cq); per tick at most the settings "level maintainer checks" and
--- "circuit interface updates per second" of them, and at most STARTS_PER_TICK job starts (a start plans and rescans the
--- providers of its plan; a maintainer whose start failed waits RETRY_TICKS). A stocked maintainer sleeps until its
--- key is taken from the network (N.wait_for) or MAINTAINER_IDLE ticks passed (circuit targets and conditions have
--- no event); its job's end wakes it. A circuit interface is updated every CIRCUIT_INTERVAL ticks and writes only
--- when the network's contents changed; the sorted signals of a network are made once per CIRCUIT_INTERVAL and
--- shared by its interfaces (net.sigs; issue #721: kept and counted again only for the keys that moved). Issue #420 (lever 7): a list equal to the last one keeps its version (nothing is
--- written); a list that differs from the last one only in a few amounts (DIFF_MAX) names those slots (net.sigs.diff), and
--- an interface that wrote the last list writes only them; a filtered interface writes nothing while its signals are the ones
--- it wrote (rec.vsig). Issue #809: an interface in the mode "missing" takes the network's list of what crafting lacks instead
--- (net.msigs, made at most once per CIRCUIT_INTERVAL and only while such an interface is visited; counted again only when
--- the notes or the network's contents changed), through the same queue, budget and write rules.
--- State: storage.fork_ae2.maintainers, mlist, mq, circuits, clist, cq (created lazily, so older saves need
--- nothing). GUI state lives in the GUI elements (tags).
--------------------------------------------------------------------------------

local autocraft = require("scripts.fork-me-autocraft")
local fluids = require("scripts.fork-me-fluids")
local N = require("scripts.fork-me-network")
local Sched = require("scripts.fork-me-schedule")

local M = {}

local MAINTAINER, CIRCUIT = "me-level-maintainer", "me-circuit-interface"
local STARTS_PER_TICK = 1
local RETRY_TICKS = 300
local MAINTAINER_IDLE = 300          -- a stocked maintainer is checked at least this often (5 s)
local MAINTAINER_BUSY = 60           -- ... one whose job runs, or that waits for a CPU or another job
local CIRCUIT_INTERVAL = 60
local MAX_SIGNALS = 1000            -- per circuit interface: the largest amounts, written by type and name
local MAX_FILTERS = 20
local MAX_ROWS = 5                  -- issue #351: a maintainer's rows (GTNH's level maintainer: 5 slots)
local MAX_CIRCUIT_ROWS = 20         -- issue #351: the signals "craft what the circuit asks" takes, the largest first
local SIGNAL_MAX = 2147483647       -- signals are 32 bit
--- issue #420: at most this many changed slots are written one by one (else the whole section). A `set_slot` costs about
--- 0.16 us per signal of the section (10 us in one of 50, 70 us in one of 425), the whole section about 0.6 to 1.2 us per
--- signal: one by one is cheaper up to about 4 slots, whatever the section's size.
local DIFF_MAX = 3
--- issue #420 (tests): unit -> what its last write wrote ("section", a number of slots, "none"); never read by the mod, not state
M.writes = {}
local MAINT_TAG, CIRCUIT_TAG = "fork_me_maintainer", "fork_me_circuit"
local WIRES = { defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green }

local is_fluid, fluid_name = autocraft.is_fluid, autocraft.fluid_name

--------------------------------------------------------------------------------
--- state and helpers
--------------------------------------------------------------------------------

local function state()
	local s = autocraft.state()
	if not s.maintainers then
		s.maintainers = {}   -- unit_number -> { entity, key, amount, circuit, job, status, stock, target, missing, retry, rows, crows }
		s.mlist = {}
		s.mcursor = 1
	end
	if not s.circuits then
		s.circuits = {}      -- unit_number -> { entity, filters = { key, ... }, signals, mode = "missing" or nil (issue #809) }
		s.clist = {}
		s.ccursor = 1
	end
	--- the queues (issue #5); a save from before gets them with every block due within a second; a maintainer
	--- queue of 0.3.0 gets its probe list and counts (issue #38)
	if not s.mq then
		s.mq = Sched.new("maint")
		for i, unit in ipairs(s.mlist) do
			local rec = s.maintainers[unit]
			if rec then
				rec.due, rec.inq, rec.sq = nil, nil, nil
				Sched.at(s.mq, rec, unit, game.tick + 1 + (i - 1) % 60)
			end
		end
	elseif not s.mq.sl then
		local recs = {}
		for _, unit in ipairs(s.mlist) do
			local rec = s.maintainers[unit]
			if rec then recs[#recs + 1] = rec end
		end
		Sched.upgrade(s.mq, recs, "maint")
	end
	if not s.cq then
		s.cq = Sched.new("circuit")
		for i, unit in ipairs(s.clist) do
			local rec = s.circuits[unit]
			if rec then Sched.at(s.cq, rec, unit, game.tick + 1 + (i - 1) % 60) end
		end
	end
	return s
end

--- a maintainer checks before everything else (its key was taken from the network, its job ended, its settings
--- changed)
local function wake_maintainer(unit)
	local s = storage.fork_ae2
	local rec = s and s.maintainers and s.maintainers[unit]
	if rec and s.mq then Sched.wake(s.mq, rec, unit) end
end
N.wakers.maint = wake_maintainer

--- the working ME network of an entity (scripts/fork-me-network.lua)
local function network_of(entity)
	return N.active_of(entity)
end

local function remove_value(list, value)
	for i = #list, 1, -1 do
		if list[i] == value then table.remove(list, i) end
	end
end

--- a resource key (item name or a fluid key) that still has a prototype, else nil. Issue #159: a fluid is a filter
--- key ("fluid/<name>": every temperature, "fluid/<name>@<degrees>": one); `exact` (a maintainer's target): the
--- storage key of one temperature (no temperature: the default one)
local function valid_key(key, exact)
	if type(key) ~= "string" then return nil end
	if is_fluid(key) then
		local k = N.clean_fluid_filter(key)
		if k and exact then k = N.fluid_storage_key(k) end
		return k
	end
	--- issue #352: an item in any quality the game has ("name@quality"); a replaced item: its replacement (issue #3; issue #503:
	--- also an item another mod removed with a replacement, ME_NETWORK.replace_item)
	local name, q = N.parse_key(key)
	if key:find("#", 1, true) or not prototypes.quality[q] then return nil end
	local new = N.alias(name)
	if new and prototypes.item[new] then return N.key_of(new, q) end
	if not prototypes.item[name] then return nil end
	return N.key_of(name, q)
end

--- SignalID of a key, and the key of a SignalID (items and fluids only)
local function signal_of(key)
	if is_fluid(key) then return { type = "fluid", name = fluid_name(key) } end
	local name, q = N.parse_key(key)
	return { type = "item", name = name, quality = q }                -- (issue #352: the signal of its quality)
end

local function key_of_signal(sig)
	if type(sig) ~= "table" or not sig.name then return nil end
	if sig.type == "fluid" then return valid_key("fluid/" .. sig.name) end
	if sig.type == nil or sig.type == "item" then return valid_key(N.key_of(sig.name, sig.quality or "normal")) end
	return nil
end

--- what the network holds of a key (issue #352: an item in its quality)
local function stock_of(net, key)
	if is_fluid(key) then return N.count_key(net, key) end      -- (one temperature: issue #159)
	local name, q = N.parse_key(key)
	return N.count(net, name, q)
end

--- the sum of the key's signal on the red and green wire
local function circuit_amount(entity, key)
	if not (is_fluid(key) or N.key_item_exists(key)) then return 0 end   -- (issue #503: the engine refuses an unknown name)
	local sig, n = signal_of(key), 0
	for _, w in pairs(WIRES) do
		local cn = entity.get_circuit_network(w)
		if cn then n = n + cn.get_signal(sig) end
	end
	return math.max(0, n)
end

local function clamp_amount(key, n)
	n = math.floor(tonumber(n) or 0)
	return math.max(0, math.min(n, is_fluid(key or "") and autocraft.MAX_FLUID_AMOUNT or autocraft.MAX_AMOUNT))
end

--------------------------------------------------------------------------------
--- level maintainer
--------------------------------------------------------------------------------

local function maintainer_record(s, entity)
	local unit = entity.unit_number
	local rec = s.maintainers[unit]
	if not rec then
		rec = { entity = entity, amount = 0, circuit = false, status = "no-target" }
		s.maintainers[unit] = rec
		s.mlist[#s.mlist + 1] = unit
		Sched.at(s.mq, rec, unit, game.tick + 1)
	end
	return rec
end

local function drop_maintainer(s, unit)
	local rec = s.maintainers[unit]
	if rec and s.mq then Sched.forget(s.mq, rec) end
	s.maintainers[unit] = nil
	remove_value(s.mlist, unit)
end

--- Issue #351: a maintainer keeps up to MAX_ROWS resources (GTNH's level maintainer, AE2FC's 5 slots), each a row
--- { key, amount, circuit, batch } with its own job and status; row 1 is also kept in the record's own fields key, amount,
--- circuit and job (the fields of saves from before, of the blueprint tags and of the remote get_maintainer). With
--- `circuit_all` ("craft what the circuit asks") the rows come from the signals on its wires instead: every item and
--- fluid signal is an amount to keep (the MAX_CIRCUIT_ROWS largest), their state in rec.crows by key.
local function rows_of(rec)
	local rows = rec.rows
	if not rows then
		rows = { { key = rec.key, amount = rec.amount or 0, circuit = rec.circuit or false, job = rec.job,
			missing = rec.missing, retry = rec.retry } }
		rec.rows = rows
	end
	return rows
end

--- the amounts the signals on a maintainer's wires ask for: the keys (the MAX_CIRCUIT_ROWS largest, the largest first) and
--- { key -> amount }
local function signal_amounts(rec)
	local amounts = {}
	for _, w in pairs(WIRES) do
		local cn = rec.entity.get_circuit_network(w)
		for _, sg in pairs(cn and cn.signals or {}) do
			local key = sg.count > 0 and key_of_signal(sg.signal)      -- (issue #352: every quality)
			if key and is_fluid(key) then key = N.fluid_storage_key(key) end
			if key then amounts[key] = (amounts[key] or 0) + sg.count end
		end
	end
	local keys = {}
	for k in pairs(amounts) do keys[#keys + 1] = k end
	table.sort(keys, function(a, b) if amounts[a] ~= amounts[b] then return amounts[a] > amounts[b] end return a < b end)
	for i = #keys, MAX_CIRCUIT_ROWS + 1, -1 do keys[i] = nil end
	return keys, amounts
end

--- the rows a check looks at: those with a resource, or those of the signals on the wires
local function active_rows(rec)
	local out = {}
	if rec.circuit_all then
		local keys, amounts = signal_amounts(rec)
		local crows = rec.crows or {}
		rec.crows = crows
		local seen = {}
		for _, k in ipairs(keys) do
			local row = crows[k] or { key = k }
			crows[k] = row
			row.fixed = clamp_amount(k, amounts[k])
			seen[k] = true
			out[#out + 1] = row
		end
		for k, row in pairs(crows) do
			if not seen[k] and not row.job then crows[k] = nil end      -- (a row whose job runs stays until it ends)
		end
		return out
	end
	for _, row in ipairs(rows_of(rec)) do
		if row.key then out[#out + 1] = row end
	end
	return out
end

--- the target a row keeps right now (the circuit signal if it takes the amount from there)
local function row_target(e, row)
	if row.fixed then return row.fixed end
	if row.circuit then return clamp_amount(row.key, circuit_amount(e, row.key)) end
	return row.amount or 0
end

--- Issue #902: a job of the row that failed leaves its reason in the row: row.fail = { job, why = LocalisedString or nil, tick }.
--- The job itself is let go at the next check and started anew, and its record is dropped some minutes later, so without this
--- nothing says why the target is not reached. It goes when the target is reached or the row gets another resource. Nothing but
--- the ME Terminal's Level Maintainers tab reads it.
local function note_failure(row)
	if not row.job or (row.fail and row.fail.job == row.job) then return end
	local status, why, tick = autocraft.job_end(row.job)
	if status == "failed" then row.fail = { job = row.job, why = why, tick = tick or game.tick } end
end

--- does the lamp's circuit or logistic condition switch the maintainer off? Only while a condition is switched on: a freshly
--- wired lamp reads disabled until its next circuit update
local function switched_off(e)
	local cb = e.get_control_behavior()
	return cb ~= nil and (cb.circuit_enable_disable or cb.connect_to_logistic_network) and cb.disabled or false
end

--- One row's check. `budget.starts`: job starts left in this tick. Sets row.status (a locale key suffix).
local function row_step(e, net, row, budget)
	local target = row_target(e, row)
	local stock = stock_of(net, row.key)
	row.stock, row.target = stock, target
	if stock >= target then row.fail = nil end                    -- (issue #902: also while a job still runs)
	if row.job then
		local j = autocraft.job(row.job)
		if j and (j.status == "queued" or j.status == "running") then row.status = "running" return end
		row.job = nil
	end
	if stock >= target then
		row.status, row.missing, row.retry = "stocked", nil, nil
		if row.noted then                                         -- (issue #532: its note of what a start lacked goes)
			autocraft.note_missing("m" .. e.unit_number .. ":" .. row.key, e.unit_number, net, nil)
			row.noted = nil
		end
		return
	end
	if autocraft.active_job_for(net, row.key) then row.status = "other-job" return end
	if row.retry and game.tick < row.retry then return end            -- keeps the status of the failed start
	if budget.starts <= 0 then row.status = "waiting" return end
	if not autocraft.free_slot(net) then row.status = "no-cpu" return end
	budget.starts = budget.starts - 1
	local want = clamp_amount(row.key, math.ceil(target - stock - 1e-9))
	if row.batch and row.batch > 0 and want > row.batch then want = row.batch end   -- (issue #351: at most a batch per job)
	local id, why, plan = autocraft.start(e, row.key, want, e.unit_number)
	if id then
		row.job, row.status, row.missing, row.retry = id, "running", nil, nil
	else
		row.status = why or "failed"
		row.missing = autocraft.lacks(why, plan)
		row.retry = game.tick + RETRY_TICKS
	end
	--- issue #532: what the start lacked, for the ME Logistic Interface (until the try after the next one; `row.noted`: a note
	--- stands)
	if row.missing or row.noted then
		autocraft.note_missing("m" .. e.unit_number .. ":" .. row.key, e.unit_number, net, row.missing, game.tick + 2 * RETRY_TICKS + 60)
		row.noted = row.missing and true or nil
	end
end

--- the order in which a row's status becomes the maintainer's: a start left over first, then a job under way, then a failed
--- start, then stocked
local STATUS_RANK = { waiting = 1, running = 2, ["other-job"] = 3, ["no-cpu"] = 4, stocked = 9 }

--- One check of every row. Sets rec.status (the maintainer's), rec.retry (the earliest of its rows) and rec.waits (the
--- keys and targets to wake it when every row is stocked).
local function maintainer_step(rec, budget)
	local e = rec.entity
	rec.stock, rec.target, rec.waits = nil, nil, nil
	--- (issue #902: before anything ends the check, so a job that failed while the maintainer is off or without power counts)
	for _, row in ipairs(rows_of(rec)) do note_failure(row) end
	for _, row in pairs(rec.crows or {}) do note_failure(row) end
	local rows = active_rows(rec)
	if #rows == 0 then rec.status = (rec.circuit_all and "circuit-none" or "no-target") return end
	if switched_off(e) then
		rec.status = "disabled"
		return
	end
	--- issue #128: the maintainer has no power of its own; it works when its network does (the ME Controller draws its power)
	local net = N.network_of(e)
	if not net then rec.status = "no-network" return end
	local ok, why = N.usable(net)
	if not ok then
		rec.status = why == "no-power" and "no-power" or "no-network"
		return
	end
	local best, retry, waits = nil, nil, {}
	for _, row in ipairs(rows) do
		row_step(e, net, row, budget)
		local rank = STATUS_RANK[row.status] or 5
		if not best or rank < (STATUS_RANK[best] or 5) then best = row.status end
		if row.retry and (not retry or row.retry < retry) then retry = row.retry end
		waits[#waits + 1] = { row.key, row.target }
	end
	rec.status, rec.retry = best, retry
	if best == "stocked" then rec.waits = waits end
	--- row 1 in the record's own fields (saves, blueprints, the remote get_maintainer)
	local first = rows[1]
	rec.job, rec.stock, rec.target, rec.missing = first.job, first.stock, first.target, nil
	for _, row in ipairs(rows) do
		if row.missing then rec.missing = row.missing break end
	end
end

--- Set a maintainer's resource (key or nil), amount and circuit option of row `row` (1 to MAX_ROWS, default 1) and its
--- batch (issue #351: at most this much per job, 0 the whole difference); nil arguments stay as they are (`key = false`
--- clears the resource). Returns true when the entity is a maintainer.
function M.set_maintainer(entity, key, amount, circuit, row, batch)
	if not (entity and entity.valid and entity.name == MAINTAINER) then return false end
	local rec = maintainer_record(state(), entity)
	local rows = rows_of(rec)
	row = math.floor(tonumber(row) or 1)
	if row < 1 or row > MAX_ROWS then return false end
	for i = #rows + 1, row do rows[i] = { amount = 0, circuit = false } end
	local r = rows[row]
	if key ~= nil then
		local new = key and valid_key(key, true) or nil
		if new ~= r.key then r.job, r.missing, r.fail, r.status = nil, nil, nil, nil end
		r.key = new
	end
	if amount ~= nil then r.amount = clamp_amount(r.key, amount) end
	if circuit ~= nil then r.circuit = circuit and true or false end
	if batch ~= nil then r.batch = math.max(0, math.floor(tonumber(batch) or 0)) end
	r.retry = nil
	if row == 1 then rec.key, rec.amount, rec.circuit, rec.job = r.key, r.amount, r.circuit, r.job end
	rec.retry = nil
	wake_maintainer(entity.unit_number)
	return true
end

--- Issue #351: "craft what the circuit asks": every item and fluid signal on the maintainer's wires is an amount to keep
function M.set_circuit_all(entity, on)
	if not (entity and entity.valid and entity.name == MAINTAINER) then return false end
	local rec = maintainer_record(state(), entity)
	rec.circuit_all = on and true or nil
	rec.retry = nil
	wake_maintainer(entity.unit_number)
	return true
end

--- the settings of a maintainer: { key, amount, circuit, rows = { { key, amount, circuit, batch } }, circuit_all }
local function settings_of(rec)
	local rows = {}
	for i, r in ipairs(rows_of(rec)) do rows[i] = { key = r.key, amount = r.amount, circuit = r.circuit, batch = r.batch } end
	return { key = rec.key, amount = rec.amount, circuit = rec.circuit, rows = rows, circuit_all = rec.circuit_all }
end

--- apply settings (blueprint tags, a paste, a clone, a mod update); tags of saves from before have no rows
local function apply_settings(entity, t)
	if type(t) ~= "table" then return end
	local rows = type(t.rows) == "table" and t.rows or { { key = t.key, amount = t.amount, circuit = t.circuit } }
	for i = 1, MAX_ROWS do
		local r = rows[i] or {}
		M.set_maintainer(entity, r.key or false, r.amount or 0, r.circuit or false, i, r.batch or 0)
	end
	M.set_circuit_all(entity, t.circuit_all)
end

function M.get_maintainer(entity)
	local s = storage.fork_ae2
	local rec = entity and entity.valid and s and s.maintainers and s.maintainers[entity.unit_number]
	if not rec then return nil end
	--- issue #128: a parked maintainer is not visited when its network loses its power, so the status says it from the network
	local status = rec.status
	local net = N.network_of(entity)
	if not net then
		status = "no-network"
	else
		local ok, why = N.usable(net)
		if not ok then status = why == "no-power" and "no-power" or "no-network" end
	end
	--- issue #351: the rows (settings and their last check) and the rows of the signals
	local rows, crows = {}, {}
	for i, r in ipairs(rows_of(rec)) do
		rows[i] = { key = r.key, amount = r.amount, circuit = r.circuit, batch = r.batch, status = r.status, job = r.job,
			stock = r.stock, target = r.target, missing = r.missing, fail = r.fail }
	end
	for k, r in pairs(rec.crows or {}) do
		crows[#crows + 1] = { key = k, target = r.fixed, stock = r.stock, status = r.status, job = r.job,
			missing = r.missing, fail = r.fail }                            -- (issue #902: the reasons too)
	end
	table.sort(crows, function(a, b) return a.key < b.key end)
	return { key = rec.key, amount = rec.amount, circuit = rec.circuit, status = status, job = rec.job,
		stock = rec.stock, target = rec.target, missing = rec.missing, rows = rows, circuit_all = rec.circuit_all, crows = crows }
end

--------------------------------------------------------------------------------
--- Issue #902: the maintainers of a network as the ME Terminal's Level Maintainers tab shows them
--- (scripts/fork-me-mainttab.lua). Read only, and from the network as it is now: row.stock, row.target and row.status are
--- those of the last check, and a parked maintainer is checked when its resource falls below the target only.
--------------------------------------------------------------------------------

--- Calls fn(unit, rec, id, row, stock, target) for every row with a resource of every maintainer of `net`, in a fixed order
--- (the maintainers as they were built, their rows by number, the rows of signals by key), and fn(unit, rec) once for a
--- maintainer without any. `id`: the row's number, or "c/<key>" for a signal's. `only` (unit -> true): those maintainers.
--- The stock is what the cells hold, also while the network does not work.
function M.scan(net, fn, only)
	local s = storage.fork_ae2
	local items = net.items
	for _, unit in ipairs(s and s.mlist or {}) do
		local rec = net.nodes[unit] and (not only or only[unit]) and s.maintainers[unit]
		if rec and rec.entity.valid then
			local any = false
			if rec.circuit_all then
				local keys, amounts = signal_amounts(rec)
				table.sort(keys)
				for _, key in ipairs(keys) do
					any = true
					fn(unit, rec, "c/" .. key, rec.crows and rec.crows[key] or { key = key }, items[key] or 0, clamp_amount(key, amounts[key]))
				end
			else
				for i, row in ipairs(rows_of(rec)) do
					if row.key then
						any = true
						fn(unit, rec, i, row, items[row.key] or 0, row_target(rec.entity, row))
					end
				end
			end
			if not any then fn(unit, rec) end
		end
	end
end

--- the statuses of a row that a check leaves and that say why nothing was started; the others are worked out anew
local PASSING = { stocked = true, running = true, ["other-job"] = true, disabled = true, waiting = true, ["no-target"] = true,
	["no-power"] = true, ["no-network"] = true, ["circuit-none"] = true }

--- What a row does now: a status and the id of the job it waits for (its own: "running", another one: "other-job"). `why`:
--- the reason the network does not work (nil: it works), `off`: the maintainer is switched off. "pending": below its target,
--- the next check starts something or says why not.
function M.row_state(net, row, stock, target, why, off)
	if why then return why end
	if off then return "disabled" end
	if row.job and autocraft.job_running(row.job) then return "running", row.job end
	if stock >= target then return "stocked" end
	local other = autocraft.active_job_for(net, row.key)
	if other then return "other-job", other end
	local st = row.status
	if not st or PASSING[st] or (st == "missing" and not row.missing) then return "pending" end
	--- (a check looks for a free CPU first: a busy one must not hide that nothing can craft the resource)
	if st == "no-cpu" and not autocraft.has_pattern(net, row.key) then return "no-pattern" end
	return st
end
M.switched_off = switched_off
M.MAX_ROWS = MAX_ROWS

--------------------------------------------------------------------------------
--- circuit interface
--------------------------------------------------------------------------------

local function circuit_record(s, entity)
	local unit = entity.unit_number
	local rec = s.circuits[unit]
	if not rec then
		rec = { entity = entity, filters = {}, signals = 0 }
		s.circuits[unit] = rec
		s.clist[#s.clist + 1] = unit
		Sched.at(s.cq, rec, unit, game.tick + 1)
	end
	return rec
end

local function drop_circuit(s, unit)
	local rec = s.circuits[unit]
	if rec and s.cq then Sched.forget(s.cq, rec) end
	s.circuits[unit] = nil
	remove_value(s.clist, unit)
end

--- the parts of a key for its signal: { type, name, quality, order, gone } (`order`: type, name and quality as one string
--- for the tie-break of the sort; `gone`: issue #503, no prototype of that name or quality, so no signal); a pure memo, kept
--- per load
local parsed = {}
local function parts(key)
	local p = parsed[key]
	if p then return p end
	if is_fluid(key) then
		local name = fluid_name(key)
		p = { "fluid", name, nil, "fluid\1" .. name .. "\1", prototypes.fluid[name] == nil }
	else
		local name, q = N.parse_key(key)
		p = { "item", name, q, "item\1" .. name .. "\1" .. q, not N.item_exists(name) or prototypes.quality[q] == nil }
	end
	parsed[key] = p
	return p
end

--- the signals of a network: { { type, name, quality, count, order } } sorted by type, name and quality (`order`);
--- `filter` (key -> true) limits them to those resources. Items with tags count under their item and quality; fluids
--- from 1 unit, rounded down. Issue #5: straight from the network's totals, in a fixed order (the 1000 an interface
--- writes are chosen by amount in `view`). Issue #503: a key whose item or fluid no longer exists (on_configuration_changed
--- maps or drops such keys; one it missed) makes no signal: the engine refuses an unknown name.
local rank, ranked = {}, {}     -- order string -> its place among the order strings seen so far; those, sorted
--- issue #721: the signals `out` in the order of their order strings, each with its place (`i`). No sort per list:
--- every order string seen so far has its rank among them (`rank`, a pure memo kept per load: the ranks follow the
--- string comparison, so every list comes out as a sort of its own strings would give it), and the signals are laid out
--- by rank. Only a string seen for the first time sorts the known ones again: once per item, fluid and quality of the
--- game at most.
local function laid_out(out)
	local fresh
	for _, sig in ipairs(out) do
		if not rank[sig.order] then
			ranked[#ranked + 1] = sig.order
			rank[sig.order] = 0
			fresh = true
		end
	end
	if fresh then
		table.sort(ranked)
		for i, k in ipairs(ranked) do rank[k] = i end
	end
	local at = {}
	for _, sig in ipairs(out) do at[rank[sig.order]] = sig end
	local sorted, n = {}, 0
	for i = 1, #ranked do
		local sig = at[i]
		if sig then
			n = n + 1
			sorted[n] = sig
			sig.i = n
		end
	end
	return sorted
end

--- (`cnt`, a table: filled with the amount of every item key, for the kept list of issue #721; the second value: every
--- signal by its order string, those below one unit too)
local function network_signals(net, filter, cnt)
	local out, by_item = {}, {}
	if N.usable(net) then
		for key, count in pairs(net.items) do
			local p = parts(key)
			if p[5] then                                     -- (issue #503: no signal of a name the game does not know)
			elseif p[1] == "item" then
				if cnt then cnt[key] = count end
				if not filter or filter[p[2]] then
					local sig = by_item[p[4]]
					if sig then sig.count = sig.count + count
					else
						sig = { type = "item", name = p[2], quality = p[3], count = count, order = p[4] }
						by_item[p[4]] = sig
						out[#out + 1] = sig
					end
				end
			elseif not filter or N.listed(filter, key) then
				--- issue #159: one signal per fluid, its temperatures added up (`keys`: the amount of each, for filters)
				local sig = by_item[p[4]]
				if sig then
					sig.count = sig.count + count
					sig.keys[key] = count
				else
					sig = { type = "fluid", name = p[2], count = count, order = p[4], keys = { [key] = count } }
					by_item[p[4]] = sig
					out[#out + 1] = sig
				end
			end
		end
		local n = 0
		for _, sig in ipairs(out) do                         -- fluids from 1 unit, rounded down
			if sig.type == "fluid" then sig.count = math.floor(sig.count) end
			if sig.count >= 1 then
				n = n + 1
				out[n] = sig
			end
		end
		for i = n + 1, #out do out[i] = nil end
	end
	return laid_out(out), by_item
end

--- The sorted signals of the whole network, shared by its circuit interfaces (in storage, net.sigs, because which
--- version an interface writes decides the game state): made again when the contents changed (net.cver) and the
--- last list is CIRCUIT_INTERVAL ticks old.
local function stale(net)
	local c = net.sigs
	return not (c and (c.cver == net.cver or game.tick - c.tick < CIRCUIT_INTERVAL))
end

--- the written amount of a signal
local function amount(sig) return math.min(sig.count, SIGNAL_MAX) end

--- issue #420: are two lists the same signals with the same amounts (a fluid's amounts per temperature too)?
local function same_signals(a, b)
	if #a ~= #b then return false end
	for i = 1, #a do
		local x, y = a[i], b[i]
		if x.order ~= y.order or x.count ~= y.count then return false end
		if x.keys then
			for k, n in pairs(x.keys) do if y.keys[k] ~= n then return false end end
			for k in pairs(y.keys) do if x.keys[k] == nil then return false end end
		end
	end
	return true
end

--- issue #420: the slots of an unfiltered interface's section that differ from list `a` to list `b` when only amounts differ
--- and they are few (nil: the whole section; a list of more than MAX_SIGNALS writes its largest, which may change with them)
local function slot_diff(a, b)
	if #a ~= #b or #b > MAX_SIGNALS then return nil end
	local out, most = {}, DIFF_MAX
	for i = 1, #b do
		local x, y = a[i], b[i]
		if x.order ~= y.order then return nil end
		if amount(x) ~= amount(y) then
			if #out >= most then return nil end
			out[#out + 1] = i
		end
	end
	return out
end

--- The network's list now. `n` counts the lists that differ (the version an interface wrote); a new list equal to the last
--- one keeps it and its `n`; `diff` names the slots that changed since list `n - 1` (issue #420).
--- issue #503: a list kept in storage that names an item or fluid the game no longer knows (a save loaded without
--- on_configuration_changed, which makes the lists again) is made again: checked once per list and load
local live_lists = setmetatable({}, { __mode = "k" })
local function live_list(list)
	local v = live_lists[list]
	if v == nil then
		v = true
		for _, sig in ipairs(list) do
			if not (sig.type == "fluid" and prototypes.fluid[sig.name] or sig.type == "item" and N.item_exists(sig.name)
				and prototypes.quality[sig.quality or "normal"]) then v = false break end
		end
		live_lists[list] = v
	end
	return v
end

--- Issue #721: the kept list. The network notes every key whose amount moved (net.ckeys, scripts/fork-me-network.lua:
--- moved_key; a cell that comes or goes drops the note and the list is made anew). A due list is then the last one with
--- those keys counted again: `by` is every signal by its order string (those below one unit too), `cnt` the amount last
--- counted per item key (a fluid signal keeps its temperatures in `keys`), `i` a signal's place in the list. The signals
--- are changed in place; a new record (and with it a new version `n`) is made when an amount that is written changed,
--- and the list is laid out again only when a signal came or went. The result is the list network_signals would make.
local function kept_list(net, old, ck)
	net.ckeys = {}
	if next(ck) == nil then
		old.cver, old.tick = net.cver, game.tick
		return old
	end
	local by, cnt, items = old.by, old.cnt, net.items
	local was, touched = {}, {}                          -- signal -> its amount before; the touched signals
	local temps = false                                  -- a fluid's amount at one temperature changed (filters read them)
	for key in pairs(ck) do
		local p = parts(key)
		if not p[5] then
			local now = items[key] or 0
			local sig = by[p[4]]
			if p[1] == "item" then
				local d = now - (cnt[key] or 0)
				if d ~= 0 then
					cnt[key] = now > 0 and now or nil
					if not sig then
						sig = { type = "item", name = p[2], quality = p[3], count = 0, order = p[4] }
						by[p[4]] = sig
					end
					if was[sig] == nil then
						was[sig] = sig.count
						touched[#touched + 1] = sig
					end
					sig.count = sig.count + d
				end
			else
				if not sig then
					sig = { type = "fluid", name = p[2], count = 0, order = p[4], keys = {} }
					by[p[4]] = sig
				end
				if (sig.keys[key] or 0) ~= now then
					if was[sig] == nil then
						was[sig] = sig.count
						touched[#touched + 1] = sig
					end
					sig.keys[key] = now > 0 and now or nil
					temps = true
				end
			end
		end
	end
	local member, diff = false, {}
	for _, sig in ipairs(touched) do
		if sig.keys then                                    -- a fluid: its temperatures added up, rounded down
			local n = 0
			for _, c in pairs(sig.keys) do n = n + c end
			sig.count = math.floor(n)
		end
		local before, after = was[sig], sig.count
		if (before >= 1) ~= (after >= 1) then member = true
		elseif after >= 1 and math.min(before, SIGNAL_MAX) ~= math.min(after, SIGNAL_MAX) then diff[#diff + 1] = sig.i end
		if sig.keys then
			if next(sig.keys) == nil then by[sig.order] = nil end
		elseif after <= 0 then
			by[sig.order] = nil
		end
	end
	if not (member or temps or #diff > 0) then
		old.cver, old.tick = net.cver, game.tick
		return old
	end
	local c = { cver = net.cver, tick = game.tick, n = old.n + 1, by = by, cnt = cnt, list = old.list }
	if member then
		local out = {}
		for _, sig in pairs(by) do
			if sig.count >= 1 then out[#out + 1] = sig end
		end
		c.list = laid_out(out)
		live_lists[c.list] = true
	elseif #c.list <= MAX_SIGNALS and #diff <= DIFF_MAX then
		table.sort(diff)
		c.diff = diff
	end
	net.sigs = c
	return c
end

local function signals_of(net)
	if not stale(net) and live_list(net.sigs.list) then return net.sigs end
	local old = net.sigs
	if old and old.n and old.by and net.ckeys and N.usable(net) and live_list(old.list) then
		return kept_list(net, old, net.ckeys)
	end
	local cnt = {}
	local list, by = network_signals(net, nil, cnt)
	net.ckeys = N.usable(net) and {} or nil              -- (from here on the network notes the keys that move)
	live_lists[list] = true                              -- (network_signals makes no signal of an unknown name)
	if old and old.n and same_signals(old.list, list) then
		--- the same signals: the version stays; the record takes the new tables (one set of signals for list, by and cnt)
		old.cver, old.tick, old.list, old.by, old.cnt = net.cver, game.tick, list, by, cnt
		return old
	end
	local c = { cver = net.cver, tick = game.tick, list = list, n = (old and old.n or 0) + 1, by = by, cnt = cnt }
	if old and old.n then c.diff = slot_diff(old.list, list) end
	net.sigs = c
	return c
end

--- Issue #809: the signals of what the failed crafting starts of a network lack (autocraft.waiting_needs: { key -> { sum,
--- base } }, cached there), shared by the network's interfaces in the mode "missing": { tick, cver, n, list } in storage
--- (net.msigs: the version `n` an interface wrote decides the game state). A signal's amount is the need now (sum + base -
--- the network's count, rounded up, positive ones only); a fluid's temperatures are added up (`keys`: the need of each, for
--- the filters). Made at most once per CIRCUIT_INTERVAL; while neither the notes (the `totals` table of waiting_needs is a
--- new one whenever they change or run out; kept per load, a pure memo: a list made again is the same list) nor the network's
--- contents (net.cver) changed, the last list stands and nothing is counted.
local EMPTY = {}
local noted = setmetatable({}, { __mode = "k" })     -- net.msigs record -> the totals table its list was made from
local function missing_of(net)
	local c = net.msigs
	local now = game.tick
	if c and now - c.tick < CIRCUIT_INTERVAL and live_list(c.list) then return c end
	local totals = N.usable(net) and autocraft.waiting_needs(net) or EMPTY
	if c and c.cver == net.cver and noted[c] == totals and live_list(c.list) then
		c.tick = now
		return c
	end
	local out, by = {}, {}
	for key, t in pairs(totals) do
		local p = parts(key)
		local need = not p[5] and math.ceil(t.sum + t.base - N.count_key(net, key) - 1e-9) or 0
		if need > 0 then
			local sig = by[p[4]]
			if not sig then
				sig = { type = p[1], name = p[2], quality = p[3], count = 0, order = p[4], keys = p[1] == "fluid" and {} or nil }
				by[p[4]] = sig
				out[#out + 1] = sig
			end
			sig.count = sig.count + need
			if sig.keys then sig.keys[key] = need end
		end
	end
	local list = laid_out(out)
	live_lists[list] = true
	if c and same_signals(c.list, list) then
		c.tick, c.cver = now, net.cver                    -- (the same signals: the version stays)
	else
		c = { tick = now, cver = net.cver, n = (c and c.n or 0) + 1, list = list }
		net.msigs = c
	end
	noted[c] = totals
	return c
end

--- the signals an interface writes from a shared list: the filtered ones (filter: key -> true), the MAX_SIGNALS
--- largest if there are more (ties by type, name and quality), in the list's order
--- the section of an unfiltered interface per shared list (a pure function of the list, kept per load)
local built = setmetatable({}, { __mode = "k" })

local function view(list, filter)
	local out = {}
	for _, sig in ipairs(list) do
		if not filter then
			out[#out + 1] = sig
		elseif sig.type == "fluid" and sig.keys then          -- issue #159: the temperatures the filters take
			local n = 0
			for key, count in pairs(sig.keys) do if N.listed(filter, key) then n = n + count end end
			if n >= 1 then out[#out + 1] = { type = "fluid", name = sig.name, count = math.floor(n), order = sig.order } end
		elseif filter[sig.type == "fluid" and ("fluid/" .. sig.name) or sig.name] then
			out[#out + 1] = sig
		end
	end
	if #out <= MAX_SIGNALS then return out end
	--- issue #721: the MAX_SIGNALS largest through the amount of the last one that fits (a sort of plain numbers): every
	--- larger amount is written, and of those with exactly that amount the first in the list's order (type, name, quality)
	local counts = {}
	for i, sig in ipairs(out) do counts[i] = sig.count end
	table.sort(counts)
	local least = counts[#counts - MAX_SIGNALS + 1]
	local room = MAX_SIGNALS
	for i = #counts, #counts - MAX_SIGNALS + 1, -1 do
		if counts[i] > least then room = room - 1 else break end
	end
	local top = {}
	for _, sig in ipairs(out) do
		if sig.count > least then top[#top + 1] = sig
		elseif sig.count == least and room > 0 then
			room = room - 1
			top[#top + 1] = sig
		end
	end
	return top
end

--- Write the network contents into the interface's first section (the only one). Issue #5: from the network's
--- shared list, and nothing while that list is the one the interface wrote last (`force`: write anyway: settings,
--- a blueprint, a paste). Writing single slots costs more than the whole section once it holds hundreds of signals
--- (measured: a few hundred slots cost milliseconds), so a changed list is written whole.
local function circuit_step(rec, force)
	local e = rec.entity
	local net = network_of(e)
	local missing = rec.mode == "missing"                             -- (issue #809: what crafting lacks instead)
	local sigs
	if net then
		if missing then sigs = missing_of(net) else sigs = signals_of(net) end
	end
	local version = sigs and (net.id .. (missing and ":m" or ":") .. sigs.n) or "-"
	if not force and rec.version == version then return end
	local filter
	if #rec.filters > 0 then
		filter = {}
		for _, key in pairs(rec.filters) do filter[key] = true end
	end
	local filters = not filter and sigs and built[sigs]                -- the same version unfiltered: built once
	if not filters then
		filters = {}
		for i, sig in ipairs(sigs and view(sigs.list, filter) or {}) do
			filters[i] = { value = { type = sig.type, name = sig.name, quality = sig.quality or "normal", comparator = "=" },
				min = amount(sig) }
		end
		if not filter and sigs then built[sigs] = filters end
	end
	local cb = e.get_or_create_control_behavior()
	--- issue #420: an unfiltered interface that wrote the last list writes the slots that changed; a filtered one nothing while
	--- its signals are the ones it wrote
	local vsig
	if filter then
		local parts = {}
		for i, f in ipairs(filters) do parts[i] = f.value.type .. "/" .. f.value.name .. "/" .. f.value.quality .. "=" .. f.min end
		vsig = table.concat(parts, ",")
	end
	if not force and cb.sections_count == 1 then
		if filter and net and rec.vsig == vsig and rec.net == net.id then
			rec.version = version
			M.writes[e.unit_number] = "none"
			return
		end
		local diff = not filter and sigs and sigs.diff
		if diff and rec.version == net.id .. ":" .. (sigs.n - 1) and rec.signals == #filters then
			local section = cb.get_section(1)
			for _, i in ipairs(diff) do section.set_slot(i, filters[i]) end
			rec.version = version
			M.writes[e.unit_number] = #diff
			return true
		end
	end
	for i = cb.sections_count, 2, -1 do cb.remove_section(i) end
	local section = cb.get_section(1) or cb.add_section()
	if not section then return end
	section.filters = filters
	M.writes[e.unit_number] = "section"
	rec.signals = #filters
	rec.net = net and net.id or nil
	rec.version = version
	rec.vsig = vsig
	return true
end

--- Set the filter of an interface: a list of keys (items, "fluid/<name>", "fluid/<name>@<degrees>"), empty for everything
function M.set_circuit_filters(entity, keys)
	if not (entity and entity.valid and entity.name == CIRCUIT) then return false end
	local rec = circuit_record(state(), entity)
	local list, seen = {}, {}
	for _, k in pairs(keys or {}) do
		local key = valid_key(k)
		if key and not seen[key] and #list < MAX_FILTERS then
			seen[key] = true
			list[#list + 1] = key
		end
	end
	rec.filters = list
	circuit_step(rec, true)
	return true
end

--- Issue #809: the output mode of an interface: "contents" (the network's contents, the default; also for anything else) or
--- "missing" (what the network's failed crafting starts lack). Writes the signals at once.
function M.set_circuit_mode(entity, mode)
	if not (entity and entity.valid and entity.name == CIRCUIT) then return false end
	local rec = circuit_record(state(), entity)
	rec.mode = mode == "missing" and "missing" or nil
	circuit_step(rec, true)
	return true
end

function M.get_circuit(entity)
	local s = storage.fork_ae2
	local rec = entity and entity.valid and s and s.circuits and s.circuits[entity.unit_number]
	if not rec then return nil end
	return { filters = { table.unpack(rec.filters) }, signals = rec.signals, network = rec.net, mode = rec.mode or "contents" }
end

--------------------------------------------------------------------------------
--- the windows' logic (the windows themselves: scripts/fork-me-windows.lua, issue #68 step R3)
--------------------------------------------------------------------------------

--- why a switched-off maintainer is off, as a LocalisedString (issue #651: the lamp's condition that switches it off, the
--- circuit one first when both fail)
function M.off_text(entity)
	local cl, ll = M.levels(entity)
	if cl ~= false and ll == false then
		local net = entity.surface.find_logistic_network_by_position(entity.position, entity.force)
		return { "fork-me-circuit.maintainer-" .. (net and "logistic-off" or "no-logistic-network") }
	end
	return { "fork-me-circuit.maintainer-disabled" }
end

--- the maintainer's status as a LocalisedString
function M.maintainer_status(entity)
	local rec = M.get_maintainer(entity)
	local st = rec and rec.status or "no-target"
	if st == "running" then
		--- (issue #351: the job of the first row that runs one)
		local job = rec.job
		for _, r in ipairs(rec.rows or {}) do if r.status == "running" and r.job then job = r.job break end end
		local j = job and autocraft.job(job)
		return { "fork-me-circuit.maintainer-running", job or "?", j and j.done or 0, j and j.total or 0 }
	elseif st == "missing" and rec.missing then
		return { "fork-me-circuit.maintainer-missing", autocraft.item_list(rec.missing, 6) }
	elseif st == "too-complex" then                                              -- (issue #932)
		return autocraft.with_missing({ "fork-me-circuit.maintainer-too-complex" }, rec.missing, 6)
	elseif st == "disabled" then
		return M.off_text(entity)
	end
	return { "fork-me-circuit.maintainer-" .. st, autocraft.MAX_TEXT }     -- (issue #750: "too-many" names the limit)
end

--- the statuses with a short text ([fork-me-maint-tab] short-*), for the rows of the window and of the terminal's tab
M.SHORT = {}
for _, st in ipairs({ "stocked", "pending", "no-pattern", "no-cpu", "cpu-too-small", "no-free-cpu", "cpu-not-allowed", "too-many",
	"bad-amount", "stock-changed", "failed", "too-complex", "disabled", "no-power", "no-controller", "conflict" }) do M.SHORT[st] = true end

--- Issue #351: a row's status for the window and its tooltip (LocalisedStrings), from a row of get_maintainer. Issue #939: the
--- status is on one line and the window as wide as it, so it is a short text; the tooltip has the whole reason
function M.row_status(r)
	if not (r and r.key) then return "", "" end
	local st = r.status or "no-target"
	if st == "running" then return { "fork-me-circuit.row-running", r.job or "?" }, "" end
	if st == "missing" then
		return { "fork-me-circuit.row-missing" }, r.missing and { "fork-me-circuit.maintainer-missing", autocraft.item_list(r.missing, 15) } or ""
	end
	local full = { "fork-me-circuit.maintainer-" .. st, autocraft.MAX_TEXT }
	if st == "too-complex" then full = autocraft.with_missing(full, r.missing, 15) end
	return M.SHORT[st] and { "fork-me-maint-tab.short-" .. st } or full, full
end

local COMPARATORS = { ">", "<", "=", ">=", "<=", "!=" }
M.COMPARATORS = COMPARATORS

--- The maintainer's on/off condition (the lamp's circuit condition, kept on the entity, so the game copies it
--- with blueprints and settings paste): { enabled, signal = SignalID or nil, comparator, constant }
function M.get_condition(entity)
	if not (entity and entity.valid and entity.name == MAINTAINER) then return nil end
	local cb = entity.get_or_create_control_behavior()
	local c = cb.circuit_condition or {}
	return { enabled = cb.circuit_enable_disable, signal = c.first_signal, comparator = c.comparator or ">",
		constant = c.constant or 0 }
end

--- Set the condition; nil arguments stay as they are (`signal = false` clears the signal)
function M.set_condition(entity, enabled, signal, comparator, constant)
	if not (entity and entity.valid and entity.name == MAINTAINER) then return false end
	local cb = entity.get_or_create_control_behavior()
	if enabled ~= nil then cb.circuit_enable_disable = enabled and true or false end
	local c = cb.circuit_condition or {}
	local cond = { first_signal = c.first_signal, comparator = c.comparator or ">", constant = c.constant or 0 }
	if signal ~= nil then cond.first_signal = signal or nil end
	if comparator ~= nil then
		for _, v in pairs(COMPARATORS) do if v == comparator then cond.comparator = v end end
	end
	if constant ~= nil then cond.constant = math.floor(tonumber(constant) or 0) end
	cb.circuit_condition = cond
	local rec = maintainer_record(state(), entity)
	rec.retry = nil
	N.update_screen(entity)                     -- issue #254: lit or dark at once (changes through the circuit: the slow step)
	return true
end

--- Issue #639: the maintainer's logistic network condition, the lamp's own (`connect_to_logistic_network`,
--- `logistic_condition`: the game evaluates it, copies it with blueprints, settings paste and clones; maintainer_step reads
--- `disabled`, which covers both): { enabled, cond = { first_signal, comparator, constant, second_signal } }
function M.get_logistic(entity)
	if not (entity and entity.valid and entity.name == MAINTAINER) then return nil end
	local cb = entity.get_or_create_control_behavior()
	local c = cb.logistic_condition or {}
	return { enabled = cb.connect_to_logistic_network, cond = { first_signal = c.first_signal, comparator = c.comparator or "<",
		constant = c.constant or 0, second_signal = c.second_signal } }
end

--- Issue #639: set it; `enabled` nil keeps it, `cond` nil keeps the condition (a whole condition otherwise)
function M.set_logistic(entity, enabled, cond)
	if not (entity and entity.valid and entity.name == MAINTAINER) then return false end
	local cb = entity.get_or_create_control_behavior()
	if enabled ~= nil then cb.connect_to_logistic_network = enabled and true or false end
	if type(cond) == "table" then
		local out = { first_signal = cond.first_signal, comparator = "<", constant = math.floor(tonumber(cond.constant) or 0),
			second_signal = cond.second_signal }
		for _, v in pairs(COMPARATORS) do if v == cond.comparator then out.comparator = v end end
		if out.second_signal then out.constant = nil end
		cb.logistic_condition = out
	end
	local rec = maintainer_record(state(), entity)
	rec.retry = nil
	N.update_screen(entity)
	return true
end

--- Issue #639 (the panel): whether the lamp's circuit and logistic condition hold now (the game's `fulfilled`; nil: it does
--- nothing: off, or the circuit one without a wire)
function M.levels(entity)
	if not (entity and entity.valid and entity.name == MAINTAINER) then return nil, nil end
	local cb = entity.get_or_create_control_behavior()
	local cl, ll
	if cb.circuit_enable_disable and (entity.get_circuit_network(WIRES[1]) or entity.get_circuit_network(WIRES[2])) then
		cl = (cb.circuit_condition or {}).fulfilled == true
	end
	if cb.connect_to_logistic_network then ll = (cb.logistic_condition or {}).fulfilled == true end
	return cl, ll
end

--- the circuit interface's output switch (the combinator's own on/off)
function M.get_circuit_enabled(entity)
	if not (entity and entity.valid and entity.name == CIRCUIT) then return nil end
	return entity.get_or_create_control_behavior().enabled
end

function M.set_circuit_enabled(entity, on)
	if not (entity and entity.valid and entity.name == CIRCUIT) then return false end
	entity.get_or_create_control_behavior().enabled = on and true or false
	return true
end

--- the SignalID of a resource key and the key of a SignalID (for the windows' signal buttons)
M.signal_of = signal_of
M.key_of_signal = key_of_signal

--------------------------------------------------------------------------------
--- step (a hook of the autocrafting step, every 20 ticks)
--------------------------------------------------------------------------------

local budget = { starts = 0 }

local function maintainer_of(unit) return storage.fork_ae2.maintainers[unit] end
local function circuit_of(unit) return storage.fork_ae2.circuits[unit] end

--- one check, then the next one: soon while something is under way (busy). A stocked maintainer with a fixed
--- target is parked (issue #38): checked again only when its key is taken below the target (N.wait_below), its job
--- ends or its settings change; one without a key waits for its settings; one whose network does not work (issue #128: no
--- controller, a conflict, no power) for the network (N.wait_usable). The others (a circuit-bound target, disabled) are checked
--- again after MAINTAINER_IDLE ticks (the probe list: the check is cheap).
local function visit_maintainer(rec, unit)
	local s = storage.fork_ae2
	if not rec.entity.valid then drop_maintainer(s, unit) return end
	local fallback = rec.park ~= nil                         -- (the slow fallback visit of a parked maintainer)
	maintainer_step(rec, budget)
	local now = game.tick
	local st = rec.status
	if fallback and st ~= "stocked" and st ~= "no-target" and st ~= "no-power" and st ~= "no-network" then
		Sched.missed("maintainer")                               -- (its wake was missed)
	end
	if st == "waiting" then
		Sched.at(s.mq, rec, unit, now + 1)                       -- no start left in this tick
		return 1
	elseif st == "running" or st == "other-job" or st == "no-cpu" then
		Sched.at(s.mq, rec, unit, now + MAINTAINER_BUSY)
		return 1
	elseif rec.retry and rec.retry > now then
		Sched.at(s.mq, rec, unit, math.min(rec.retry, now + MAINTAINER_IDLE))
		return 1
	elseif st == "no-target" then
		Sched.park(s.mq, rec, unit, "no-target")
		return 0
	elseif st == "no-power" or st == "no-network" then
		--- issue #128: its network does not work (no controller, a conflict, no power): parked until the network wakes it
		--- (N.wait_usable: a change of the graph, or the slow step's look at the controller's power)
		local net = N.network_of(rec.entity)
		if net then
			N.wait_usable(net, "maint", unit)
			Sched.park(s.mq, rec, unit, st)
			return 0
		end
	end
	if st == "stocked" and rec.waits then
		local net = network_of(rec.entity)
		if net then
			--- (issue #351: every row's key wakes it; a row that takes its amount from the circuit keeps it probed)
			local circuit_bound = rec.circuit_all
			for _, w in ipairs(rec.waits) do N.wait_below(net, w[1], "maint", unit, w[2]) end
			for _, r in ipairs(rows_of(rec)) do if r.key and r.circuit then circuit_bound = true end end
			if not circuit_bound then
				Sched.park(s.mq, rec, unit, "stocked")
				return 0
			end
		end
	end
	Sched.at(s.mq, rec, unit, now + MAINTAINER_IDLE, true)
	return 0
end

local function visit_circuit(rec, unit)
	local s = storage.fork_ae2
	if not rec.entity.valid then drop_circuit(s, unit) return end
	local net = network_of(rec.entity)
	--- (issue #809: an interface in the mode "missing" never makes the contents' list; its own is short and made in the step)
	if net and rec.mode ~= "missing" and stale(net) then
		--- the network's list now, the write at the next visit the budget has: at the front of the queue, before the backlog.
		--- Due "at the next tick" it went behind every interface that waited already; with more interfaces than the budget
		--- visits in CIRCUIT_INTERVAL it came round when the list was old again, and an interface alone on a network whose
		--- contents keep changing made the list at every visit and never wrote it.
		signals_of(net)
		Sched.wake(s.cq, rec, unit)
		return
	end
	local written = circuit_step(rec)
	Sched.at(s.cq, rec, unit, game.tick + CIRCUIT_INTERVAL)
	return written and 1 or 0
end

--- every tick (a hook of the autocrafting module): the maintainers and circuit interfaces that are due
local function on_tick(s, tick)
	if not (s.maintainers or s.circuits) then return end
	s = state()
	if #s.mlist > 0 then
		budget.starts = STARTS_PER_TICK
		Sched.run(s.mq, tick, Sched.setting("maintainer"), Sched.setting("maintainer_max"), maintainer_of, visit_maintainer,
			visit_maintainer, "maintainer")
	end
	if #s.clist > 0 then
		--- (every tick, also with a budget of 0: the units due now join the backlog)
		local rate = Sched.per_second(Sched.setting("circuit"), tick)
		Sched.run(s.cq, tick, rate, rate, circuit_of, visit_circuit, visit_circuit, "circuit")
	end
end
autocraft.step_hooks[#autocraft.step_hooks + 1] = on_tick

--------------------------------------------------------------------------------
--- build, paste, blueprints, clones
--------------------------------------------------------------------------------

--- `tags`: blueprint tags of a built ghost; `source`: the original of a cloned entity
function M.on_built(entity, tags, source)
	if not (entity and entity.valid) then return end
	if entity.name == MAINTAINER then
		maintainer_record(state(), entity)
		local t = type(tags) == "table" and tags[MAINT_TAG] or nil
		if type(t) == "table" then
			apply_settings(entity, t)
		elseif source and source.valid and source.name == MAINTAINER then
			local from = storage.fork_ae2.maintainers[source.unit_number]
			if from then apply_settings(entity, settings_of(from)) end
		end
	elseif entity.name == CIRCUIT then
		local rec = circuit_record(state(), entity)
		local t = type(tags) == "table" and tags[CIRCUIT_TAG] or nil
		if type(t) == "table" and type(t.filters) == "table" then
			rec.mode = t.mode == "missing" and "missing" or nil        -- (issue #809; a tag without it: the contents)
			M.set_circuit_filters(entity, t.filters)
		elseif source and source.valid and source.name == CIRCUIT then
			local from = M.get_circuit(source)
			rec.mode = from and from.mode == "missing" and "missing" or nil
			M.set_circuit_filters(entity, from and from.filters or {})
		else
			circuit_step(rec, true)        -- a blueprint also carries the signals of the moment: replace them
		end
	end
end

--- Issue #660: a level maintainer or circuit interface mined, destroyed or removed by a script (also the stand-in of a ghost's
--- window) leaves its records and its queue at once, as the blocks of the other modules do, so a removed block costs no visit.
--- (The visit still drops a record whose entity went without an event.) What its queue's lists hold of it stays as a stale
--- entry that the queue passes over without counting it (Sched.forget).
function M.on_removed(entity)
	if not (entity and entity.valid and entity.unit_number) then return end
	local name = entity.name
	if name ~= MAINTAINER and name ~= CIRCUIT then return end
	local s = storage.fork_ae2
	if not s then return end
	local unit = entity.unit_number
	if name == MAINTAINER then
		if s.maintainers and s.maintainers[unit] then drop_maintainer(s, unit) end
	elseif s.circuits and s.circuits[unit] then
		drop_circuit(s, unit)
	end
end

--- Issue #704: the level maintainer `source` was moved to `destination` (scripts/fork-me-move.lua). The clone has its rows
--- already (M.on_built with a source); the job of each row, its state and what the circuit's rows hold go to it, so the
--- maintainer at the new place waits for the job it started and does not start a second one. (The jobs themselves name
--- the clone as their owner: M.carry_links of scripts/fork-me-autocraft.lua.)
function M.on_moved(source, destination)
	if not (source.valid and destination.valid and source.name == MAINTAINER and destination.name == MAINTAINER) then return end
	local s = storage.fork_ae2
	local a, b = s and s.maintainers[source.unit_number], s and s.maintainers[destination.unit_number]
	if not (a and b) or a == b then return end
	local from, to = rows_of(a), rows_of(b)
	for i, row in ipairs(from) do
		local t = to[i]
		if t and t.key == row.key then
			t.job, t.status, t.missing, t.retry, t.noted, t.stock, t.target = row.job, row.status, row.missing, row.retry,
				row.noted, row.stock, row.target
			t.fail = row.fail                                 -- (issue #902: why the last job failed)
			row.job, row.noted = nil, nil
		end
	end
	b.crows, a.crows = a.crows, nil
	b.job, b.status, b.stock, b.target, b.missing = a.job, a.status, a.stock, a.target, a.missing
	a.job = nil
end

--- copy the settings (shift right click, shift left click); the game copies the lamp's circuit condition
--- and the combinator's signals itself, the interface rewrites them at once
function M.on_entity_settings_pasted(event)
	local src, dst = event.source, event.destination
	if not (src and src.valid and dst and dst.valid and src.name == dst.name) then return end
	if src.name == MAINTAINER then
		local s = state()
		local from = s.maintainers[src.unit_number]
		apply_settings(dst, from and settings_of(from) or { amount = 0, circuit = false })
		N.update_screen(dst)                    -- issue #254: the pasted condition
	elseif src.name == CIRCUIT then
		local from = M.get_circuit(src)
		circuit_record(state(), dst).mode = from and from.mode == "missing" and "missing" or nil     -- (issue #809)
		M.set_circuit_filters(dst, from and from.filters or {})
	else
		return
	end
end

--- blueprint hook of the autocrafting module: the settings as entity tags
local function tag_blueprint(bp, mapping)
	local s = storage.fork_ae2
	if not (s and (s.maintainers or s.circuits)) then return end
	for index, entity in pairs(mapping) do
		if entity.valid then
			if entity.name == MAINTAINER and s.maintainers then
				local rec = s.maintainers[entity.unit_number]
				if rec then bp.set_blueprint_entity_tag(index, MAINT_TAG, settings_of(rec)) end
			elseif entity.name == CIRCUIT and s.circuits then
				local rec = s.circuits[entity.unit_number]
				--- (issue #809: `mode` only when it is not the contents, so a tag of before and one of now are the same)
				if rec then bp.set_blueprint_entity_tag(index, CIRCUIT_TAG, { filters = { table.unpack(rec.filters) }, mode = rec.mode }) end
			end
		end
	end
end
autocraft.blueprint_hooks[#autocraft.blueprint_hooks + 1] = tag_blueprint

--- Rebuild the registries from the world; settings are kept by unit number, resources that no longer
--- exist are dropped.
--- Issue #503: before on_configuration_changed (control.lua) the networks' shared signal lists (net.sigs) are made again at
--- their next use: a list may name an item that is gone, and the engine refuses it (the version numbers go on, so every
--- interface writes the new list)
function M.clean_removed_items()
	local s = storage.fork_me_net
	for _, net in pairs(s and s.nets or {}) do
		if net.sigs then
			net.sigs.cver, net.sigs.tick, net.sigs.list, net.sigs.diff = nil, -CIRCUIT_INTERVAL - 1, {}, nil
			net.sigs.by, net.sigs.cnt = nil, nil               -- (issue #721: no kept list across a change of the mods)
		end
		net.ckeys = nil
		net.msigs = nil                                      -- (issue #809: the list of what crafting lacks, too)
	end
end

function M.on_configuration_changed()
	local s = state()
	local old_m, old_c = s.maintainers, s.circuits
	s.maintainers, s.mlist, s.mcursor, s.mq = {}, {}, 1, Sched.new("maint")
	s.circuits, s.clist, s.ccursor, s.cq = {}, {}, 1, Sched.new("circuit")
	for _, surface in pairs(game.surfaces) do
		for _, e in pairs(surface.find_entities_filtered{ name = { MAINTAINER, CIRCUIT } }) do
			local unit = e.unit_number
			if e.name == MAINTAINER then
				local rec = maintainer_record(s, e)
				local old = old_m[unit]
				if old then
					rec.key = valid_key(old.key, true)
					rec.amount = clamp_amount(rec.key, old.amount)
					rec.circuit = old.circuit and true or false
					rec.job = old.job
					--- issue #351: the rows (row 1 is the fields above) and their jobs
					rec.rows = nil
					local rows = rows_of(rec)
					for i, r in ipairs(old.rows or {}) do
						if i > 1 and i <= MAX_ROWS then
							local k = valid_key(r.key, true)
							rows[i] = { key = k, amount = clamp_amount(k, r.amount), circuit = r.circuit and true or false,
								batch = r.batch, job = r.job, fail = k == r.key and r.fail or nil }      -- (issue #902: fail)
						elseif i == 1 then
							rows[1].batch = r.batch
							rows[1].job = r.job or rows[1].job
							rows[1].fail = rows[1].key == r.key and r.fail or nil
						end
					end
					rec.circuit_all = old.circuit_all
					--- issue #503: the circuit's rows by key, a replaced item's under its replacement, a removed one's dropped
					if old.crows then
						local keys = {}
						for k in pairs(old.crows) do keys[#keys + 1] = k end
						table.sort(keys)
						rec.crows = {}
						for _, k in ipairs(keys) do
							local nk = valid_key(k, true)
							if nk and not rec.crows[nk] then
								local row = old.crows[k]
								if type(row) == "table" then row.key = nk end
								rec.crows[nk] = row
							end
						end
					end
				end
			else
				local rec = circuit_record(s, e)
				local old = old_c[unit]
				if old then
					rec.mode = old.mode == "missing" and "missing" or nil      -- (issue #809)
					local seen = {}
					for _, k in pairs(old.filters or {}) do            -- (issue #503: a replaced item's key is its replacement's)
						local nk = valid_key(k)
						if nk and not seen[nk] and #rec.filters < MAX_FILTERS then
							seen[nk] = true
							rec.filters[#rec.filters + 1] = nk
						end
					end
				end
			end
		end
	end
	table.sort(s.mlist)
	table.sort(s.clist)
end

--- Other mods and the devcheck runtime test use the same code paths. Keys are item names or
--- "fluid/<name>".
remote.add_interface("gregtorio-me-circuit", {
	--- issue #721 (tests): the network's list made now (as if it were due) and compared with one made from scratch: a
	--- problem or nil, whether the kept list was used, the version
	list_check = function(entity)
		local net = network_of(entity)
		if not net then return "no network" end
		if net.sigs then net.sigs.tick = -CIRCUIT_INTERVAL - 1 end
		local kept = net.sigs ~= nil and net.sigs.by ~= nil and net.ckeys ~= nil
		local c = signals_of(net)
		local fresh = network_signals(net)
		if not same_signals(c.list, fresh) then
			local a, b = {}, {}
			for i, sig in ipairs(c.list) do a[i] = sig.order:gsub("%c", "/") .. "=" .. sig.count end
			for i, sig in ipairs(fresh) do b[i] = sig.order:gsub("%c", "/") .. "=" .. sig.count end
			return "kept " .. table.concat(a, " ") .. " | fresh " .. table.concat(b, " "), kept, c.n
		end
		for i, sig in ipairs(c.list) do
			if sig.i ~= i then return "signal " .. i .. " has the place " .. tostring(sig.i), kept, c.n end
		end
		return nil, kept, c.n
	end,
	--- issue #721 (tests): the signals an unfiltered interface writes of a list ({ { order, count } } in the list's order):
	--- their order strings
	top = function(list)
		local out = {}
		for i, sig in ipairs(view(list)) do out[i] = sig.order end
		return out
	end,
	--- issue #420 (tests): what the last write of a circuit interface wrote ("section", a number of slots, "none"; nil: nothing
	--- since `clear`)
	last_write = function(entity, clear)
		local unit = entity and entity.valid and entity.unit_number
		if not unit then return nil end
		local w = M.writes[unit]
		if clear then M.writes[unit] = nil end
		return w
	end,
	--- issue #420 (tests): a circuit interface's update now, as its visit makes it (the network's list made anew when it is due)
	update = function(entity)
		local rec = entity and entity.valid and storage.fork_ae2 and storage.fork_ae2.circuits
			and storage.fork_ae2.circuits[entity.unit_number]
		if rec then circuit_step(rec) end
	end,
	--- issue #660 (tests): the records and the units their queues count (busy and probed), of the maintainers and the circuit
	--- interfaces; the circuit interfaces' budget (updates per second) and interval
	queues = function()
		local s = storage.fork_ae2
		local function n(q) local a, b = 0, 0 if q then a, b = Sched.counts(q) end return a + b end
		return { maintainers = s and s.maintainers and table_size(s.maintainers) or 0, mq = n(s and s.mq),
			circuits = s and s.circuits and table_size(s.circuits) or 0, cq = n(s and s.cq), clist = s and s.clist and #s.clist or 0,
			rate = Sched.setting("circuit"), interval = CIRCUIT_INTERVAL }
	end,
	--- issue #38 (tests): when a level maintainer or circuit interface is visited next
	schedule = function(entity)
		local s = storage.fork_ae2
		local unit = entity and entity.valid and entity.unit_number
		local rec = unit and s and ((s.maintainers and s.maintainers[unit]) or (s.circuits and s.circuits[unit]))
		if not rec then return nil end
		local due = rec.due
		return { due = (due and due > 0) and due or nil, probing = rec.sq == true and not rec.park, parked = rec.park, front = due == Sched.FRONT,
			backlog = due == Sched.BACKLOG, status = rec.status }
	end,
	--- key (false clears it), amount, circuit (take the amount from the circuit signal); nil keeps a value; issue #351: the
	--- row (1 to 5, default 1) and its batch
	set_maintainer = function(entity, key, amount, circuit, row, batch)
		return M.set_maintainer(entity, key, amount, circuit, row, batch)
	end,
	--- issue #351: "craft what the circuit asks"
	set_circuit_all = function(entity, on) return M.set_circuit_all(entity, on) end,
	--- { key, amount, circuit, status, job, stock, target, missing } (stock and target of the last check), issue #351: rows,
	--- circuit_all, crows (the rows of the signals)
	get_maintainer = function(entity) return M.get_maintainer(entity) end,
	--- list of keys, empty for everything; writes the signals at once
	set_circuit_filters = function(entity, keys) return M.set_circuit_filters(entity, keys) end,
	--- { filters, signals = number of signals written, network = network id, mode = "contents" or "missing" (issue #809) }
	get_circuit = function(entity) return M.get_circuit(entity) end,
	--- issue #809: the output mode, "contents" (the network's contents) or "missing" (what its failed crafting starts lack);
	--- writes the signals at once
	set_circuit_mode = function(entity, mode) return M.set_circuit_mode(entity, mode) end,
	--- the windows (R3): the maintainer's circuit condition, the circuit interface's output switch, the status
	get_condition = function(entity) return M.get_condition(entity) end,
	set_condition = function(entity, enabled, signal, comparator, constant)
		return M.set_condition(entity, enabled, signal, comparator, constant)
	end,
	--- issue #639: the maintainer's logistic condition (the lamp's) and the levels of both conditions
	get_logistic = function(entity) return M.get_logistic(entity) end,
	set_logistic = function(entity, enabled, cond) return M.set_logistic(entity, enabled, cond) end,
	levels = function(entity) return { M.levels(entity) } end,
	get_circuit_enabled = function(entity) return M.get_circuit_enabled(entity) end,
	set_circuit_enabled = function(entity, on) return M.set_circuit_enabled(entity, on) end,
	maintainer_status = function(entity) return M.maintainer_status(entity) end,
	--- writes the signals of an interface now (what the step does)
	update_circuit = function(entity)
		if not (entity and entity.valid and entity.name == CIRCUIT) then return false end
		circuit_step(circuit_record(state(), entity), true)
		return true
	end,
	--- issue #809 (tests): a note of what a failed crafting start lacked, as the level maintainer and the Crafting Cards make
	--- it (autocraft.note_missing): by the member `entity` of a network, under the name `owner`; `missing` nil: the note goes
	note_missing = function(entity, owner, missing, upto)
		autocraft.note_missing(owner, entity.unit_number, N.network_of(entity), missing, upto)
	end,
	paste = function(source, destination) M.on_entity_settings_pasted{ source = source, destination = destination } end,
	built = function(entity, tags) M.on_built(entity, tags) end,
})

return M
