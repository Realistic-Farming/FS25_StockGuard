-- SG-81: a save whose material types a mod provided, and no installed mod provides any more, stops the
-- load (SAVED_MAPPING_REMOVED). The dialog showed only the reason code and one type, so the player
-- could not tell which mod to put back. It now names every type that went and says what to do.
--!load: src/core/SGClassHook.lua, src/capacity/SGSha256.lua, src/capacity/SGCanonicalProfile.lua, src/capacity/SGWireFormats.lua, src/capacity/SGCapacity.lua
-- The bar goes through the real SGCapacity: prepareGround (the saved mapping against the registered
-- types), noticeText and presentFailure (the dialog and the log). Only the engine side is faked: the
-- height manager's rows, the i18n table, InfoDialog and the menu teardown.
-- Not covered: a real map load, a dedicated server, a translated language file.

local CAP = SGCapacity
local channels = { typeFirst = 0, typeNum = 6, heightFirst = 6, heightNum = 6 }

local function hm(rows)
  local m = { heightTypeFirstChannel = 0, heightTypeNumChannels = 6, heightTypes = {}, tipTypeMappings = nil, sorted = 0 }
  for i, r in ipairs(rows) do m.heightTypes[i] = { index = i, fillTypeName = r[1], fillTypeIndex = r[2], canBeTipped = true } end
  m.sortHeightTypes = function(self)
    self.sorted = self.sorted + 1
    table.sort(self.heightTypes, function(a, b) return a.fillTypeIndex < b.fillTypeIndex end)
    for i, ht in ipairs(self.heightTypes) do ht.index = i end
  end
  return m
end

-- The save knows `saved` (lowercase name to index); the game has WHEAT only.
local function refused(saved)
  local c = CAP.new()
  local m = hm({ { "WHEAT", 100 } })
  m.tipTypeMappings = saved
  local ok = c:prepareGround(m, {}, channels, true)
  return c, ok
end

