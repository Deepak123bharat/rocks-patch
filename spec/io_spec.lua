local fs = require("rocks.fs")
local lfs = require("lfs")
local t = require("spec.support")

describe("checked patch I/O", function()
   local edit = t.diff("file", "@@ -1 +1 @@\n-old\n+new\n")
   local real_open, real_replace = io.open, fs.replace_file

   before_each(function()
      t.setup()
      real_replace = fs.replace_file
      t.write("file", "old\n")
   end)

   after_each(function()
      io.open, fs.replace_file = real_open, real_replace
      t.teardown()
   end)

   local function fail_io(operation)
      io.open = function(path, mode)
         if operation == "read" and mode == "rb" then
            return {
               read = function() return nil, "read failed" end,
               close = function() return true end,
            }
         end
         if mode ~= "wb" then return real_open(path, mode) end
         if operation == "open" then return nil, "open failed" end

         local handle = assert(real_open(path, mode))
         return {
            write = function(_, bytes)
               if operation == "write" then return nil, "write failed" end
               return handle:write(bytes)
            end,
            flush = function()
               if operation == "flush" then return nil, "flush failed" end
               return handle:flush()
            end,
            close = function()
               assert(handle:close())
               if operation == "close" then return nil, "close failed" end
               return true
            end,
         }
      end
   end

   for _, operation in ipairs({ "read", "open", "write", "flush", "close", "replace" }) do
      it("keeps the original if " .. operation .. " fails", function()
         if operation == "replace" then
            fs.replace_file = function() return nil, "replace failed" end
         else
            fail_io(operation)
         end
         local ok, err = t.apply(edit)
         io.open = real_open
         assert.is_false(ok)
         assert.matches(operation .. " failed", err, 1, true)
         assert.same("old\n", t.read("file"))
         assert.is_nil(lfs.attributes("file.orig"))
         t.assert_clean()
      end)
   end

   it("leaves no partial file if creation fails", function()
      fail_io("write")
      local ok, err = t.apply("--- /dev/null\n+++ b/created\n@@ -0,0 +1 @@\n+data\n", true)
      assert.is_false(ok)
      assert.matches("write failed", err, 1, true)
      assert.is_nil(lfs.attributes("created"))
      t.assert_clean()
   end)

   it("preserves unrelated backups", function()
      t.write("file.orig", "keep me")
      assert.is_false(t.apply(edit))
      assert.same("old\n", t.read("file"))
      assert.same("keep me", t.read("file.orig"))
   end)

   it("installs the complete output after a successful close", function()
      assert(t.apply(edit))
      assert.same("new\n", t.read("file"))
      assert.is_nil(lfs.attributes("file.orig"))
      t.assert_clean()
   end)
end)
