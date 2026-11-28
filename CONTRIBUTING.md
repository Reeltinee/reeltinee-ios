# Contributing

Bug reports and pull requests are welcome. Reeltinee is maintained by one person
in their spare time, so answers can take a while, and a change that widens what
the app does is best discussed in an issue before you write it.

## Reporting a bug

Say which app version, device and OS, and which server version you use, and
what you did. Take out server addresses and account names. Report a security
problem privately; see [SECURITY.md](SECURITY.md).

## Building and testing

See [README.md](README.md): Xcode, XcodeGen, `xcodegen generate`, then
`scripts/test.sh`. The tests run against a canned server inside the app, so you
need no Reeltinee server, account or signing.

## Pull requests

- Keep one change to a pull request, with tests for what it changes.
- Match the code around it: its naming, its comments, its wording.
- Say which simulators and devices you checked it on, and what you couldn't
  check (Picture in Picture and the Siri Remote need a device).
- The app stays a neutral client: no built-in servers, and no names of sources,
  services or content in the app or its listing.
- If the app starts using a server endpoint or field that older servers lack,
  raise `ServerCompat.minimumVersion` and say so.
- By contributing you agree that your contribution is licensed under the
  Apache License 2.0, like the rest of the app (section 5 of the license).
