-- SG2-1-bracket_fault_log_once_spec_test.lua
--
-- A bracket callback that fails writes ONE log line for its site, not one per call.
--
-- The work-area bracket runs once per work area per update while the tool works
-- (WorkArea.lua:182-183, see SGWorkAreaInstaller's header), and the station, sale and
-- load brackets run on each update tick while a trailer loads or unloads. A fault
-- that stays (a hook that throws every time) used to print a line on every call. The
-- sowing bracket already logs once per key (SGGroundArea.lua `sowingOpen` and
-- `sowingClose`); these brackets now do the same.
--
-- Each group enters through the real installers: SGWorkAreaInstaller.install with
-- bracketFactory on the engine's captured pointer (modelled as in
-- SG2-1-workarea_installer_spec_test.lua), and SGStationAdapter.install,
-- installSaleBracket and installLoadBracket on the engine model's stations. Each
-- group calls the bracket N times and counts the lines with that site's text.
--
-- Groups:
--   W  work-area bracket: open and close failures, across two vehicles
--   S  station adapter (load and unload correction): open, close, failure observer, per kind
--   P  sale bracket: open, close, phase entry, phase exit
--   L  load bracket: open, close
--   R  the native result is unchanged: returns, and a native error is re-raised
--
--!load: tools/test/lua/SG2-2-engine_model.lua, src/core/SGValues.lua, src/native/SGWorkAreaInstaller.lua, src/native/SGStationAdapter.lua

local I, SA = SGWorkAreaInstaller, SGStationAdapter
local N = 50

g_server = g_server or {}
g_currentMission.accessHandler = g_currentMission.accessHandler
    or { canFarmAccess = function() return true end }

local function group(name, fn)
    local ok, err = pcall(fn)
    if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

