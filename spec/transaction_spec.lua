local fs = require("rocks.fs")
local lfs = require("lfs")
local t = require("spec.support")

describe("multi-file patches", function()
   local function edit(name)
      return t.diff(name, "@@ -1 +1 @@\n-old\n+new\n")
   end
   local create = "--- /dev/null\n+++ b/added\n@@ -0,0 +1 @@\n+created\n"
   local delete = "--- a/removed\n+++ /dev/null\n@@ -1 +0,0 @@\n-old\n"
   local open, replace

   before_each(function()
      t.setup()
      open, replace = io.open, fs.replace_file
      t.write("first", "old\n")
      t.write("second", "old\n")
   end)

   after_each(function()
      io.open, fs.replace_file = open, replace
      t.teardown()
   end)

   local function unchanged()
      assert.same("old\n", t.read("first"))
      assert.same("old\n", t.read("second"))
      t.assert_clean()
   end

   it("commits both valid changes", function()
      assert(t.apply(edit("first") .. edit("second")))
      assert.same("new\n", t.read("first"))
      assert.same("new\n", t.read("second"))
      t.assert_clean()
   end)

   it("does not stage any files when the last input is missing", function()
      io.open = function(path, mode)
         assert.is_not.equal("wb", mode)
         return open(path, mode)
      end
      assert.is_false(t.apply(edit("first") .. edit("missing")))
      unchanged()
   end)

   it("does not skip a failure to apply later files", function()
      assert.is_false(t.apply(edit("missing") .. edit("second")))
      unchanged()
   end)

   it("rejects two sections targeting the same path", function()
      assert.is_false(t.apply(edit("first") .. edit("first")))
      unchanged()
   end)

   it("cleans temporary files when staging the second output fails", function()
      local writes = 0
      io.open = function(path, mode)
         if mode == "wb" then
            writes = writes + 1
            if writes == 2 then return nil, "staging failed" end
         end
         return open(path, mode)
      end
      local ok, err = t.apply(edit("first") .. edit("second"))
      assert.is_false(ok)
      assert.matches("staging failed", err)
      unchanged()
   end)

   it("rolls back edits, creates and deletes on a later commit failure", function()
      t.write("removed", "old\n")
      fs.replace_file = function(path, staged)
         if path == "second" then return nil, "replacement failed" end
         return replace(path, staged)
      end
      local ok, err = t.apply(edit("first") .. create .. delete .. edit("second"), true)
      assert.is_false(ok)
      assert.matches("replacement failed", err)
      assert.is_nil(lfs.attributes("added"))
      assert.same("old\n", t.read("removed"))
      unchanged()
   end)

   it("retains and identifies a recovery copy if rollback itself fails", function()
      fs.replace_file = function(path, staged)
         if path == "second" or staged:match("/original$") then return nil, "unavailable" end
         return replace(path, staged)
      end
      local ok, err = t.apply(edit("first") .. edit("second"))
      assert.is_false(ok)
      local recovery = assert(err:match("original kept at ([^)]+)"))
      assert.same("old\n", t.read(recovery))
      assert.same("old\n", t.read("second"))
   end)

   it("keeps a source edit made while another output is being staged", function()
      io.open = function(path, mode)
         if mode == "wb" then
            io.open = open
            t.write("second", "local\n")
         end
         return open(path, mode)
      end
      assert.is_false(t.apply(edit("first") .. edit("second")))
      assert.same("old\n", t.read("first"))
      assert.same("local\n", t.read("second"))
      t.assert_clean()
   end)
end)
