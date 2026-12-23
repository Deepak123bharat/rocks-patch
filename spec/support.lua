local fs = require("rocks.fs")
local lfs = require("lfs")
local patch = require("rocks.patch")

local support = {}
local previous, dir

function support.setup()
   if not fs.current_dir then
      fs.init(package.config:sub(1, 1) == "\\" and { "win32" } or { "unix" })
   end
   previous = assert(lfs.currentdir())
   local path = os.tmpname()
   if package.config:sub(1, 1) == "\\" then
      if not path:find(":") then path = os.getenv("TEMP") .. path end
   else
      os.remove(path)
   end
   assert(lfs.mkdir(path))
   dir = path
   assert(lfs.chdir(dir))
end

function support.teardown()
   assert(lfs.chdir(previous))
   if dir then assert(fs.remove_dir(dir)) end
   dir = nil
end

function support.write(path, data)
   local handle = assert(io.open(path, "wb"))
   assert(handle:write(data))
   assert(handle:close())
end

function support.read(path)
   local handle = assert(io.open(path, "rb"))
   local data = assert(handle:read("*a"))
   assert(handle:close())
   return data
end

function support.diff(name, body)
   return "--- a/" .. name .. "\n+++ b/" .. name .. "\n" .. body
end

function support.parse(data)
   local parsed, valid, err = patch.read_patch("test.diff", data)
   assert(valid, err or "expected a valid fixture")
   return parsed
end

function support.apply(data, allow_create_delete)
   return patch.apply_patch(support.parse(data), 1, allow_create_delete)
end

function support.assert_clean()
   for entry in lfs.dir(".") do
      assert(not entry:match("^%.rocks%-patch%-"), "staging directory left behind")
   end
end

return support
