# Changelog

## Unreleased

## [0.1.0] - 2026-12-24

First version on the default LuaRocks index. The Git tag is `v0.1.0` and
the LuaRocks revision is `0.1.0-1`.

### Correctness and recovery

- Check reads, writes, flushes and closes before replacing an original. Preserve existing backups on failure. [#1]
- Verify every context and removal line, including the last one. Reject ambiguous offsets and keep parsed hunks reusable. [#2]
- Guard new files against overwrites and verify the full source before deletion. [#3]
- Validate and stage the whole patch before publication. Roll back earlier changes if a later operation fails and identify any retained recovery copies. [#4]

### Diff support

- Reject malformed headers, inconsistent ranges and incomplete patches with a line-numbered diagnostic. [#5]
- Preserve existing line endings and Unix permissions. Handle missing final newlines on either side of a change. [#6]
- Support names with spaces, Git quoting, new parent directories, empty files and zero-length ranges. [#7]

### Installation and compatibility

- Use released dependencies, install Teal declarations and test the package on Linux, Windows and macOS. [#8]
- Applications using the development version should check the second result of `read_patch` and pass `true` as the third argument of `apply_patch` to allow creation or deletion.
- Use relative paths in a private working directory. Binary diffs, Git renames, copies, mode-only changes and link operations are unsupported. Rollback cannot guarantee recovery after a process or machine crash.

[0.1.0]: https://github.com/Deepak123bharat/rocks-patch/releases/tag/v0.1.0
[#1]: https://github.com/Deepak123bharat/rocks-patch/pull/1
[#2]: https://github.com/Deepak123bharat/rocks-patch/pull/2
[#3]: https://github.com/Deepak123bharat/rocks-patch/pull/3
[#4]: https://github.com/Deepak123bharat/rocks-patch/pull/4
[#5]: https://github.com/Deepak123bharat/rocks-patch/pull/5
[#6]: https://github.com/Deepak123bharat/rocks-patch/pull/6
[#7]: https://github.com/Deepak123bharat/rocks-patch/pull/7
[#8]: https://github.com/Deepak123bharat/rocks-patch/pull/8
