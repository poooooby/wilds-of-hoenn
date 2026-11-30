-- Run: lua tests/sprite_atlas_unit_test.lua
-- Covers install()/has()/lookup against a fake index -- no love context,
-- so image()'s actual shard-decode/slice is exercised in game only (see
-- docs/MANUAL_TEST.md). tools/validate_sprite_atlases.py is the one that
-- proves a REAL generated atlas round-trips pixel-exact.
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
local function eq(a, b, msg)
  check(a == b, string.format("%s (got %s expected %s)", msg, tostring(a), tostring(b)))
end

local modules = {}
local V = { path = "." }
function V.require(name)
  if modules[name] ~= nil then return modules[name] end
  local chunk = assert(loadfile("lib/" .. name .. ".lua"))
  local value = chunk(V)
  modules[name] = value
  return value
end

local SpriteAtlas = V.require("sprite_atlas")

local files = {}
local function setFile(rel, data) files[rel] = data end
local mod = {
  read = function(_, rel)
    local data = files[rel]
    if data == nil then return nil end
    return data
  end,
}

-- ------- no index at all: a normal, silent "not installed"
local ok1, why1 = SpriteAtlas.install(mod)
check(ok1 == false, "install() false with no index file")
check(type(why1) == "string", "install() gives a reason")
check(not SpriteAtlas.installed(), "installed() false with no index")

-- ------- malformed index (bad JSON)
setFile(SpriteAtlas.ROOT_INDEX, "{not valid json")
local ok2 = SpriteAtlas.install(mod)
check(ok2 == false, "install() false on malformed JSON")

