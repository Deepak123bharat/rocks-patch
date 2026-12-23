local lfs = require("lfs")
local patch = require("rocks.patch")
local t = require("spec.support")

describe("empty files and empty ranges", function()
   before_each(t.setup)
   after_each(t.teardown)

   local header = "diff --git a/empty file b/empty file\n"
   local add = header .. "new file mode 100644\nindex 0000000..e69de29\n"
   local remove = header .. "deleted file mode 100644\nindex e69de29..0000000\n"

   it("fills an existing empty file without enabling creation", function()
      t.write("file", "")
      assert(t.apply(t.diff("file", "@@ -0,0 +1 @@\n+one\n")))
      assert.same("one\n", t.read("file"))
   end)

   it("inserts at the beginning, middle and end without context", function()
      t.write("file", "two\nfour\n")
      assert(t.apply(t.diff("file", "@@ -0,0 +1 @@\n+one\n@@ -1,0 +3 @@\n+three\n@@ -2,0 +5 @@\n+five\n")))
      assert.same("one\ntwo\nthree\nfour\nfive\n", t.read("file"))
   end)

   it("rejects an out of bounds insertion", function()
      t.write("file", "")
      assert.is_false(t.apply(t.diff("file", "@@ -4,0 +5 @@\n+bad\n")))
      assert.same("", t.read("file"))
   end)

   it("distinguishes a real epoch timestamp from a missing target", function()
      t.write("file", "old\n")
      assert(t.apply("--- a/file\t1970-01-01 00:00:00 +0000\n+++ b/file\n@@ -1 +0,0 @@\n-old\n", true))
      assert.same("", t.read("file"))
   end)

   it("adds and deletes an empty Git file only with explicit permission", function()
      assert.is_false(t.apply(add))
      assert(t.apply(add, true))
      assert.same("", t.read("empty file"))
      assert.is_false(t.apply(add, true))
      assert.is_false(t.apply(remove))
      assert(t.apply(remove, true))
      assert.is_nil(lfs.attributes("empty file"))
   end)

   it("does not delete a non-empty file or replace an existing file", function()
      t.write("empty file", "local\n")
      assert.is_false(t.apply(remove, true))
      assert.is_false(t.apply(add, true))
      assert.same("local\n", t.read("empty file"))
   end)

   it("understands quoted Git names and the SHA-256 empty blob", function()
      local quoted = 'diff --git "a/two\\040words" "b/two\\040words"\n'
      assert(t.apply(quoted .. "new file mode 100644\nindex 0000000..473a0f4\n", true))
      assert.same("", t.read("two words"))
   end)

   it("rejects incomplete metadata, non-regular modes and mismatched paths", function()
      for _, delta in ipairs({
         header .. "new file mode 100644\nindex 0000000..7cfab5b\n",
         (add:gsub("100644", "120000")),
         (add:gsub("b/empty file", "b/other file")),
      }) do
         local _, valid = patch.read_patch("invalid", delta)
         assert.is_false(valid)
      end
   end)

   it("creates a new executable script with the Git file mode #unix", function()
      local delta = "diff --git a/script b/script\nnew file mode 100755\nindex 0000000..7cfab5b\n"
         .. "--- /dev/null\n+++ b/script\n@@ -0,0 +1 @@\n+yes\n"
      assert(t.apply(delta, true))
      assert.same("x", lfs.attributes("script", "permissions"):sub(3, 3))
   end)
end)
