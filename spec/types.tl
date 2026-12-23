-- Type-check against the installed declaration, not the source tree.
local patch = require("rocks.patch")

local parsed, valid, parse_error = patch.read_patch("example.diff", "--- a/f\n+++ b/f\n@@ -1 +1 @@\n-x\n+y\n")
assert(valid, parse_error)
local first: patch.Hunk = parsed.hunks[1][1]
local operation: patch.Operation = parsed.operation[1]
assert(first.linessrc == 1 and operation == "edit")
assert(not parsed.epoch[1] and parsed.hunkends[1].lf == 2)

local function apply(filename: string): boolean, string
   local files, ok, err = patch.read_patch(filename)
   if not ok then return false, err end
   return patch.apply_patch(files)
end

local ok, message = patch.apply_patch(parsed, 1, false)
assert(ok, message)
assert(apply("example.diff"))