local shown, quits, logged = {}, 0, {}
InfoDialog = { INSTANCE = {}, show = function(text, cb) shown[#shown + 1] = text if cb then cb() end end }
OnInGameMenuMenu = function() quits = quits + 1 end
g_dedicatedServer = nil
g_i18n = { getText = function(_, k) return k end }   -- no text for any key: the defaults in the code

local realPrint = print
local function present(c)
  shown, quits, logged = {}, 0, {}
  print = function(...) local t = {} for i = 1, select("#", ...) do t[#t + 1] = tostring((select(i, ...))) end logged[#logged + 1] = table.concat(t, " ") end
  local mission = { cancelLoading = false }
  local ok, err = pcall(c.presentFailure, c, mission)
  print = realPrint
  if not ok then error(err) end
  return mission
end
local function loggedHas(sub) for _, l in ipairs(logged) do if l:find(sub, 1, true) then return true end end return false end

-- (a) one type went
do
  local c, ok = refused({ wheat = 1, zinc = 2 })
  T.eq("a1 the load is refused", ok, false)
  T.eq("a2 with the removed-type reason", c.reasonCode, "SAVED_MAPPING_REMOVED")
  T.eq("a3 `offending` still names the type", c.offending, "zinc")
  T.eq("a4 the list holds the one type", table.concat(c.removedTypes or {}, ","), "zinc")
  local text = c:noticeText()
  T.ok("a5 the notice names the type", text:find("ZINC", 1, true) ~= nil)
  T.ok("a6 and says what to do", text:find("Add that mod back", 1, true) ~= nil)
  T.ok("a7 and does not show the raw reason code", text:find("SAVED_MAPPING_REMOVED", 1, true) == nil)
  local mission = present(c)
  T.eq("a8 one dialog", #shown, 1)
  T.eq("a9 the dialog is that notice", shown[1], text)
  T.eq("a10 loading is cancelled", mission.cancelLoading, true)
  T.eq("a11 and the menu torn down once", quits, 1)
  T.ok("a12 the log carries the notice too", loggedHas("ZINC"))
  present(c)
  T.eq("a13 a second call is quiet", #shown, 0)
end

-- (b) several types went: all named, in a fixed order
do
  local c = refused({ wheat = 1, mango = 2, alpha = 3, zinc = 4 })
  T.eq("b1 every removed type is listed, sorted", table.concat(c.removedTypes or {}, ","), "alpha,mango,zinc")
  T.eq("b2 `offending` is the first of them, the same on every run", c.offending, "alpha")
  local text = c:noticeText()
  T.ok("b3 the notice lists them", text:find("ALPHA, MANGO, ZINC", 1, true) ~= nil)
  T.ok("b4 and not the type that is still there", text:find("WHEAT", 1, true) == nil)
end

-- (c) a long list is cut
do
  local saved = { wheat = 1 }
  for i = 1, 14 do saved[string.format("t%02d", i)] = i + 1 end
  local c = refused(saved)
  T.eq("c1 all 14 are in the list", #(c.removedTypes or {}), 14)
  local text = c:noticeText()
  T.ok("c2 the notice shows the first twelve", text:find("T12", 1, true) ~= nil)
  T.ok("c3 not the thirteenth", text:find("T13", 1, true) == nil)
  T.ok("c4 and marks the cut", text:find("T12, ...", 1, true) ~= nil)
end

-- (d) a type that only moved does not stop the load
do
  local c = CAP.new()
  local m = hm({ { "WHEAT", 100 }, { "ZINC", 400 } })
  m.tipTypeMappings = { wheat = 2, zinc = 1 }
  T.eq("d1 a moved type is accepted", c:prepareGround(m, {}, channels, true), true)
  T.eq("d2 and nothing is recorded as removed", c.removedTypes, nil)
  T.eq("d3 a controller starts with no removed types", CAP.new().removedTypes, nil)
end

-- (e) the other refusals keep their text
do
  local c = CAP.new()
  local m = hm({ { "WHEAT", 100 } })
  m.tipTypeMappings = { wheat = 64 }
  T.eq("e1 an index above capacity refuses", c:prepareGround(m, {}, channels, true), false)
  local text = c:noticeText()
  T.ok("e2 its notice is the reason code and the type", text:find("SAVED_MAPPING_OUT_OF_RANGE (wheat)", 1, true) ~= nil)
  T.ok("e3 it is not the removed-type notice", text:find("Add that mod back", 1, true) == nil)
end

-- (f) a language file that has no text for the new key shows the default, not the engine's marker
do
  g_i18n = { getText = function(_, k)
    if k == "sg6_capacity_removed" then return "Missing 'sg6_capacity_removed' in l10nde.xml" end
    return k
  end }
  local text = (refused({ wheat = 1, zinc = 2 })):noticeText()
  T.ok("f1 the default text, with the type", text:find("ZINC", 1, true) ~= nil and text:find("Add that mod back", 1, true) ~= nil)
  T.ok("f2 no engine marker", text:find("Missing '", 1, true) == nil)
end

-- (g) a language file that has the text uses it
do
  g_i18n = { getText = function(_, k) if k == "sg6_capacity_removed" then return "TRANSLATED: %s" end return k end }
  T.eq("g1 the translated text with the type", (refused({ wheat = 1, zinc = 2 })):noticeText(), "TRANSLATED: ZINC")
end

-- (h) a translated text that cannot be formatted falls back to the default
do
  g_i18n = { getText = function(_, k) if k == "sg6_capacity_removed" then return "100%d broken %s" end return k end }
  local text = (refused({ wheat = 1, zinc = 2 })):noticeText()
  T.ok("h1 the default is shown, with the type", text:find("ZINC", 1, true) ~= nil and text:find("Add that mod back", 1, true) ~= nil)
end

-- (i) a dedicated server has no dialog: the notice goes to the log
do
  g_i18n = { getText = function(_, k) return k end }
  g_dedicatedServer = {}
  local c = refused({ wheat = 1, zinc = 2, mango = 3 })
  present(c)
  T.eq("i1 no dialog on a dedicated server", #shown, 0)
  T.eq("i2 the menu is still torn down", quits, 1)
  T.ok("i3 the log names the types", loggedHas("MANGO, ZINC"))
  g_dedicatedServer = nil
end
