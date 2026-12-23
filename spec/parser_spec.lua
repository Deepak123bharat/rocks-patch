local patch = require("rocks.patch")
local t = require("spec.support")

describe("unified diff validation", function()
   local header = "--- a/file\n+++ b/file\n"
   local edit = "@@ -1 +1 @@\n-old\n+new\n"
   local cases = {
      { "empty patch", "" },
      { "missing target", "--- a/file\n" },
      { "orphan target", "+++ b/file\n" .. edit },
      { "two sources", "--- a/a\n" .. header .. edit },
      { "missing hunks", header },
      { "incomplete header", header .. "@@ -1 +1\n-old\n+new\n" },
      { "invalid count", header .. "@@ -1, +1 @@\n-old\n+new\n" },
      { "zero-length change", header .. "@@ -0,0 +0,0 @@\n" },
      { "invalid line zero", header .. "@@ -0 +1 @@\n-old\n+new\n" },
      { "extra removals", header .. "@@ -1 +1 @@\n-old\n-other\n+new\n" },
      { "extra additions", header .. edit .. "+extra\n" },
      { "truncated hunk", header .. "@@ -1,2 +1,2 @@\n-old\n+new\n" },
      { "malformed context", header .. "@@ -1 +1 @@\n? invalid\n" },
      { "overlap", header .. edit .. edit },
      { "inconsistent positions", header .. "@@ -1 +2 @@\n-old\n+new\n" },
      { "unexpected marker", header .. edit .. "\\ unknown\n" },
      { "metadata-only change", "diff --git a/a b/b\nrename from a\nrename to b\n" },
      { "binary payload", "diff --git a/a b/a\nGIT binary patch\n" },
   }

   for _, test in ipairs(cases) do
      it("rejects " .. test[1] .. " with a line number", function()
         local parsed, valid, err = patch.read_patch("bad.diff", test[2])
         assert.is_false(valid)
         assert.is_false(parsed.valid)
         assert.matches("^bad%.diff:%d+: ", err)
         assert.is_false(patch.apply_patch(parsed, 1))
      end)
   end

   it("does not apply a valid prefix after a malformed second file", function()
      t.setup()
      finally(t.teardown)
      t.write("file", "old\n")
      local parsed, valid = patch.read_patch("bad.diff", header .. edit .. "--- a/other\n")
      assert.is_false(valid)
      assert.is_false(patch.apply_patch(parsed, 1))
      assert.same("old\n", t.read("file"))
   end)

   it("reports a missing patch file without throwing", function()
      local _, valid, err = patch.read_patch("missing-directory/missing.diff")
      assert.is_false(valid)
      assert.is_string(err)
   end)

   it("accepts a multi-file Git patch with hunk descriptions", function()
      local parsed = t.parse("diff --git a/file b/file\nindex 123..456 100644\n"
         .. header .. "@@ -1 +1 @@ example\n-old\n+new\n"
         .. "diff --git a/other b/other\n" .. t.diff("other", edit))
      assert.same({ "a/file", "a/other" }, parsed.source)
      assert.same({ "b/file", "b/other" }, parsed.target)
      assert.same(1, #parsed.hunks[2])
      assert.same(2, parsed.hunkends[2].lf)
   end)

   it("handles a line crossing the old read buffer boundary", function()
      local data = string.rep("text", 20000)
      local parsed = t.parse(header .. "@@ -1 +1 @@\n-old\n+" .. data .. "\n")
      assert.same("+" .. data .. "\n", parsed.hunks[1][1].text[2])
   end)
end)
