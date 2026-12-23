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

local function filename(line)
   local name, stamp = line:sub(5):match("^([^ \t]+)(.*)$")
   if not name then return nil end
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

local function read_file(lines, i, files)
   local source, source_epoch = filename(content(lines[i]))
   if not source then return nil, i, "invalid source filename" end
   if not lines[i + 1] or lines[i + 1]:sub(1, 4) ~= "+++ " then
      return nil, i + 1, "missing target header"
   end
   local target, target_epoch = filename(content(lines[i + 1]))
   if not target then return nil, i + 1, "invalid target filename" end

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

   -- Add the two headers and their hunks together, never as partial arrays.
   local index = #files.source + 1
   files.source[index], files.target[index] = source, target
   files.epoch[index] = source_epoch or target_epoch
   files.hunks[index] = hunks
   files.hunkends[index] = stats
   files.fileends[index] = { lf = 0, crlf = 0, cr = 0 }
   return true, i
end

function parser.parse(name, data, read_error)
   local files = {
      source = {}, target = {}, epoch = {}, hunks = {},
      fileends = {}, hunkends = {}, valid = false,
   }
   local function fail(line, reason)
      return files, false, string.format("%s:%d: %s", name, line, reason)
   end
   if not data then return fail(1, read_error or "could not read patch") end

   local lines = parser.lines(data)
   local i, pending = 1, false
   while i <= #lines do
      local line = content(lines[i])
      if line:sub(1, 4) == "--- " then
         local ok, next_line, err = read_file(lines, i, files)
         if not ok then return fail(next_line, err) end
         i, pending = next_line, false
      elseif line:match("^diff %-%-git ") then
         if pending then return fail(i, "missing file headers") end
         i, pending = i + 1, true
      elseif line:match("^GIT binary patch") or line:match("^Binary files ")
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
