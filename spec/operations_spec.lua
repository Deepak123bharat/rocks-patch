local lfs = require("lfs")
local t = require("spec.support")

describe("patch file operations", function()
   before_each(t.setup)
   after_each(t.teardown)

   local create = "--- /dev/null\n+++ b/file\n@@ -0,0 +1,2 @@\n+first\n+second\n"
   local delete = "--- a/file\n+++ /dev/null\n@@ -1,2 +0,0 @@\n-first\n-second\n"
   local epoch = "\t1970-01-01 00:00:00 +0000"

   it("creates a missing file with exactly the added lines", function()
      assert(t.apply(create, true))
      assert.same("first\nsecond\n", t.read("file"))
   end)

   it("never overwrites an existing file on creation", function()
      t.write("file", "local\n")
      assert.is_false(t.apply(create, true))
      assert.same("local\n", t.read("file"))
   end)

   it("keeps a target created after the initial existence check", function()
      local open = io.open
      finally(function() io.open = open end)
      io.open = function(path, mode)
         if mode == "wb" then
            io.open = open
            t.write("file", "arrived during staging")
         end
         return open(path, mode)
      end
      assert.is_false(t.apply(create, true))
      assert.same("arrived during staging", t.read("file"))
      t.assert_clean()
   end)

   it("removes the file for a matching Git deletion", function()
      t.write("file", "first\nsecond\n")
      assert(t.apply(delete, true))
      assert.is_nil(lfs.attributes("file"))
   end)

   it("requires an exact deletion including the final line and length", function()
      for _, bytes in ipairs({ "first\nlocal\n", "first\n", "first\nsecond\nextra\n" }) do
         t.write("file", bytes)
         assert.is_false(t.apply(delete, true))
         assert.same(bytes, t.read("file"))
      end
   end)

   it("validates epoch-based deletes before removing anything", function()
      local delta = "--- a/file\n+++ b/file" .. epoch .. "\n@@ -1 +0,0 @@\n-old\n"
      t.write("file", "local\n")
      assert.is_false(t.apply(delta, true))
      assert.same("local\n", t.read("file"))
      t.write("file", "old\n")
      assert(t.apply(delta, true))
      assert.is_nil(lfs.attributes("file"))
   end)

   it("accepts a zero-source epoch creation only for a missing file", function()
      local delta = "--- a/file" .. epoch .. "\n+++ b/file\n@@ -0,0 +1 @@\n+new\n"
      assert(t.apply(delta, true))
      assert.is_false(t.apply(delta, true))
      assert.same("new\n", t.read("file"))
   end)

   it("requires explicit permission to create and remove files", function()
      assert.is_false(t.apply(create))
      assert.is_nil(lfs.attributes("file"))
      t.write("file", "first\nsecond\n")
      assert.is_false(t.apply(delete, false))
      assert.same("first\nsecond\n", t.read("file"))
   end)

   it("keeps an ordinary file whose final line was removed", function()
      t.write("file", "old\n")
      assert(t.apply(t.diff("file", "@@ -1 +0,0 @@\n-old\n"), true))
      assert.same("", t.read("file"))
   end)

   it("refuses a creation that tries to remove input lines", function()
      local delta = "--- /dev/null\n+++ b/file\n@@ -1 +1 @@\n-old\n+new\n"
      assert.is_false(t.apply(delta, true))
      assert.is_nil(lfs.attributes("file"))
   end)

   it("refuses to replace a directory", function()
      assert(lfs.mkdir("file"))
      assert.is_false(t.apply(create, true))
      assert.same("directory", lfs.attributes("file", "mode"))
   end)
end)
