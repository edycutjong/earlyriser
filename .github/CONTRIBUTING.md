# Contributing

- Bugs in unmodified virtax belong to [virtax](https://github.com/boxd-sh/virtax/issues), not here. Check with
  `tools/source.sh --stock` whether it happens without our patches.
- Load the module only on a machine you can lose. A mistake in it takes the machine down.
- Run what your change touches before you open a pull request, on Ubuntu 26.04: `tools/ci.sh lint`, `tools/ci.sh leaks`,
  `tools/ci.sh module --quick`, `tools/ci.sh programs`. The workflows run the same commands.
- A change to the module comes with a test, and with a run of `checker/run random` that found no wrong byte.
- A patch is under the licence of the virtax files it changes, the small kernel module in `checker/asker/` under
  GPL-2.0-only, and everything else under Apache-2.0: see `REUSE.toml`.

## Commit messages and versions

The first release, `v0.1.0`, is made when `ci` first passes on `main`. After that, one is made whenever `ci` has passed
there and a commit asks for it:

| Message starts with | Version |
|---|---|
| `fix:`, `perf:`, `bench:` or `checker:` | patch |
| `feat:` | minor |
| a type with `!`, or `BREAKING CHANGE:` in the text | major; minor while the version is 0.x |
| anything else, such as `docs:`, `ci:`, `results:` | none |

`tools/next-version.sh` prints the version that the next release would get, and
`tools/release-notes.sh VERSION` its text, which is made of the commit messages.
