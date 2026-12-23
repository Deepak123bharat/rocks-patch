local patch = require("rocks.patch")
local t = require("spec.support")

local lao =
[[The Nameless is the origin of Heaven and Earth;
The named is the mother of all things.

Therefore let there always be non-being,
  so we may see their subtlety,
And let there always be being,
  so we may see their outcome.
The two are the same,
But after they are produced,
  they have different names.
They both may be called deep and profound.
Deeper and more profound,
The door of all subtleties!]]

local tzu =
[[The Way that can be told of is not the eternal Way;
The name that can be named is not the eternal name.
The Nameless is the origin of Heaven and Earth;
The Named is the mother of all things.
Therefore let there always be non-being,
  so we may see their subtlety,
And let there always be being,
  so we may see their outcome.
The two are the same,
But after they are produced,
  they have different names.
]]

local valid_patch1 =
[[--- lao	2002-02-21 23:30:39.942229878 -0800
+++ tzu	2002-02-21 23:30:50.442260588 -0800
@@ -1,7 +1,6 @@
-The Way that can be told of is not the eternal Way;
-The name that can be named is not the eternal name.
 The Nameless is the origin of Heaven and Earth;
-The Named is the mother of all things.
+The named is the mother of all things.
+
 Therefore let there always be non-being,
   so we may see their subtlety,
 And let there always be being,
@@ -9,3 +8,6 @@
 The two are the same,
 But after they are produced,
   they have different names.
+They both may be called deep and profound.
+Deeper and more profound,
+The door of all subtleties!]]

local valid_patch2 =
[[--- /dev/null
+++ created.txt
@@ -0,0 +1 @@
+created
]]

local invalid_patch1 =
[[--- lao	2002-02-21 23:30:39.942229878 -0800
+++ tzu	2002-02-21 23:30:50.442260588 -0800
@@ -1,7 +1,6 @@
-The Way that can be told of is not the eternal Way;
-The name that can be named is not the eternal name.
 The Nameless is the origin of Heaven and Earth;
-The Named is the mother of all things.
--- Extra
+The named is the mother of all things.
+
 Therefore let there always be non-being,
   so we may see their subtlety,
 And let there always be being,
--- Extra
@@ -9,3 +8,7 @@
 The two are the same,
 But after they are produced,
   they have different names.
+They both may be called deep and profound.
+Deeper and more profound,
+The door of all subtleties!]]

local invalid_patch2 =
[[--- lao	2002-02-21 23:30:39.942229878 -0800
+++   tzu	2002-02-21 23:30:50.442260588 -0800
@@ -1,7 +1,6 @@
-The Way that can be told of is not the eternal Way;
-The name that can be named is not the eternal name.
 The Nameless is the origin of Heaven and Earth;
-The Named is the mother of all things.
+The named is the mother of all things.
+
 Therefore let there always be non-being,
   so we may see their subtlety,
 And let there always be being,
@@ -9,3 +8,6 @@
 The two are the same,
 But after they are produced,
   they have different names.
+They both may be called deep and profound.
+Deeper and more profound,
? ...
+The door of all subtleties!]]

local invalid_patch3 =
[[---     lao	2002-02-21 23:30:39.942229878 -0800
+++ tzu	2002-02-21 23:30:50.442260588 -0800
@@ -1,7 +1,6 @@
-The Way that can be told of is not the eternal Way;
-The name that can be named is not the eternal name.
 The Nameless is the origin of Heaven and Earth;
-The Named is the mother of all things.
+The named is the mother of all things.
+
 Therefore let there always be non-being,
   so we may see their subtlety,
 And let there always be being,
@@ -9,3 +8,6 @@
 The two are the same,
 But after they are produced,
   they have different names.
+They both may be called deep and profound.
+Deeper and more profound,
? ...
+The door of all subtleties!]]

describe("unified diff examples", function()
   before_each(t.setup)
   after_each(t.teardown)

   it("reads patch files and reports invalid input", function()
      t.write("test.patch", valid_patch1)
      local parsed, valid = patch.read_patch("test.patch")
      assert.is_true(valid)
      assert.is_table(parsed)

      for _, data in ipairs({ invalid_patch1, invalid_patch2, invalid_patch3 }) do
         t.write("test.patch", data)
         local invalid, ok, err = patch.read_patch("test.patch")
         assert.is_false(ok)
         assert.is_table(invalid)
         assert.is_string(err)
      end
   end)

   it("applies a multi-hunk patch read from disk", function()
      t.write("lao", tzu)
      t.write("test.patch", valid_patch1)
      local parsed = patch.read_patch("test.patch")
      assert(patch.apply_patch(parsed))
      assert.same(lao, t.read("lao"))
   end)

   it("supports optional arguments and creation", function()
      assert(patch.apply_patch(t.parse(valid_patch2), nil, true))
      assert.same("created\n", t.read("created.txt"))
   end)

   it("returns a diagnostic for invalid patch data", function()
      local parsed = patch.read_patch("test.patch", invalid_patch1)
      local ok, err = patch.apply_patch(parsed)
      assert.is_false(ok)
      assert.is_string(err)
   end)

   it("fails if neither filename exists", function()
      assert.is_false(patch.apply_patch(t.parse(valid_patch1)))
   end)

   it("rejects a multi-hunk patch applied a second time", function()
      t.write("lao", tzu)
      local parsed = t.parse(valid_patch1)
      assert(patch.apply_patch(parsed))
      assert.is_false(patch.apply_patch(parsed))
      assert.same(lao, t.read("lao"))
   end)
end)
