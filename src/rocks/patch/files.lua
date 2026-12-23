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

local function make_stage(path)
   local parent = path:match("^(.*[/\\])") or ""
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

function files.replace(path, contents, creating)
   local dir, err = make_stage(path)
   if not dir then return false, err end

   local staged = dir .. "/new"
   local ok, msg = write(staged, contents)
   if ok and creating then
      -- Never replace a file that appeared between validation and publication.
      if package.config:sub(1, 1) == "\\" then
         ok, msg = os.rename(staged, path)
      else
         ok, msg = lfs.link(staged, path)
      end
   elseif ok then
      ok, msg = fs.replace_file(path, staged)
   end
   if not ok or creating then os.remove(staged) end
   lfs.rmdir(dir)
   if not ok then return false, msg end
   return true
end

return files
