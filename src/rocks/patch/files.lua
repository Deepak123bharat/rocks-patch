-- Keep incomplete output on the destination filesystem, away from the original.
local fs = require("rocks.fs")
local lfs = require("lfs")

local files = {}

function files.read(path)
   local handle, err = io.open(path, "rb")
   if not handle then return nil, err end

   local chunks = {}
   while true do
      local chunk, read_err = handle:read(65536)
      if not chunk then
         local closed, close_err = handle:close()
         if read_err then return nil, read_err end
         if not closed then return nil, close_err end
         return table.concat(chunks)
      end
      chunks[#chunks + 1] = chunk
   end
end

local function write(path, contents)
   local handle, err = io.open(path, "wb")
   if not handle then return nil, err end

   local ok, write_err = handle:write(contents)
   if ok and handle.flush then
      ok, write_err = handle:flush()
   end
   -- Buffered writes may fail only when the handle is closed.
   local closed, close_err = handle:close()
   if not ok then return nil, write_err end
   if not closed then return nil, close_err end
   return true
end

-- Check every parent before following it. During staging, remember only the
-- directories this operation created so an unsuccessful patch can undo them.
function files.parents(path, created)
   local parent
   for part in path:gmatch("([^/]+)/") do
      parent = parent and parent .. "/" .. part or part
      local mode, err, code = lfs.symlinkattributes(parent, "mode")
      if not mode and code == 2 then
         if not created then return true end
         local ok, msg = lfs.mkdir(parent)
         if not ok then return nil, msg end
         created[#created + 1] = parent
      elseif mode ~= "directory" then
         return nil, err or parent .. " is not a directory"
      end
   end
   return true
end

local function make_stage(path)
   local parent = path:match("^(.*/)") or ""
   for _ = 1, 32 do
      local dir = parent .. ".rocks-patch-" .. math.random(10000000, 99999999)
      -- Exclusive mkdir works on Lua versions without an exclusive fopen mode.
      local made, err = lfs.mkdir(dir)
      if made then
         if package.config:sub(1, 1) ~= "\\" then
            local ok, msg = fs.set_permissions(dir, "exec", "user")
            if not ok then
               lfs.rmdir(dir)
               return nil, msg or "cannot protect temporary directory"
            end
         end
         return dir
      end
      if not lfs.symlinkattributes(dir, "mode") then return nil, err end
   end
   return nil, "cannot allocate a temporary directory"
end

local function stage(change, needs_rollback, created)
   local ready, reason = files.parents(change.path, change.kind == "create" and created or nil)
   if not ready then return nil, reason end
   local dir, err = make_stage(change.path)
   if not dir then return nil, err end
   change.dir = dir
   change.new = dir .. "/new"
   change.old = dir .. "/original"
   if change.kind == "delete" then return true end

   local ok, msg = write(change.new, change.output)
   if not ok then return nil, msg end
   if change.kind == "edit" then
      ok, msg = fs.copy_permissions(change.path, change.new)
      if not ok then return nil, msg or "could not preserve permissions" end
   elseif change.executable and package.config:sub(1, 1) ~= "\\" then
      ok, msg = fs.set_permissions(change.new, "exec", "all")
      if not ok then return nil, msg or "could not set executable permissions" end
   end
   if needs_rollback and change.kind == "edit" then
      -- Retain the original inode and its metadata when the volume allows it.
      -- If links are unavailable, make a checked copy before touching any file.
      if not lfs.link(change.path, change.old) then
         return fs.copy(change.path, change.old)
      end
   end
   return true
end

local function publish(change)
   local path = change.path
   local ready, reason = files.parents(path)
   if not ready then return nil, reason end
   if change.kind == "create" then
      -- Never replace a file that appeared between validation and publication.
      if package.config:sub(1, 1) == "\\" then
         return os.rename(change.new, path)
      end
      return lfs.link(change.new, path)
   end

   -- Do not commit a stale plan if an input changed during staging.
   if lfs.symlinkattributes(path, "mode") ~= "file" then
      return nil, "source is no longer a regular file"
   end
   local current, err = files.read(path)
   if not current then return nil, err end
   if current ~= change.input then return nil, "source changed during staging" end

   if change.kind == "delete" then
      return os.rename(path, change.old)
   end
   return fs.replace_file(path, change.new)
end

local function rollback(changes, count, message)
   for i = count, 1, -1 do
      local change = changes[i]
      local ok, err
      if change.kind == "create" then
         ok, err = os.remove(change.path)
      else
         ok, err = fs.replace_file(change.path, change.old)
      end
      if not ok then
         message = message .. "; failed to restore " .. change.path .. ": " .. tostring(err)
         if change.kind ~= "create" then
            change.retain = true
            message = message .. " (original kept at " .. change.old .. ")"
         end
      end
   end
   return message
end

local function cleanup(changes, undo_dirs)
   local warnings = {}
   for _, change in ipairs(changes) do
      if change.dir then
         os.remove(change.new)
         if not change.retain then
            os.remove(change.old)
            local ok, err = lfs.rmdir(change.dir)
            if not ok then warnings[#warnings + 1] = change.dir .. ": " .. tostring(err) end
         end
      end
   end
   if undo_dirs then
      for i = #undo_dirs, 1, -1 do
         local ok, err = lfs.rmdir(undo_dirs[i])
         if not ok then warnings[#warnings + 1] = undo_dirs[i] .. ": " .. tostring(err) end
      end
   end
   if #warnings > 0 then return "cleanup failed for " .. table.concat(warnings, ", ") end
end

-- Validate and render first, stage every output, then publish in order.
-- Only synchronous filesystem failures can be rolled back here.
function files.apply(changes)
   local failure, created = nil, {}
   for _, change in ipairs(changes) do
      local ok, err = stage(change, #changes > 1, created)
      if not ok then
         failure = change.path .. ": " .. tostring(err)
         break
      end
   end
   if not failure then
      for i, change in ipairs(changes) do
         local ok, err = publish(change)
         if not ok then
            failure = rollback(changes, i - 1, change.path .. ": " .. tostring(err))
            break
         end
      end
   end
   local warning = cleanup(changes, failure and created)
   if failure then
      if warning then failure = failure .. "; " .. warning end
      return false, failure
   end
   return true, warning
end

return files
