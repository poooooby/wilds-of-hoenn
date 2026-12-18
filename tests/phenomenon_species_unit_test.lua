-- Run: lua tests/phenomenon_species_unit_test.lua
-- The phenomenon Pokemon lists (lib/phenomenon_species.lua): national dex 1-1025, each once
-- per list, valid tiers / levels, Gen 1-3 entries in every list (the fallback without
-- National Dex species), no legendary / mythical / Ultra Beast / Paradox Pokemon.
package.path = "./?.lua;./?/init.lua;" .. package.path

local failures = 0
local function check(cond, msg)
  if not cond then
    failures = failures + 1
    io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
  else
    print("ok  " .. tostring(msg))
  end
end

local Species = assert(loadfile("lib/phenomenon_species.lua"))({})

-- legendaries, mythicals, Ultra Beasts, Paradox Pokemon (never in a phenomenon)
local special = {}
local function mark(a, b) for d = a, b or a do special[d] = true end end
mark(144, 146) mark(150, 151) mark(243, 245) mark(249, 251) mark(377, 386)
mark(480, 494) mark(638, 649) mark(716, 721) mark(772, 773) mark(785, 809)
mark(888, 898) mark(905) mark(984, 995) mark(1001, 1010) mark(1014, 1017) mark(1020, 1025)

for _, kind in ipairs({ "grass", "dust", "water", "shadow" }) do
  local list = Species[kind]
  check(type(list) == "table" and #list > 0, kind .. ": a list")
  local seen, ok, gen3, specialFree = {}, true, 0, true
  for _, e in ipairs(list) do
    local dex, tier, lv = e[1], e[2], e[3]
    if type(dex) ~= "number" or dex < 1 or dex > 1025 or seen[dex] then ok = false end
    if tier ~= "c" and tier ~= "u" and tier ~= "r" then ok = false end
    if lv ~= nil and (type(lv) ~= "number" or lv < 1 or lv > 100) then ok = false end
    if special[dex] then specialFree = false end
    seen[dex] = true
    if dex <= 386 then gen3 = gen3 + 1 end
  end
  check(ok, kind .. ": dex 1-1025, each once, valid tier / level")
  check(specialFree, kind .. ": no legendary / mythical")
  check(gen3 >= 8, kind .. ": Gen 1-3 entries without National Dex species (" .. gen3 .. ")")
end

if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("phenomenon_species_unit_test: all passed")
