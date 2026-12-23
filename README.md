# rocks-patch

[![CI](https://github.com/Deepak123bharat/rocks-patch/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/Deepak123bharat/rocks-patch/actions/workflows/ci.yml)

Read and apply unified text diffs in Lua. `rocks.patch` checks all source lines
and stages the changed files before replacing any originals. Creation and
deletion require an explicit opt-in.

## Installation

Use Lua 5.1–5.4 or LuaJIT 2.1 and LuaRocks 3. A C compiler may be needed
to build the platform dependencies of [rocks-fs](https://github.com/Deepak123bharat/rocks-fs).

```sh
luarocks install rocks-patch
```

To pin [v0.1.0](https://luarocks.org/modules/deepak123bharat/rocks-patch/0.1.0-1),
run `luarocks install rocks-patch 0.1.0-1`. See the [changelog](CHANGELOG.md)
for compatibility notes.

## Apply a patch

Start in the directory containing `example.txt`. The file should contain
the word `before` followed by a newline. This changes it to `after`.

```lua
local patch = require("rocks.patch")
local diff = [[--- a/example.txt
+++ b/example.txt
@@ -1 +1 @@
-before
+after
]]

local files, valid, err = patch.read_patch("example.diff", diff)
assert(valid, err)
local ok, message = patch.apply_patch(files, 1)
assert(ok, message)
if message then io.stderr:write(message, "\n") end
```

The `1` strips the leading `a/` or `b/` from each path. Omit it for diffs
that already use paths relative to the current directory. The module
initializes `rocks.fs` on first use if needed.

## API

### `files, valid, err = patch.read_patch(filename [, data])`

Pass the diff as a string in `data`, omit `data` to read the named file,
or pass `"-"` to read standard input. When using a string, `filename`
identifies the input in diagnostics. Check `valid` before using `files`.
Malformed input returns `false` in the second result and a diagnostic with
the filename and line number in the third.

`files.source[i]`, `files.target[i]`, `files.operation[i]` and
`files.hunks[i]` describe one file. The parsed table can be reused.
The package installs [Teal declarations](src/rocks/patch.d.tl) alongside the Lua module.

### `ok, message = patch.apply_patch(files [, strip [, create_delete]])`

`strip` is a non-negative integer, defaulting to `0`. Paths are relative
to the current directory. Absolute paths, `..` components, linked parents
and duplicate destinations are rejected. Use a trusted, private working
directory and avoid concurrent writers.

Pass `true` as the third argument to allow file creation and deletion.
New files must be absent. Missing parent directories are created as needed.
Deletion requires the entire source to match. An ordinary edit can leave a
zero-byte file without removing it.

On failure the function returns `false` and an explanation. A failure while
publishing a multi-file patch triggers rollback in reverse order. If restoration
fails, the message identifies any retained recovery copy. On success the
function returns `true` and may include a cleanup warning. Inspect a warning
before retrying. A process crash, power loss or concurrent modification can
leave partial changes. Keep a backup or use a clean version-control checkout.

## Supported diffs

- Unified text hunks, names with spaces, Git quoted names, zero-length ranges,
  `/dev/null` file operations, common epoch headers and empty Git files.
- Exact context and removals. A shifted match is accepted only when unique.
- LF, CRLF, CR and `\ No newline at end of file`. Unchanged lines retain
  their bytes. Added lines use the existing uniform line ending or the diff’s
  line ending in a mixed file.
- Existing Unix permission bits and new Git executable files, subject to the
  process umask for new files. Ownership, ACLs and extended attributes are
  outside the scope of the patch format supported here.

Binary patches, rename or copy metadata, mode-only changes, Git submodules
and symbolic-link operations are unsupported. On Unix, creating a file
requires a filesystem that supports hard links.

## Development

Clone the repository, build the development rock and run the tests.

```sh
git clone https://github.com/Deepak123bharat/rocks-patch.git
cd rocks-patch
luarocks lint rocks-patch-dev-1.rockspec
luarocks make rocks-patch-dev-1.rockspec
lua spec/standalone.lua
luarocks test rocks-patch-dev-1.rockspec
```

LuaRocks installs Busted for the test suite. To check the public types,
install `tl` with LuaRocks and run `tl check spec/types.tl`.
Maintainers can follow the [release guide](RELEASING.md).

## License

[MIT](LICENSE). Based on [LuaPatch](http://lua-users.org/wiki/LuaPatch) by
David Manura, the Python `patch.py` project by rainforce.org and work by the
LuaRocks contributors.
