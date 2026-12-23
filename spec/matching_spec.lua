local patch = require("rocks.patch")
local t = require("spec.support")

describe("patch matching", function()
   before_each(t.setup)
   after_each(t.teardown)

   local function edit(body)
      return t.diff("file", body)
   end

   local function reject(original, body)
      t.write("file", original)
      local ok, err = t.apply(edit(body))
      assert.is_false(ok)
      assert.is_string(err)
      assert.same(original, t.read("file"))
      t.assert_clean()
   end

   it("compares the last removed line even when all context matches", function()
      reject("a\nb\nlocal\n", "@@ -1,3 +1,3 @@\n a\n b\n-old\n+new\n")
   end)

   it("checks a single removed line", function()
      reject("other\n", "@@ -1 +1 @@\n-old\n+new\n")
   end)

   it("requires trailing context to match", function()
      reject("a\nold\nlocal\n", "@@ -1,3 +1,3 @@\n a\n-old\n+new\n expected\n")
   end)

   it("rejects a stale later hunk before editing the first", function()
      reject("a\nb\nlocal\n", "@@ -1 +1 @@\n-a\n+A\n@@ -3 +3 @@\n-c\n+C\n")
   end)

   it("refuses to guess between two offset matches", function()
      reject("old\nx\nold\n", "@@ -2 +2 @@\n-old\n+new\n")
   end)

   it("never reuses a consumed source line", function()
      reject("old\nother\n", "@@ -1 +1 @@\n-old\n+one\n@@ -2 +2 @@\n-old\n+two\n")
   end)

   it("prefers the stated position when its full source matches", function()
      t.write("file", "old\nold\n")
      assert(t.apply(edit("@@ -2 +2 @@\n-old\n+new\n")))
      assert.same("old\nnew\n", t.read("file"))
   end)

   it("matches a unique offset through the final line without changing the patch", function()
      local parsed = t.parse(edit("@@ -1 +1 @@\n-old\n+new\n"))
      t.write("file", "pre\nold\n")
      assert(patch.apply_patch(parsed, 1))
      assert.same("pre\nnew\n", t.read("file"))
      assert.same(1, parsed.hunks[1][1].startsrc)
      assert.same(1, parsed.hunks[1][1].starttgt)
      assert.same({ "-old\n", "+new\n" }, parsed.hunks[1][1].text)
      t.write("file", "old\n")
      assert(patch.apply_patch(parsed, 1))
      assert.same("new\n", t.read("file"))
   end)
end)
