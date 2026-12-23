local fs = require("rocks.fs")
local lfs = require("lfs")
local patch = require("rocks.patch")
local t = require("spec.support")

describe("patch paths", function()
   before_each(t.setup)
   after_each(t.teardown)

   local edit = "@@ -1 +1 @@\n-old\n+new\n"
   local function create(path)
      return "--- /dev/null\n+++ b/" .. path .. "\n@@ -0,0 +1 @@\n+new\n"
   end

   it("distinguishes a name with spaces from its first word", function()
      t.write("two", "old\n")
      t.write("two words", "old\n")
      assert(t.apply(t.diff("two words", edit)))
      assert.same("new\n", t.read("two words"))
      assert.same("old\n", t.read("two"))
   end)

   it("separates names from Git tabs and GNU timestamps", function()
      t.write("two words", "old\n")
      assert(t.apply("--- a/two words\t\n+++ b/two words\t\n" .. edit))
      local stamp = " 2026-11-17 12:00:00.000000000 +0000"
      local parsed = t.parse(t.diff("two words" .. stamp, edit))
      assert.same("a/two words", parsed.source[1])
   end)

   it("decodes quoted paths and octal bytes", function()
      t.write("two words", "old\n")
      assert(t.apply('--- "a/two\\040words"\n+++ "b/two words"\n' .. edit))
      assert.same("new\n", t.read("two words"))
      local parsed = t.parse('--- "a/caf\\303\\251\\t\\".txt"\n+++ b/file\n' .. edit)
      assert.same('a/caf\195\169\t".txt', parsed.source[1])
   end)

   it("refuses invalid quoting and NULs", function()
      for _, name in ipairs({ '"a/unclosed', '"a/x\\q"', '"a/x\\400"', '"a/x"trailing', '"a/\\000"', "a/\0" }) do
         local _, ok = patch.read_patch("invalid", "--- " .. name .. "\n+++ b/file\n" .. edit)
         assert.is_false(ok)
      end
   end)

   it("validates strip counts and relative paths", function()
      local parsed = t.parse(t.diff("file", edit))
      t.write("file", "old\n")
      for _, strip in ipairs({ 2, -1, 1.5, "1" }) do
         assert.is_false(patch.apply_patch(parsed, strip))
      end
      for _, path in ipairs({ "../file", "dir/../file", "/file", "C:/file", "dir/" }) do
         local delta = "--- " .. path .. "\n+++ file\n" .. edit
         assert.is_false(patch.apply_patch(t.parse(delta)))
      end
      assert.same("old\n", t.read("file"))
      assert(t.apply(t.diff("./file", edit)))
   end)

   it("creates shared missing directories for new files", function()
      assert(t.apply(create("dir/sub/one") .. create("dir/sub/two"), true))
      assert.same("new\n", t.read("dir/sub/one"))
      assert.same("new\n", t.read("dir/sub/two"))
   end)

   it("removes only newly created directories on failure", function()
      local replace = fs.replace_file
      finally(function() fs.replace_file = replace end)
      assert(lfs.mkdir("parent"))
      t.write("file", "old\n")
      fs.replace_file = function() return nil, "cannot publish" end
      assert.is_false(t.apply(create("parent/a/b/file") .. t.diff("file", edit), true))
      assert.same("directory", lfs.attributes("parent", "mode"))
      assert.is_nil(lfs.attributes("parent/a"))
      assert.same("old\n", t.read("file"))
   end)

   it("refuses a regular file as a parent", function()
      t.write("file", "old\n")
      assert.is_false(t.apply(create("file/nested"), true))
      assert.same("old\n", t.read("file"))
   end)

   it("refuses linked parent directories #unix", function()
      assert(lfs.mkdir("existing"))
      assert(lfs.link("existing", "alias", true))
      t.write("existing/file", "old\n")
      assert.is_false(t.apply(t.diff("alias/file", edit)))
      assert.is_false(t.apply(create("alias/another"), true))
      assert.same("old\n", t.read("existing/file"))
      assert.is_nil(lfs.attributes("existing/another"))
   end)
end)