-- Every line printed while fn runs. The framework prints its own markers, so no
-- assertion runs inside.
local function printed(fn)
    local lines, orig = {}, print
    print = function(...)
        local t = {}
        for i = 1, select("#", ...) do t[i] = tostring(select(i, ...)) end
        lines[#lines + 1] = table.concat(t, " ")
    end
    local ok, err = pcall(fn)
    print = orig
    if not ok then error(err, 0) end
    return lines
end

local function count(lines, needle)
    local n = 0
    for _, l in ipairs(lines) do
        if l:find(needle, 1, true) then n = n + 1 end
    end
    return n
end

local function boom(what) return function() error(what .. " boom", 0) end end
-- A fault whose text changes on every call (a counter, a table address): a key made
-- from the error text would print it every time.
local function drifting(what)
    local n = 0
    return function() n = n + 1 error(what .. " boom " .. n, 0) end
end

-- ── the engine's work-area chain, modelled (copyTypeFunctionsInto, WorkArea:onLoad)
local function buildVehicle(fn)
    local vehicle = { spec_sg = {}, spec_workArea = { workAreas = {} } }
    vehicle.processThing = fn
    table.insert(vehicle.spec_workArea.workAreas, { functionName = "processThing", processingFunction = vehicle.processThing })
    return vehicle
end
--- Dispatch exactly as WorkArea.lua:183 does.
local function engineCall(vehicle, dt)
    local wa = vehicle.spec_workArea.workAreas[1]
    return wa.processingFunction(vehicle, wa, dt or 16)
end

-- ══════════════════════════════════════════════════════════════════════════
-- W. The work-area bracket
-- ══════════════════════════════════════════════════════════════════════════
group("W", function()
    local real = function() return 250, 3 end
    local v1, v2 = buildVehicle(real), buildVehicle(real)
    local mk = I.bracketFactory(drifting("open"), boom("close"))
    T.eq("W0 [reached] the bracket is installed on the captured pointer", I.install(v1, "spec_sg", "processThing", mk) + I.install(v2, "spec_sg", "processThing", mk), 2)
    local firsts = {}
    local lines = printed(function()
        for _ = 1, N do
            local a, b = engineCall(v1)
            firsts[#firsts + 1] = tostring(a) .. "/" .. tostring(b)
        end
        for _ = 1, N do engineCall(v2) end
    end)
    T.eq("W1 a failing open over 2 x 50 calls logs one line", count(lines, "work-area bracket: open failed"), 1)
    T.eq("W2 a failing close over 2 x 50 calls logs one line", count(lines, "work-area bracket: close failed"), 1)
    T.eq("W3 the line names the first error, whose text then changes on every call", count(lines, "(open boom 1)"), 1)
    T.eq("W3b and says that repeats are not logged", count(lines, "; logged once"), 2)
    T.eq("W4 nothing else is printed", #lines, 2)
    T.eq("W5 every call still returns the native values", firsts[N], "250/3")
end)

-- ══════════════════════════════════════════════════════════════════════════
-- S. The station adapter (the corrected load and unload loops)
-- ══════════════════════════════════════════════════════════════════════════
local function badSource()
    return {
        getFillLevel = function() return 0 / 0 end,   -- a non-finite level: a failed operation
        getFreeCapacity = function() return 0 / 0 end,
        setFillLevel = function() end,
    }
end

group("S", function()
    local loadSt = LoadingStation.newModel()
    loadSt:addSourceStorage(badSource())
    local unloadSt = UnloadingStation.newModel()
    unloadSt:addTargetStorage(badSource())
    local hooks = { open = drifting("open"), failure = drifting("observer") }
    T.eq("S0 [reached] the load and unload loops are installed", tostring(SA.install(loadSt, SA.LOAD, hooks)) .. "/" .. tostring(SA.install(unloadSt, SA.UNLOAD, hooks)), "true/true")
    local served = {}
    local lines = printed(function()
        for _ = 1, N do served[#served + 1] = loadSt:removeFillLevel(17, 10, 1) end
        for _ = 1, N do unloadSt:addFillLevelFromTool(1, 10, 17, nil, 3) end
    end)
    T.eq("S1 a failing LOAD open over 50 calls logs one line, its text changing each call", count(lines, "station adapter: LOAD open failed"), 1)
    T.eq("S1b and a failing UNLOAD open is not hidden by it: one line", count(lines, "station adapter: UNLOAD open failed"), 1)
    T.eq("S2 a failing failure observer on LOAD over 50 calls logs one line", count(lines, "station adapter: LOAD failure observer failed"), 1)
    T.eq("S2b and on UNLOAD one line of its own", count(lines, "station adapter: UNLOAD failure observer failed"), 1)
    T.eq("S2c each line says that repeats are not logged", count(lines, "; logged once"), 4)
    T.eq("S3 the load still returns its unserved demand", served[N], 10)

    -- The close runs only after an open that gave a token.
    local okSt = LoadingStation.newModel()
    T.eq("S4 [reached] a second station is installed", (SA.install(okSt, SA.LOAD, { open = function() return "tok" end, close = boom("close") })), true)
    lines = printed(function()
        for _ = 1, N do okSt:removeFillLevel(17, 10, 1) end
    end)
    T.eq("S5 a failing close over 50 calls logs one line", count(lines, "station adapter: LOAD close failed"), 1)
    T.eq("S6 nothing else is printed", #lines, 1)
end)

-- ══════════════════════════════════════════════════════════════════════════
-- P. The sale bracket
-- ══════════════════════════════════════════════════════════════════════════
group("P", function()
    local st = SellingStation.newModel()
    T.eq("P0 [reached] the sale bracket is installed", (SA.installSaleBracket(st, { saleOpen = boom("open"), phaseEnter = boom("enter") })), true)
    local accepted = {}
    local lines = printed(function()
        for _ = 1, N do accepted[#accepted + 1] = st:addFillLevelFromTool(1, 10, 1, nil, 3, nil) end
    end)
    T.eq("P1 a failing sale open over 50 calls logs one line", count(lines, "sale bracket: open failed"), 1)
    T.eq("P2 a failing phase entry over 50 sales logs one line", count(lines, "sale bracket: phase entry failed"), 1)
    T.eq("P3 every delivery is still sold", tostring(#st.sold) .. "/" .. tostring(accepted[N]), tostring(N) .. "/10")

    local st2 = SellingStation.newModel()
    T.eq("P4 [reached] a second sale bracket is installed", (SA.installSaleBracket(st2, {
        saleOpen = function() return "tok" end, saleClose = boom("close"),
        phaseEnter = function() return "phase" end, phaseExit = boom("exit"),
    })), true)
    lines = printed(function()
        for _ = 1, N do st2:addFillLevelFromTool(1, 10, 1, nil, 3, nil) end
    end)
    T.eq("P5 a failing sale close over 50 calls logs one line", count(lines, "sale bracket: close failed"), 1)
    T.eq("P6 a failing phase exit over 50 sales logs one line", count(lines, "sale bracket: phase exit failed"), 1)
    T.eq("P7 nothing else is printed", #lines, 2)
    T.eq("P8 each line says that repeats are not logged", count(lines, "; logged once"), 2)
end)

-- ══════════════════════════════════════════════════════════════════════════
-- L. The load TRANSFER bracket
-- ══════════════════════════════════════════════════════════════════════════
group("L", function()
    local st = LoadingStation.newModel()
    T.eq("L0 [reached] the load bracket is installed", (SA.installLoadBracket(st, { loadOpen = boom("open") })), true)
    local got = {}
    local lines = printed(function()
        -- fillDelta 0 takes the native early exit (LoadingStation.lua:188-219, modelled).
        for _ = 1, N do got[#got + 1] = st:addFillLevelToFillableObject({}, 1, 17, 0, nil, 3) end
    end)
    T.eq("L1 a failing load open over 50 calls logs one line", count(lines, "load bracket: open failed"), 1)
    T.eq("L2 the native return is unchanged", got[N], 0)

    local st2 = LoadingStation.newModel()
    T.eq("L3 [reached] a second load bracket is installed", (SA.installLoadBracket(st2, { loadOpen = function() return "tok" end, loadClose = boom("close") })), true)
    lines = printed(function()
        for _ = 1, N do st2:addFillLevelToFillableObject({}, 1, 17, 0, nil, 3) end
    end)
    T.eq("L4 a failing load close over 50 calls logs one line", count(lines, "load bracket: close failed"), 1)
    T.eq("L5 nothing else is printed", #lines, 1)
    T.eq("L6 the line says that repeats are not logged", count(lines, "; logged once"), 1)
end)

-- ══════════════════════════════════════════════════════════════════════════
-- R. The native call is untouched: an error from it is still re-raised every time
-- ══════════════════════════════════════════════════════════════════════════
group("R", function()
    local v = buildVehicle(function() error("native exploded", 0) end)
    -- Callbacks that do not throw, so this group does not depend on the once-state of W.
    I.install(v, "spec_sg", "processThing", I.bracketFactory(function() return "tok" end, function() end))
    local raised = 0
    local lastErr
    local lines = printed(function()
        for _ = 1, N do
            local ok, err = pcall(engineCall, v)
            if not ok then raised = raised + 1 lastErr = err end
        end
    end)
    T.eq("R1 the native error is re-raised on every call", raised, N)
    T.eq("R2 unchanged", lastErr, "native exploded")
    T.eq("R3 and nothing is printed for a native error", #lines, 0)
end)
