-- How many more top-level locals Stakeout.lua's main chunk can take before
-- Lua 5.1 refuses it ("main function has more than 200 local variables",
-- hit in #99). Compiles the file in memory only, never runs it (#123):
-- prefixes N distinct `local` declarations, which stay active across the
-- whole chunk, and finds the largest N that still compiles.
--
--   "C:\Program Files (x86)\Lua\5.1\lua.exe" Tools/local-headroom.lua [file]
--
-- WoW runs Lua 5.1, so use the same interpreter as tests/run.ps1.
local path = arg and arg[1] or "Stakeout.lua"
local f = assert(io.open(path, "rb"))
local source = f:read("*a")
f:close()

local function compiles(n)
    local prefix = {}
    for i = 1, n do prefix[i] = "local __headroom" .. i .. ";" end
    return loadstring(table.concat(prefix) .. source, "=" .. path)
end

local ok, err = compiles(0)
if not ok then
    print(path .. " doesn't compile as it is: " .. tostring(err))
    os.exit(1)
end
local n = 0
while compiles(n + 1) do n = n + 1 end
local _, limit = compiles(n + 1)
print(("%s: room for %d more top-level local%s (the next one: %s)"):format(path, n, n == 1 and "" or "s",
    tostring(limit)))
