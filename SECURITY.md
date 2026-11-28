# Security

## Reporting a vulnerability

Please report a vulnerability privately, not in a public issue: use
**Report a vulnerability** under this repository's **Security** tab on GitHub
(a private security advisory). Say what you found, how to reproduce it, and
which app version or commit you tested. A problem in the server goes to the
[server's repository](https://github.com/reeltinee/reeltinee/security/advisories/new).

Reeltinee is maintained by one person in their spare time. Expect an answer
within about a week; a fix follows as fast as its severity warrants, and you
will be credited in the release notes unless you would rather not be.

## Supported versions

Only the latest App Store release, and `main`, get security fixes.

## What counts

The app keeps a server's sign-in in the device's keychain and talks only to the
server its user chose. Anything that leaks that sign-in, sends data anywhere
else, accepts a server it should refuse, or lets a crafted server or stream run
code or read other apps' data is in scope.
