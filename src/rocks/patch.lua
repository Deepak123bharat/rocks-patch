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
local lfs = require("lfs")
local parser = require("rocks.patch.parser")
local storage = require("rocks.patch.files")

local format = string.format
local function endlstrip(s)
  return (s:gsub("[\r\n]+$", ""))
end

function patch.read_patch(filename, data)
  local err
  if data == nil then
    if filename == "-" then
      data, err = io.stdin:read("*a")
    elseif type(filename) == "string" then
      data, err = storage.read(filename)
    end
  end
  return parser.parse(filename or "<string>", data, err)
end

local function matches(file, hunk, start)
  local index = start
  for i, line in ipairs(hunk.text) do
    local op = line:sub(1, 1)
    if op == " " or op == "-" then
      if not file[index] or endlstrip(file[index]) ~= endlstrip(line:sub(2)) then
        return false
      end
      local marked = hunk.no_newline and hunk.no_newline[i]
      local terminated = file[index]:match("[\r\n]$")
      if (marked and terminated) or (not marked and not terminated and line:match("[\r\n]$")) then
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
  if hunk.linessrc == 0 then
    -- Unlike a non-empty range, this position counts preceding lines.
    local next_line = hunk.startsrc + 1
    if next_line < first or next_line > #file + 1 then return nil, "insertion out of range" end
    return next_line
  end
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
    if hunk.invalid then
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
  return parser.lines(data), nil, data
end

-- Infer a terminator before the first hunk too. Mixed files retain their
-- untouched bytes and use the patch's own endings for new lines.
local function consistent_ending(file)
  local ending
  for _, line in ipairs(file) do
    local current = line:match("([\r\n]+)$")
    if current then
      if ending and ending ~= current then return nil end
      ending = current
    end
  end
  return ending
end

local function added_line(hunk, index, ending)
  local text = hunk.text[index]:sub(2)
  if hunk.no_newline and hunk.no_newline[index] then return endlstrip(text) end
  if ending and text:match("[\r\n]$") then return endlstrip(text) .. ending end
  return text
end

local function render(file, hunks, positions)
  local output = {}
  local index = 1
  local ending = consistent_ending(file)
  for i, h in ipairs(hunks) do
    while index < positions[i] do
      output[#output + 1] = file[index]
      index = index + 1
    end
    for j, line in ipairs(h.text) do
      local op = line:sub(1, 1)
      if op == "+" then
        output[#output + 1] = added_line(h, j, ending)
      else
        if op == " " then output[#output + 1] = file[index] end
        index = index + 1
      end
    end
  end
  for i = index, #file do output[#output + 1] = file[i] end
  for i = 1, #output - 1 do
    if not output[i]:match("[\r\n]$") then return nil, "missing newline before end of output" end
  end
  return table.concat(output)
end

local windows = package.config:sub(1, 1) == "\\"

local function strip_dirs(filename, strip)
  if type(filename) ~= "string" or filename:find("%z") then return nil, "invalid path" end
  if windows then filename = filename:gsub("\\", "/") end
  if filename:match("^/") or filename:match("/$") or filename:find("//", 1, true)
     or filename:match("^%a:") then return nil, "expected a relative file path" end

  local parts = {}
  for part in filename:gmatch("[^/]+") do
    if part == ".." or (windows and (part:find(":") or (part ~= "." and part:match("[. ]$")))) then
      return nil, "invalid path component"
    end
    if strip > 0 then
      strip = strip - 1
    elseif part ~= "." then
      parts[#parts + 1] = part
    end
  end
  if #parts == 0 or filename:match("/%.$") then return nil, "missing path after stripping" end
  local path = table.concat(parts, "/")
  local ok, err = storage.parents(path)
  if not ok then return nil, err end
  return path
end

local function creation(path, hunks)
  local h = hunks[1]
  if #hunks ~= 1 or h.invalid or h.startsrc ~= 0 or h.linessrc ~= 0 or h.starttgt ~= (h.empty and 0 or 1) then
    return false, "invalid creation for " .. path
  end

  local lines = {}
  for i, line in ipairs(h.text) do
    if line:sub(1, 1) ~= "+" then return false, "invalid creation for " .. path end
    lines[#lines + 1] = added_line(h, i)
  end
  if #lines ~= h.linestgt then return false, "incomplete creation for " .. path end
  if lfs.symlinkattributes(path, "mode") then return false, path .. " already exists" end
  return { kind = "create", path = path, output = table.concat(lines), executable = h.executable }
end

local function plan_file(source, target, epoch, hunks, strip, create_delete, operation)
  if not hunks or #hunks == 0 then return false, "missing hunks" end
  local h = hunks[1]
  local creating = source == "/dev/null" or operation == "create"
     or (not operation and epoch and h.startsrc == 0 and h.linessrc == 0)
  local deleting = target == "/dev/null" or operation == "delete"
     or (not operation and epoch and h.starttgt == 0 and h.linestgt == 0)
  if (creating or deleting) and not create_delete then
    return false, "file creation and deletion are disabled"
  end
  if creating and deleting then return false, "conflicting file operations" end
  local path, path_err = strip_dirs(creating and target or source, strip)
  if not path then return false, path_err end
  if creating then return creation(path, hunks) end

  local mode, err, code = lfs.symlinkattributes(path, "mode")
  if not mode and code == 2 and not deleting then
    path, path_err = strip_dirs(target, strip)
    if not path then return false, path_err end
    mode, err = lfs.symlinkattributes(path, "mode")
  end
  if mode ~= "file" then return false, err or path .. " is not a regular file" end
  if lfs.symlinkattributes(path .. ".orig", "mode") then
    return false, "backup already exists for " .. path
  end

  local file, read_err, input = load_file(path)
  if not file then return false, read_err end
  if deleting then
    if #hunks ~= 1 or h.invalid or h.startsrc ~= (h.empty and 0 or 1) or h.linessrc ~= #file
       or h.starttgt ~= 0 or h.linestgt ~= 0 or not matches(file, h, 1) then
      return false, "deletion does not match " .. path
    end
    return { kind = "delete", path = path, input = input }
  end

  local positions, match_err = find_hunks(file, hunks)
  if not positions then return false, path .. ": " .. match_err end
  local output, err = render(file, hunks, positions)
  if not output then return false, path .. ": " .. err end
  return { kind = "edit", path = path, input = input, output = output }
end

function patch.apply_patch(the_patch, strip, create_delete)
  if type(the_patch) ~= "table" or the_patch.valid == false
     or type(the_patch.source) ~= "table" or #the_patch.source == 0
     or type(the_patch.target) ~= "table" or type(the_patch.hunks) ~= "table"
     or type(the_patch.epoch) ~= "table" then
    return false, "invalid patch"
  end
  if #the_patch.source ~= #the_patch.target or #the_patch.source ~= #the_patch.hunks then
    return false, "incomplete file headers"
  end
  if strip == nil then strip = 0 end
  if type(strip) ~= "number" or strip < 0 or strip % 1 ~= 0 then
    return false, "strip must be a non-negative integer"
  end
  if not fs.replace_file then
    fs.init(windows and { "win32" } or { "unix" })
  end
  local changes, paths = {}, {}
  for i, source in ipairs(the_patch.source) do
    local change, err = plan_file(source, the_patch.target[i], the_patch.epoch[i],
      the_patch.hunks[i], strip, create_delete, the_patch.operation and the_patch.operation[i])
    if not change then return false, err end
    local key = windows and change.path:lower() or change.path
    if paths[key] then return false, "duplicate path: " .. change.path end
    paths[key] = true
    changes[i] = change
  end
  return storage.apply(changes)
end

return patch
