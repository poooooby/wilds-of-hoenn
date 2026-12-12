-- The one translation shim every module uses (lib/i18n.lua's t / tc / list), so a module
-- writes
--
--   local T = V.require("tr")
--   local tr, trc = T.t, T.tc
--
-- When lib/i18n.lua cannot be loaded (a bare unit test whose require only knows a few
-- modules), every call answers the English, filled with its arguments.
local V = ...

local I18n
if type(V) == "table" and V.require then
  local okI, mod = pcall(V.require, "i18n")
  if okI and type(mod) == "table" then I18n = mod end
end

local T = { I18n = I18n }

--- The text for `english` in the Language option's language, filled with the arguments.
function T.t(english, ...)
  if I18n then return I18n.t(english, ...) end
  if select("#", ...) > 0 then return string.format(english, ...) end
  return english
end

--- The same with a context ("party", "menu" ...): "<context>|<english>" looked up first.
function T.tc(context, english, ...)
  if I18n then return I18n.tc(context, english, ...) end
  if select("#", ...) > 0 then return string.format(english, ...) end
  return english
end

--- A language's own version of a list of lines ("list:<key>"), else `list`.
function T.list(key, list)
  if I18n then return I18n.list(key, list) end
  return list
end

return T
