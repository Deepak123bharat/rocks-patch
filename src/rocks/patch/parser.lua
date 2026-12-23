-- Unified diff parser. Preserve the original line terminators for rendering.
local parser = {}

function parser.lines(data)
   local lines, start = {}, 1
   while start <= #data do
      local last = data:find("[\r\n]", start) or #data
      if data:sub(last, last + 1) == "\r\n" then last = last + 1 end
      lines[#lines + 1] = data:sub(start, last)
      start = last + 1
   end
   return lines
end

local function content(line)
   return (line:gsub("[\r\n]+$", ""))
end

local escapes = {
   a = "\a", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", v = "\v",
   ['"'] = '"', ["\\"] = "\\",
}

-- Git quotes paths as byte strings. Octal escapes can form one UTF-8 name.
local function unquote(text)
   local bytes, i = {}, 2
   while i <= #text do
      local c = text:sub(i, i)
      if c == '"' then return table.concat(bytes), text:sub(i + 1) end
      if c == "\\" then
         i = i + 1
         c = escapes[text:sub(i, i)]
         if not c then
            local octal = text:sub(i, i + 2)
            if not octal:match("^[0-3][0-7][0-7]$") then return nil end
            c = string.char(tonumber(octal, 8))
            i = i + 2
         end
      end
      bytes[#bytes + 1] = c
      i = i + 1
   end
end

local function filename(line)
   local text = line:sub(5)
   local name, stamp
   if text:sub(1, 1) == '"' then
      name, stamp = unquote(text)
      if not name or (stamp ~= "" and not stamp:match("^%s")) then return nil end
   elseif text:find("\t", 1, true) then
      name, stamp = text:match("^([^\t]*)(.*)$")
   else
      -- With space-delimited headers, only split off a recognizable timestamp.
      name, stamp = text:match("^(.-)( +%d%d%d%d%-%d%d%-%d%d %d%d:%d%d:%d%d.*)$")
      if not name then name, stamp = text, "" end
   end
   if name == "" or name:find("%z") or text:match("^%s") then return nil end
   local epoch = stamp:match("^%s+1970%-01%-01%s") or stamp:match("^%s+1969%-12%-31%s")
   return name, not not epoch
end

local function range(text)
   local start, count = text:match("^(%d+),(%d+)$")
   if not start then
      start, count = text:match("^(%d+)$"), "1"
   end
   start, count = tonumber(start), tonumber(count)
   if not start or start > 9007199254740991 or count > 9007199254740991 then return nil end
   if start == 0 and count ~= 0 then return nil end
   return start, count
end

local endings = { ["\n"] = "lf", ["\r\n"] = "crlf", ["\r"] = "cr" }

local function read_hunk(lines, i, stats)
   local src, tgt, heading = content(lines[i]):match("^@@ %-([%d,]+) %+([%d,]+) @@(.*)$")
   if not src or (heading ~= "" and not heading:match("^%s")) then
      return nil, i, "malformed hunk header"
   end
   local a, n = range(src)
   local b, m = range(tgt)
   if not a or not b or (n == 0 and m == 0) then
      return nil, i, "invalid hunk range"
   end
   local h = { startsrc = a, linessrc = n, starttgt = b, linestgt = m,
               invalid = false, text = {}, no_newline = {} }
   local old, new, changed = 0, 0, false
   i = i + 1
   while old < n or new < m do
      local line = lines[i]
      if not line then return nil, i, "truncated hunk" end
      local op = line:sub(1, 1)
      if op ~= "-" and op ~= "+" and op ~= " " then
         return nil, i, "expected a context, removal or addition line"
      end
      if op ~= "+" then old = old + 1 end
      if op ~= "-" then new = new + 1 end
      if old > n or new > m then return nil, i, "hunk exceeds its declared range" end
      if op ~= " " then changed = true end
      local ending = endings[line:match("([\r\n]+)$")]
      if ending then stats[ending] = stats[ending] + 1 end
      h.text[#h.text + 1] = line
      i = i + 1
      if lines[i] and lines[i]:sub(1, 1) == "\\" then
         if content(lines[i]) ~= "\\ No newline at end of file"
            or (op ~= "+" and old ~= n) or (op ~= "-" and new ~= m) then
            return nil, i, "misplaced end-of-file marker"
         end
         h.no_newline[#h.text] = true
         i = i + 1
      end
   end
   if not changed then return nil, i - 1, "hunk does not contain a change" end
   return h, i
end

local function add_file(files, source, target, hunks, stats, source_epoch, target_epoch)
   local index = #files.source + 1
   files.source[index], files.target[index] = source, target
   files.epoch[index] = source_epoch or target_epoch
   files.hunks[index] = hunks
   files.hunkends[index] = stats
   files.fileends[index] = { lf = 0, crlf = 0, cr = 0 }
   local h = hunks[1]
   local creating = source == "/dev/null" or (source_epoch and h.linessrc == 0 and h.startsrc == 0)
   local deleting = target == "/dev/null" or (target_epoch and h.linestgt == 0 and h.starttgt == 0)
   if creating and deleting then return nil end
   files.operation[index] = creating and "create" or deleting and "delete" or "edit"
   return true
end

local function read_file(lines, i, files, mode)
   local source, source_epoch = filename(content(lines[i]))
   if not source then return nil, i, "invalid source filename" end
   if not lines[i + 1] or lines[i + 1]:sub(1, 4) ~= "+++ " then
      return nil, i + 1, "missing target header"
   end
   local target, target_epoch = filename(content(lines[i + 1]))
   if not target then return nil, i + 1, "invalid target filename" end

   if mode and (mode.creating ~= (source == "/dev/null") or mode.creating == (target == "/dev/null")) then
      return nil, i, "inconsistent Git file operation"
   end

   local stats = { lf = 0, crlf = 0, cr = 0 }
   local hunks = {}
   local old_end, new_end = 0, 0
   i = i + 2
   while lines[i] and lines[i]:sub(1, 2) == "@@" do
      if #hunks > 0 and next(hunks[#hunks].no_newline) then
         return nil, i, "hunk follows an end-of-file marker"
      end
      local h, next_line, err = read_hunk(lines, i, stats)
      if not h then return nil, next_line, err end
      -- A zero-length range names the line immediately before the insertion.
      local old_start = h.startsrc - (h.linessrc == 0 and 0 or 1)
      local new_start = h.starttgt - (h.linestgt == 0 and 0 or 1)
      if old_start < old_end or old_start - old_end ~= new_start - new_end then
         return nil, i, "overlapping or inconsistent hunk positions"
      end
      old_end = old_start + h.linessrc
      new_end = new_start + h.linestgt
      hunks[#hunks + 1] = h
      i = next_line
   end
   if #hunks == 0 then return nil, i, "missing hunk" end

   if mode and mode.creating then hunks[1].executable = mode.executable end
   if not add_file(files, source, target, hunks, stats, source_epoch, target_epoch) then
      return nil, i, "conflicting file operations"
   end
   return true, i
end

-- Git omits ---/+++ and hunks for an empty file. Only accept this form when
-- the index identifies the empty blob, never for a truncated non-empty diff.
local empty_blobs = {
   "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391",
   "473a0f4c3be8a93681a267e3b1e9a7dcda1185436fe141f7749120a303721813",
}

local function is_empty_blob(index, creating)
   local a, b = index:match("^index (%x+)%.%.(%x+)$")
   if not a then return false end
   if not creating then a, b = b, a end
   if not a:match("^0+$") or #a ~= #b or #b < 4 then return false end
   for _, id in ipairs(empty_blobs) do
      if b == id:sub(1, #b) then return true end
   end
   return false
end

local function empty_file(files, names, mode)
   -- Empty adds and deletes repeat the same path, including any spaces.
   local middle = (#names + 1) / 2
   if middle % 1 ~= 0 or names:sub(middle, middle) ~= " " then return nil end
   local a = filename("--- " .. names:sub(1, middle - 1))
   local b = filename("+++ " .. names:sub(middle + 1))
   if not a or not b or not a:match("^a/") or b ~= "b/" .. a:sub(3) then return nil end
   if mode.creating then a = "/dev/null" else b = "/dev/null" end
   local h = { startsrc = 0, linessrc = 0, starttgt = 0, linestgt = 0, invalid = false,
               text = {}, no_newline = {}, empty = true, executable = mode.executable }
   return add_file(files, a, b, { h }, { lf = 0, crlf = 0, cr = 0 }, false, false)
end

function parser.parse(name, data, read_error)
   local files = {
      source = {}, target = {}, epoch = {}, operation = {}, hunks = {},
      fileends = {}, hunkends = {}, valid = false,
   }
   local function fail(line, reason)
      return files, false, string.format("%s:%d: %s", name, line, reason)
   end
   if not data then return fail(1, read_error or "could not read patch") end

   local lines = parser.lines(data)
   local i, pending, mode = 1, false, nil
   while i <= #lines do
      local line = content(lines[i])
      if line:sub(1, 4) == "--- " then
         local ok, next_line, err = read_file(lines, i, files, mode)
         if not ok then return fail(next_line, err) end
         i, pending, mode = next_line, false, nil
      elseif line:match("^diff %-%-git ") then
         if pending then return fail(i, "missing file headers") end
         i, pending = i + 1, true
         local metadata = content(lines[i] or "")
         local kind, bits = metadata:match("^(%a+) file mode (%d+)$")
         if kind then
            if (kind ~= "new" and kind ~= "deleted") or (bits ~= "100644" and bits ~= "100755") then
               return fail(i, "unsupported Git file mode")
            end
            mode = { creating = kind == "new", executable = bits == "100755" }
            i = i + 1
            if is_empty_blob(content(lines[i] or ""), mode.creating) then
               if not empty_file(files, line:sub(12), mode) then return fail(i, "invalid empty file") end
               i, pending, mode = i + 1, false, nil
            end
         end
      elseif line:match("^%a+ file mode ") or line:match("^index .+ 120000$")
         or line:match("^index .+ 160000$") or line:match("^GIT binary patch") or line:match("^Binary files ")
         or line:match("^rename from ") or line:match("^copy from ")
         or line:match("^old mode ") or line:match("^new mode ") then
         return fail(i, "unsupported Git operation")
      elseif line:match("^@@") or line:match("^%+%+%+ ") or line:match("^\\")
         or (#files.source > 0 and not pending and line ~= "" and line ~= "-- "
             and not line:match("^diff ") and not line:match("^Index: ")
             and not line:match("^===+") and not line:match("^%d+%.%d+")) then
         return fail(i, "unexpected content outside a hunk")
      else
         -- Allow a leading description, Git metadata and file separators.
         i = i + 1
      end
   end
   if pending or #files.source == 0 then return fail(i, "incomplete patch") end
   files.valid = true
   return files, true
end

return parser
