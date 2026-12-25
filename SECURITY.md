# Security

Swoopbar can be given broad permissions: controlling windows and taking pictures of them. So reports are welcome.

## Reporting

Please do not open a public issue. Use **Report a vulnerability** on the [Security tab](https://github.com/OmerChernia/swoopbar/security).
Say which version or commit, and how to repeat it. Leave out private data. This is a project of one person, so an answer may take some days.

Only the newest commit on `main` is supported.

## What to expect of the app

- It has no networking code and no dependencies outside macOS.
- Window titles and pictures stay in memory. They are never logged or saved.
- `scripts/build-app.sh` signs with the hardened runtime, so that other programs cannot load code into the app and use
  its permissions. macOS enforces this while System Integrity Protection is on, which is the default.
- Other users of the Mac cannot read the log. Programs that run as you can read it, and the settings too.
