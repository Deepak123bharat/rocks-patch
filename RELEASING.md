# Releasing rocks-patch

Use one short-lived branch per upstream release. These examples use `0.1.0`.
The Git tag is `v0.1.0` and the first LuaRocks revision is `0.1.0-1`.
For a packaging-only correction, increment the rockspec revision and keep
the source tag unchanged. Do not move published tags or overwrite releases.

## 1. Prepare the branch

Confirm that the intended pull requests are merged into `master` and CI passed.
Check the [GitHub releases](https://github.com/Deepak123bharat/rocks-patch/releases)
and [LuaRocks module](https://luarocks.org/modules/deepak123bharat/rocks-patch)
to avoid reusing a published version. Start from a clean working tree.

```sh
git switch master
git pull --ff-only origin master
git switch -c release/v0.1.0
```

Copy `rocks-patch-dev-1.rockspec` to `rocks-patch-0.1.0-1.rockspec`.
Set `version = "0.1.0-1"` and add `tag = "v0.1.0"` inside `source`.
Keep the development rockspec unpinned. Check the constraints against the
default LuaRocks index. Update the README installation example, move shipped
changes from `Unreleased` to a dated changelog entry and include PR links.

## 2. Test and merge the release PR

Build the checkout before the tag exists.

```sh
luarocks lint rocks-patch-0.1.0-1.rockspec
luarocks make rocks-patch-0.1.0-1.rockspec
lua spec/standalone.lua
luarocks test rocks-patch-0.1.0-1.rockspec
```

Commit the release files and push `release/v0.1.0`. Check the branch CI
results before opening the release PR against `master`. The workflow selects
the versioned rockspec for release branches and tags. Merge once PR CI passes.
Confirm the merged tree matches the reviewed branch and `master` CI passes.

## 3. Tag and verify the source rock

Check the commit ID and confirm the tag is unused. Run the following commands
from the clean release commit.

```sh
git switch master
git pull --ff-only origin master
git status --short
git log -1 --oneline
git tag -a v0.1.0 -m "rocks-patch 0.1.0"
git push origin refs/tags/v0.1.0
luarocks pack rocks-patch-0.1.0-1.rockspec
```

Compare the archive contents with the tag, including the rockspec, all three
Lua modules, Teal declarations and license. In a clean environment, install
the exact `.src.rock` using the default dependencies. Run the README example
and `spec/standalone.lua` from outside the checkout. Record both file hashes
and check tag CI, which installs from a source rock on each platform.

## 4. Publish and check the release

Publication is manual. The CI workflow has read-only repository permissions
and needs no upload key. Use an authenticated LuaRocks client or the
[LuaRocks API](https://luarocks.org/docs/api) with a protected credential.
Keep keys out of the repository, logs and release notes.

```sh
luarocks upload rocks-patch-0.1.0-1.rockspec rocks-patch-0.1.0-1.src.rock
```

Compare both public downloads with the recorded hashes. Use another clean
environment to run `luarocks install rocks-patch` and `luarocks show rocks-patch`.
Confirm the version and run the README example again. If publication was
interrupted, inspect the public files and complete only the missing upload.

Publish a GitHub release for the existing tag using the dated changelog,
installation command, compatibility notes and a link to the LuaRocks version.
After verifying both public releases, check that the branch still points to
the reviewed commit and delete the merged release branch.

```sh
git push origin --delete release/v0.1.0
git branch -d release/v0.1.0
```
