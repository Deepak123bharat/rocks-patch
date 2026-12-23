-- Run with plain Lua after installing the package, outside the test runner.
local patch = require("rocks.patch")
local lfs = require("lfs")
local previous = assert(lfs.currentdir())
local dir = os.tmpname()
if package.config:sub(1, 1) == "\\" then
   if not dir:find(":") then dir = os.getenv("TEMP") .. dir end
else
   assert(os.remove(dir))
end
assert(lfs.mkdir(dir))
assert(lfs.chdir(dir))

local function check()
   local fp = assert(io.open("example.txt", "wb"))
   assert(fp:write("before\n"))
   assert(fp:close())
   local diff = "--- a/example.txt\n+++ b/example.txt\n@@ -1 +1 @@\n-before\n+after\n"
   local parsed, valid, err = patch.read_patch("example.diff", diff)
   assert(valid, err)
   assert(patch.apply_patch(parsed, 1))
   local input = assert(io.open("example.txt", "rb"))
   local output = assert(input:read("*a"))
   assert(input:close())
   assert(output == "after\n")
   assert(not patch.apply_patch(parsed, 1))
end

local ok, err = pcall(check)
os.remove("example.txt")
assert(lfs.chdir(previous))
assert(lfs.rmdir(dir))
assert(ok, err)
