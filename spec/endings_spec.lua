local fs = require("rocks.fs")
local lfs = require("lfs")
local patch = require("rocks.patch")
local t = require("spec.support")

describe("exact output", function()
   before_each(t.setup)
   after_each(t.teardown)

   local marker = "\\ No newline at end of file\n"
   local first = "@@ -1 +1 @@\n-old\n+new\n"

   local function check(input, body, expected)
      t.write("file", input)
      assert(t.apply(t.diff("file", body)))
      assert.same(expected, t.read("file"))
   end

   it("retains CRLF from the start of the file", function()
      check("old\r\ntail\r\n", first, "new\r\ntail\r\n")
   end)

   it("retains LF for a CRLF patch and CR for a CR file", function()
      check("old\n", first:gsub("\n", "\r\n"), "new\n")
      check("old\rtail\r", first, "new\rtail\r")
   end)

   it("copies mixed context lines byte for byte", function()
      check("A\r\nold\nB\r", "@@ -1,3 +1,3 @@\n A\n-old\n+new\n B\n", "A\r\nnew\nB\r")
   end)

   it("supports missing final newlines on either or both sides", function()
      local old = "@@ -1 +1 @@\n-old\n" .. marker
      check("old", old .. "+new\n" .. marker, "new")
      check("old", old .. "+new\n", "new\n")
      check("old\n", first .. marker, "new")
   end)

   it("keeps an unterminated context line intact", function()
      check("old\ntail", "@@ -1,2 +1,2 @@\n-old\n+new\n tail\n" .. marker, "new\ntail")
   end)

   it("honors the end marker for new files", function()
      assert(t.apply("--- /dev/null\n+++ b/file\n@@ -0,0 +1 @@\n+new\n" .. marker, true))
      assert.same("new", t.read("file"))
   end)

   it("requires an exact source terminator when deleting", function()
      t.write("file", "old")
      local delta = "--- a/file\n+++ /dev/null\n@@ -1 +0,0 @@\n-old\n"
      assert.is_false(t.apply(delta, true))
      assert.same("old", t.read("file"))
      assert(t.apply(delta .. marker, true))
      assert.is_nil(lfs.attributes("file"))
   end)

   it("rejects a marker before the end of a file", function()
      t.write("file", "old\ntail\n")
      assert.is_false(t.apply(t.diff("file", first .. marker)))
      assert.same("old\ntail\n", t.read("file"))
      local _, valid = patch.read_patch("bad.diff",
         t.diff("file", first .. marker .. "@@ -2 +2 @@\n-tail\n+next\n"))
      assert.is_false(valid)
   end)

   it("keeps the original if permission copying fails", function()
      local copy = fs.copy_permissions
      finally(function() fs.copy_permissions = copy end)
      t.write("file", "old\n")
      fs.copy_permissions = function() return nil, "permission error" end
      local ok, err = t.apply(t.diff("file", first))
      assert.is_false(ok)
      assert.matches("permission error", err)
      assert.same("old\n", t.read("file"))
      t.assert_clean()
   end)

   it("preserves exact executable and private modes #unix", function()
      local posix = require("posix")
      for _, mode in ipairs({ "rwxr-x--x", "rw-------" }) do
         t.write("file", "old\n")
         assert(posix.chmod("file", mode))
         assert(t.apply(t.diff("file", first)))
         assert.same(mode, lfs.attributes("file", "permissions"))
      end
   end)
end)
