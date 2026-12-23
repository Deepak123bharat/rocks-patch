--- Patch utility to apply unified diffs.
--
-- http://lua-users.org/wiki/LuaPatch
--
-- (c) 2008 David Manura, Licensed under the same terms as Lua (MIT license).
-- Code is heavily based on the Python-based patch.py version 8.06-1
--   Copyright (c) 2008 rainforce.org, MIT License
--   Project home: http://code.google.com/p/python-patch/ .
--   Version 0.1

local patch = {}

local fs = require("rocks.fs")
local storage = require("rocks.patch.files")
local fun = require("rocks.fun")

local io = io
local lfs = require("lfs")
local string = string
local table = table
local format = string.format

-- logging
local debugmode = false
local function debug(_) end
local function info(_) end
local function warning(s) io.stderr:write(s .. '\n') end

-- Returns boolean whether string s2 starts with string s.
local function startswith(s, s2)
  return s:sub(1, #s2) == s2
end

-- Returns boolean whether string s2 ends with string s.
local function endswith(s, s2)
  return #s >= #s2 and s:sub(#s-#s2+1) == s2
end

-- Returns string s after filtering out any new-line characters from end.
local function endlstrip(s)
  return s:gsub('[\r\n]+$', '')
end

-- Returns shallow copy of table t.
local function table_copy(t)
  local t2 = {}
  for k,v in pairs(t) do t2[k] = v end
  return t2
end

local function string_as_file(s)
   return {
      at = 0,
      str = s,
      len = #s,
      eof = false,
      read = function(self, n)
         if self.eof then return nil end
         local chunk = self.str:sub(self.at, self.at + n - 1)
         self.at = self.at + n
         if self.at > self.len then
            self.eof = true
         end
         return chunk
      end,
      close = function(self)
         self.eof = true
      end,
   }
end

--
-- file_lines(f) is similar to f:lines() for file f.
-- The main difference is that read_lines includes
-- new-line character sequences ("\n", "\r\n", "\r"),
-- if any, at the end of each line.  Embedded "\0" are also handled.
-- Caution: The newline behavior can depend on whether f is opened
-- in binary or ASCII mode.
-- (file_lines - version 20080913)
--
local function file_lines(f)
  local CHUNK_SIZE = 1024
  local buffer = ""
  local pos_beg = 1
  return function()
    local pos, chars
    while 1 do
      pos, chars = buffer:match('()([\r\n].)', pos_beg)
      if pos or not f then
        break
      elseif f then
        local chunk = f:read(CHUNK_SIZE)
        if chunk then
          buffer = buffer:sub(pos_beg) .. chunk
          pos_beg = 1
        else
          f = nil
        end
      end
    end
    if not pos then
      pos = #buffer
    elseif chars == '\r\n' then
      pos = pos + 1
    end
    local line = buffer:sub(pos_beg, pos)
    pos_beg = pos + 1
    if #line > 0 then
      return line
    end
  end
end

local function match_linerange(line)
  local m1, m2, m3, m4 =      line:match("^@@ %-(%d+),(%d+) %+(%d+),(%d+)")
  if not m1 then m1, m3, m4 = line:match("^@@ %-(%d+) %+(%d+),(%d+)") end
  if not m1 then m1, m2, m3 = line:match("^@@ %-(%d+),(%d+) %+(%d+)") end
  if not m1 then m1, m3     = line:match("^@@ %-(%d+) %+(%d+)") end
  return m1, m2, m3, m4
end

local function match_epoch(str)
  return str:match("[^0-9]1969[^0-9]") or str:match("[^0-9]1970[^0-9]")
end

function patch.read_patch(filename, data)
  -- define possible file regions that will direct the parser flow
  local state = 'header'
    -- 'header'    - comments before the patch body
    -- 'filenames' - lines starting with --- and +++
    -- 'hunkhead'  - @@ -R +R @@ sequence
    -- 'hunkbody'
    -- 'hunkskip'  - skipping invalid hunk mode

  local all_ok = true
  local lineends = {lf=0, crlf=0, cr=0}
  local files = {source={}, target={}, epoch={}, hunks={}, fileends={}, hunkends={}}
  local nextfileno = 0
  local nexthunkno = 0    --: even if index starts with 0 user messages
                          --  number hunks from 1

  -- hunkinfo holds parsed values, hunkactual - calculated
  local hunkinfo = {
    startsrc=nil, linessrc=nil, starttgt=nil, linestgt=nil,
    invalid=false, text={}
  }
  local hunkactual = {linessrc=nil, linestgt=nil}

  info(format("reading patch %s", filename))

  local fp
  if data then
    fp = string_as_file(data)
  else
    fp = filename == '-' and io.stdin or assert(io.open(filename, "rb"))
  end
  local lineno = 0

  for line in file_lines(fp) do
    lineno = lineno + 1
    if state == 'header' then
      if startswith(line, "--- ") then
        state = 'filenames'
      end
      -- state is 'header' or 'filenames'
    end
    if state == 'hunkbody' then
      -- skip hunkskip and hunkbody code until definition of hunkhead read

      if line:match"^[\r\n]*$" then
          -- prepend space to empty lines to interpret them as context properly
          line = " " .. line
      end

      -- process line first
      if line:match"^[- +\\]" then
          -- gather stats about line endings
          local he = files.hunkends[nextfileno]
          if endswith(line, "\r\n") then
            he.crlf = he.crlf + 1
          elseif endswith(line, "\n") then
            he.lf = he.lf + 1
          elseif endswith(line, "\r") then
            he.cr = he.cr + 1
          end
          if startswith(line, "-") then
            hunkactual.linessrc = hunkactual.linessrc + 1
          elseif startswith(line, "+") then
            hunkactual.linestgt = hunkactual.linestgt + 1
          elseif startswith(line, "\\") then
            -- nothing
          else
            hunkactual.linessrc = hunkactual.linessrc + 1
            hunkactual.linestgt = hunkactual.linestgt + 1
          end
          table.insert(hunkinfo.text, line)
          -- todo: handle \ No newline cases
      else
          warning(format("invalid hunk no.%d at %d for target file %s",
                         nexthunkno, lineno, files.target[nextfileno]))
          -- add hunk status node
          table.insert(files.hunks[nextfileno], table_copy(hunkinfo))
          files.hunks[nextfileno][nexthunkno].invalid = true
          all_ok = false
          state = 'hunkskip'
      end

      -- check exit conditions
      if hunkactual.linessrc > hunkinfo.linessrc or
         hunkactual.linestgt > hunkinfo.linestgt
      then
          warning(format("extra hunk no.%d lines at %d for target %s",
                         nexthunkno, lineno, files.target[nextfileno]))
          -- add hunk status node
          table.insert(files.hunks[nextfileno], table_copy(hunkinfo))
          files.hunks[nextfileno][nexthunkno].invalid = true
          state = 'hunkskip'
      elseif hunkinfo.linessrc == hunkactual.linessrc and
             hunkinfo.linestgt == hunkactual.linestgt
      then
          table.insert(files.hunks[nextfileno], table_copy(hunkinfo))
          state = 'hunkskip'

          -- detect mixed window/unix line ends
          local ends = files.hunkends[nextfileno]
          if (ends.cr~=0 and 1 or 0) + (ends.crlf~=0 and 1 or 0) +
             (ends.lf~=0 and 1 or 0) > 1
          then
            warning(format("inconsistent line ends in patch hunks for %s",
                    files.source[nextfileno]))
          end
      end
      -- state is 'hunkbody' or 'hunkskip'
    end

    if state == 'hunkskip' then
      if match_linerange(line) then
        state = 'hunkhead'
      elseif startswith(line, "--- ") then
        state = 'filenames'
        if debugmode and #files.source > 0 then
            debug(format("- %2d hunks for %s", #files.hunks[nextfileno],
                         files.source[nextfileno]))
        end
      end
      -- state is 'hunkskip', 'hunkhead', or 'filenames'
    end
    local advance
    if state == 'filenames' then
      if startswith(line, "--- ") then
        if fun.contains(files.source, nextfileno) then
          all_ok = false
          warning(format("skipping invalid patch for %s",
                         files.source[nextfileno+1]))
          table.remove(files.source, nextfileno+1)
          -- double source filename line is encountered
          -- attempt to restart from this second line
        end
        -- Accept a space as a terminator, like GNU patch does.
        -- Breaks patches containing filenames with spaces...
        -- FIXME Figure out what does GNU patch do in those cases.
        local match, rest = line:match("^%-%-%- ([^ \t\r\n]+)(.*)")
        if not match then
          all_ok = false
          warning(format("skipping invalid filename at line %d", lineno+1))
          state = 'header'
        else
          if match_epoch(rest) then
            files.epoch[nextfileno + 1] = true
          end
          table.insert(files.source, match)
        end
      elseif not startswith(line, "+++ ") then
        if fun.contains(files.source, nextfileno) then
          all_ok = false
          warning(format("skipping invalid patch with no target for %s",
                         files.source[nextfileno+1]))
          table.remove(files.source, nextfileno+1)
        else
          -- this should be unreachable
          warning("skipping invalid target patch")
        end
        state = 'header'
      else
        if fun.contains(files.target, nextfileno) then
          all_ok = false
          warning(format("skipping invalid patch - double target at line %d",
                         lineno+1))
          table.remove(files.source, nextfileno+1)
          table.remove(files.target, nextfileno+1)
          nextfileno = nextfileno - 1
          -- double target filename line is encountered
          -- switch back to header state
          state = 'header'
        else
          -- Accept a space as a terminator, like GNU patch does.
          -- Breaks patches containing filenames with spaces...
          -- FIXME Figure out what does GNU patch do in those cases.
          local re_filename = "^%+%+%+ ([^ \t\r\n]+)(.*)$"
          local match, rest = line:match(re_filename)
          if not match then
            all_ok = false
            warning(format(
              "skipping invalid patch - no target filename at line %d",
              lineno+1))
            state = 'header'
          else
            table.insert(files.target, match)
            nextfileno = nextfileno + 1
            if match_epoch(rest) then
              files.epoch[nextfileno] = true
            end
            nexthunkno = 0
            table.insert(files.hunks, {})
            table.insert(files.hunkends, table_copy(lineends))
            table.insert(files.fileends, table_copy(lineends))
            state = 'hunkhead'
            advance = true
          end
        end
      end
      -- state is 'filenames', 'header', or ('hunkhead' with advance)
    end
    if not advance and state == 'hunkhead' then
      local m1, m2, m3, m4 = match_linerange(line)
      if not m1 then
        if not fun.contains(files.hunks, nextfileno-1) then
          all_ok = false
          warning(format("skipping invalid patch with no hunks for file %s",
                         files.target[nextfileno]))
        end
        state = 'header'
      else
        hunkinfo.startsrc = tonumber(m1)
        hunkinfo.linessrc = tonumber(m2 or 1)
        hunkinfo.starttgt = tonumber(m3)
        hunkinfo.linestgt = tonumber(m4 or 1)
        hunkinfo.invalid = false
        hunkinfo.text = {}

        hunkactual.linessrc = 0
        hunkactual.linestgt = 0

        state = 'hunkbody'
        nexthunkno = nexthunkno + 1
      end
      -- state is 'header' or 'hunkbody'
    end
  end
  if state ~= 'hunkskip' then
    warning(format("patch file incomplete - %s", filename))
    all_ok = false
    -- os.exit(?)
  else
    -- duplicated message when an eof is reached
    if debugmode and #files.source > 0 then
      debug(format("- %2d hunks for %s", #files.hunks[nextfileno],
                   files.source[nextfileno]))
    end
  end

  local sum = 0; for _,hset in ipairs(files.hunks) do sum = sum + #hset end
  info(format("total files: %d  total hunks: %d", #files.source, sum))
  fp:close()
  return files, all_ok
end

local function matches(file, hunk, start)
  local index = start
  for _, line in ipairs(hunk.text) do
    local op = line:sub(1, 1)
    if op == " " or op == "-" then
      if not file[index] or endlstrip(file[index]) ~= endlstrip(line:sub(2)) then
        return false
      end
      index = index + 1
    end
  end
  return index - start == hunk.linessrc
end

-- Keep match positions separate from the caller's patch. A shifted hunk is
-- safe only when every source line matches at exactly one remaining position.
local function locate(file, hunk, first)
  local requested = hunk.startsrc
  if requested >= first and matches(file, hunk, requested) then
    return requested
  end

  local found
  for start = first, #file - hunk.linessrc + 1 do
    if matches(file, hunk, start) then
      if found then return nil, "ambiguous source" end
      found = start
    end
  end
  if not found then return nil, "source does not match" end
  return found
end

local function find_hunks(file, hunks)
  if not hunks or #hunks == 0 then return nil, "no hunks" end
  local positions = {}
  local first = 1
  for i, hunk in ipairs(hunks) do
    if hunk.invalid or hunk.linessrc == 0 then
      return nil, format("invalid source range in hunk %d", i)
    end
    local start, err = locate(file, hunk, first)
    if not start then return nil, format("hunk %d: %s", i, err) end
    positions[i] = start
    first = start + hunk.linessrc
  end
  return positions
end

local function load_file(filename)
  local data, err = storage.read(filename)
  if not data then return nil, err end
  local lines = {}
  for line in file_lines(string_as_file(data)) do
    lines[#lines + 1] = line
  end
  return lines, nil, data
end

-- Render exactly the snapshot that was validated.
local function render(file, hunks, positions)
  local output = {}
  local index = 1
  local newline
  for i, h in ipairs(hunks) do
    while index < positions[i] do
      local line = file[index]
      local ending = line:match("([\r\n]+)$")
      if ending then
        if newline == nil then newline = ending
        elseif newline ~= ending then newline = false end
      end
      output[#output + 1] = line
      index = index + 1
    end

    for _, line in ipairs(h.text) do
      local op = line:sub(1, 1)
      if op ~= "+" then index = index + 1 end
      if op == "+" or op == " " then
        local content = line:sub(2)
        output[#output + 1] = newline and endlstrip(content) .. newline or content
      end
    end
  end
  for i = index, #file do output[#output + 1] = file[i] end
  return table.concat(output)
end

local function strip_dirs(filename, strip)
  if strip == nil then return filename end
  for _=1,strip do
    filename=filename:gsub("^[^/]*/", "")
  end
  return filename
end

local function creation(path, hunks)
  local h = hunks[1]
  if #hunks ~= 1 or h.invalid or h.startsrc ~= 0 or h.linessrc ~= 0 or h.starttgt ~= 1 then
    return false, "invalid creation for " .. path
  end

  local lines = {}
  for _, line in ipairs(h.text) do
    if line:sub(1, 1) ~= "+" then return false, "invalid creation for " .. path end
    lines[#lines + 1] = line:sub(2)
  end
  if #lines ~= h.linestgt then return false, "incomplete creation for " .. path end
  if lfs.symlinkattributes(path, "mode") then return false, path .. " already exists" end
  return { kind = "create", path = path, output = table.concat(lines) }
end

local function plan_file(source, target, epoch, hunks, strip, create_delete)
  if not hunks or #hunks == 0 then return false, "missing hunks" end
  local h = hunks[1]
  local creating = source == "/dev/null" or (epoch and h.startsrc == 0 and h.linessrc == 0)
  local deleting = target == "/dev/null" or (epoch and h.starttgt == 0 and h.linestgt == 0)
  if (creating or deleting) and not create_delete then
    return false, "file creation and deletion are disabled"
  end
  if creating and deleting then return false, "conflicting file operations" end
  if creating then return creation(strip_dirs(target, strip), hunks) end

  local path = strip_dirs(source, strip)
  local mode, err, code = lfs.symlinkattributes(path, "mode")
  if not mode and code == 2 and not deleting then
    path = strip_dirs(target, strip)
    mode, err = lfs.symlinkattributes(path, "mode")
  end
  if mode ~= "file" then return false, err or path .. " is not a regular file" end
  if lfs.symlinkattributes(path .. ".orig", "mode") then
    return false, "backup already exists for " .. path
  end

  local file, read_err, input = load_file(path)
  if not file then return false, read_err end
  if deleting then
    if #hunks ~= 1 or h.invalid or h.startsrc ~= 1 or h.linessrc ~= #file
       or h.starttgt ~= 0 or h.linestgt ~= 0 or not matches(file, h, 1) then
      return false, "deletion does not match " .. path
    end
    return { kind = "delete", path = path, input = input }
  end

  local positions, match_err = find_hunks(file, hunks)
  if not positions then return false, path .. ": " .. match_err end
  return { kind = "edit", path = path, input = input, output = render(file, hunks, positions) }
end

function patch.apply_patch(the_patch, strip, create_delete)
  if #the_patch.source ~= #the_patch.target or #the_patch.source ~= #the_patch.hunks then
    return false, "incomplete file headers"
  end
  if not fs.replace_file then
    fs.init(package.config:sub(1, 1) == "\\" and { "win32" } or { "unix" })
  end
  local changes, paths = {}, {}
  for i, source in ipairs(the_patch.source) do
    local change, err = plan_file(source, the_patch.target[i], the_patch.epoch[i],
      the_patch.hunks[i], strip, create_delete)
    if not change then return false, err end
    local key = fs.absolute_name(change.path)
    if package.config:sub(1, 1) == "\\" then key = key:lower() end
    if paths[key] then return false, "duplicate path: " .. change.path end
    paths[key] = true
    changes[i] = change
  end
  return storage.apply(changes)
end

return patch