-- ------- wrong version / shape
local function encode(t)
  -- Minimal, test-only JSON encoder (lib/json_decode.lua only decodes) --
  -- just enough for the small, known-shape tables this test builds.
  if type(t) == "table" then
    local isArray = (#t > 0) or next(t) == nil
    local parts = {}
    if isArray then
      for _, v in ipairs(t) do parts[#parts + 1] = encode(v) end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    for k, v in pairs(t) do
      parts[#parts + 1] = string.format("%q", k) .. ":" .. encode(v)
    end
    return "{" .. table.concat(parts, ",") .. "}"
  elseif type(t) == "string" then
    return string.format("%q", t)
  else
    return tostring(t)
  end
end

setFile(SpriteAtlas.ROOT_INDEX, encode({ version = 2, families = {} }))
local ok3, why3 = SpriteAtlas.install(mod)
check(ok3 == false, "install() false on an unsupported version")
check(why3:find("version", 1, true) ~= nil, "reason mentions the version mismatch")

setFile(SpriteAtlas.ROOT_INDEX, encode({ version = 1, families = {} }))
local ok4 = SpriteAtlas.install(mod)
check(ok4 == false, "install() false on an empty families table")

-- ------- a real-shaped minimal index: one family, one shard, two sprites
setFile(SpriteAtlas.ROOT_INDEX, encode({
  version = 1,
  families = {
    hgss18 = {
      index = "assets/atlas/hgss18.json",
      dirs = { "assets/wilds_generated/true_size18/hgss" },
    },
  },
}))
files["assets/atlas/hgss18.json"] = encode({
  version = 1, family = "hgss18",
  shards = { { file = "assets/atlas/hgss18_0.png", w = 16, h = 32 } },
  dirs = {
    ["assets/wilds_generated/true_size18/hgss"] = {
      ["001-normal.png"] = { 0, 0, 0, 16, 16 },
      ["001-shiny.png"] = { 0, 0, 16, 16, 16 },
    },
  },
})

local ok5, why5 = SpriteAtlas.install(mod)
check(ok5 == true, "install() succeeds on a real-shaped index (" .. tostring(why5) .. ")")
check(SpriteAtlas.installed(), "installed() true after a successful install")

check(SpriteAtlas.has("assets/wilds_generated/true_size18/hgss/001-normal.png"),
  "has() true for an indexed sprite")
check(SpriteAtlas.has("assets/wilds_generated/true_size18/hgss/001-shiny.png"),
  "has() true for the shiny variant too")
check(not SpriteAtlas.has("assets/wilds_generated/true_size18/hgss/999-normal.png"),
  "has() false for a sprite not in the index")

-- ------- the release layout: the atlas is the only copy (no sprite folders on disk)
check(not SpriteAtlas.only(), "a mod without mod:info: not known to be atlas-only (files first)")
do
  local folders = { ["assets/wilds_generated/true_size18/hgss"] = true }
  local withInfo = setmetatable({ info = function(_, rel) if folders[rel] then return { type = "directory" } end end },
    { __index = mod })
  SpriteAtlas.install(withInfo)
  check(not SpriteAtlas.only(), "a dev checkout (its sprite folders are there): files first")
  folders = {}
  SpriteAtlas.install(withInfo)
  check(SpriteAtlas.only(), "a release ZIP (no sprite folders): the atlas first")
  check(SpriteAtlas.preload() == 1, "preload() reads every family's index now")
  SpriteAtlas.install(mod)
end
check(not SpriteAtlas.has("assets/wilds_generated/true_size18/swimming/700-normal.png"),
  "has() false for a directory this family doesn't claim")
check(not SpriteAtlas.has("not/even/a/path/style/string"), "has() false for garbage input")

-- ------- image(): no love context in the standalone suite, so this must
-- return nil cleanly rather than erroring (see the pcall-boundary comment
-- in lib/sprite_atlas.lua -- indexing a nil `love` global outside a pcall
-- raises, so every love.* touch is guarded first).
local okCall, img = pcall(SpriteAtlas.image, mod,
  "assets/wilds_generated/true_size18/hgss/001-normal.png")
check(okCall, "image() does not throw with no love context (" .. tostring(img) .. ")")
eq(img, nil, "image() returns nil with no love context")

-- image() for a mod that isn't the one install() was called with never
-- leaks another mod's atlas state.
local otherMod = { read = function() return nil end }
eq(SpriteAtlas.image(otherMod, "assets/wilds_generated/true_size18/hgss/001-normal.png"),
  nil, "image() returns nil for an unrelated mod")

-- ------- colour numbers: a number sheet + a palette row -> the exact RGBA bytes
do
  -- decoded greyscale: number in red (green/blue copy it, alpha 255)
  local function px(n) return string.char(n, n, n, 255) end
  local numbers = px(0) .. px(2) .. px(1) .. px(2)
  local normal = "\0\0\0\0" .. "\255\0\0\255" .. "\9\8\7\128" -- 0 transparent, 1 red, 2 half-alpha
  local shiny = "\1\2\3\0" .. "\0\0\255\255" .. "\9\8\7\128"  -- transparent keeps its own RGB
  eq(SpriteAtlas._expand(numbers, 4, normal),
    "\0\0\0\0" .. "\9\8\7\128" .. "\255\0\0\255" .. "\9\8\7\128", "_expand: normal row")
  eq(SpriteAtlas._expand(numbers, 4, shiny),
    "\1\2\3\0" .. "\9\8\7\128" .. "\0\0\255\255" .. "\9\8\7\128", "_expand: shiny row, same numbers")
  eq(SpriteAtlas._expand(px(5), 1, normal), "\0\0\0\0", "_expand: a number past the row is transparent")
end

-- ------- a version 2 (colour number) family index installs and resolves
files["assets/atlas/hgss18.json"] = encode({
  version = 2, family = "hgss18",
  shards = { { file = "assets/atlas/hgss18_0.png", w = 16, h = 16, mode = "index" } },
  palette = { file = "assets/atlas/hgss18_pal.png", w = 3, h = 2 },
  dirs = {
    ["assets/wilds_generated/true_size18/hgss"] = {
      ["002-normal.png"] = { 0, 0, 0, 16, 16, 0 },
      ["002-shiny.png"] = { 0, 0, 0, 16, 16, 1 },
    },
  },
})
SpriteAtlas._reset()
check(SpriteAtlas.install(mod) == true, "install() accepts a colour-number family")
check(SpriteAtlas.has("assets/wilds_generated/true_size18/hgss/002-shiny.png"), "has() for a colour-number sprite")
eq(SpriteAtlas.image(mod, "assets/wilds_generated/true_size18/hgss/002-shiny.png"), nil,
  "image() still nil without love for a colour-number sprite")

-- ------- needsDecode / decodeCount: what a new sheet will cost (one shard decode, once)
do
  files["assets/atlas/hgss18.json"] = encode({
    version = 1, family = "hgss18",
    shards = { { file = "assets/atlas/hgss18_0.png", w = 16, h = 32 },
               { file = "assets/atlas/hgss18_1.png", w = 16, h = 16 } },
    dirs = {
      ["assets/wilds_generated/true_size18/hgss"] = {
        ["001-normal.png"] = { 0, 0, 0, 16, 16 },
        ["001-shiny.png"] = { 0, 0, 16, 16, 16 },
        ["004-normal.png"] = { 1, 0, 0, 16, 16 },
      },
    },
  })
  SpriteAtlas._reset()
  check(SpriteAtlas.install(mod) == true, "install() for the decode test")
  local decoded = {}
  local function fakeData(w, h)
    return { getDimensions = function() return w, h end, paste = function() end,
      getString = function() return string.rep("\0", w * h * 4) end }
  end
  _G.love = {
    image = { newImageData = function(a, b)
      if type(a) == "string" then decoded[#decoded + 1] = a return fakeData(16, 32) end
      return fakeData(a, b)
    end },
    graphics = { newImage = function(data) return { data = data } end },
  }
  local A, B = "assets/wilds_generated/true_size18/hgss/001-normal.png", "assets/wilds_generated/true_size18/hgss/001-shiny.png"
  local C = "assets/wilds_generated/true_size18/hgss/004-normal.png"
  eq(SpriteAtlas.decodeCount(), 0, "decodeCount: nothing decoded yet")
  check(SpriteAtlas.needsDecode(A), "needsDecode: a sheet of an undecoded shard")
  check(not SpriteAtlas.needsDecode("not/in/the/atlas.png"), "needsDecode: false for a sheet the atlas does not hold")
  check(SpriteAtlas.image(mod, A) ~= nil, "image() with a love context")
  eq(SpriteAtlas.decodeCount(), 1, "decodeCount: one shard decoded")
  check(not SpriteAtlas.needsDecode(A), "needsDecode: its Image is kept")
  check(not SpriteAtlas.needsDecode(A, true), "needsDecode: its pixels are kept too (recent sheets)")
  check(not SpriteAtlas.needsDecode(B), "needsDecode: another sheet of the same (decoded) shard")
  check(SpriteAtlas.needsDecode(C), "needsDecode: a sheet of the other shard")
  SpriteAtlas.image(mod, B)
  eq(SpriteAtlas.decodeCount(), 1, "the same shard is not decoded twice")
  SpriteAtlas.sheetData(mod, C)
  eq(SpriteAtlas.decodeCount(), 2, "the other shard: a second decode")
  eq(#decoded, 2, "...two shard files read")
  _G.love = nil
end

print("")
if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("sprite_atlas_unit_test: all passed")
