# Notch

A small macOS app that lives in the notch.

- **Beside the notch:** what your Claude Code sessions are doing, most urgent first.
- **Hover:** the notch grows to show every session, plus memory, CPU, disk, network and battery.

Written in Swift with no dependencies. Uses Liquid Glass on macOS 26 and the standard material on macOS 14 and 15.

## Install

Needs Xcode 26 or its command line tools.

    scripts/build-app.sh --install

Then hover over the notch and click **Connect Claude Code**. That adds hooks to `~/.claude/settings.json`
(your previous file is kept as `settings.json.notch-backup`). It needs Claude Code 2.1.335 or later.
Sessions that were already open show up after you restart them.

To quit, right-click the panel. To start it at login, add it in System Settings > General > Login Items.

## How it works

Claude Code runs `Notch hook` on each event. That updates one file per session in `~/.notch/sessions`, which the app watches.
Nothing leaves your Mac.

## Known limits

- Only sessions running on this Mac appear, not cloud ones.
- After you approve a command, the session says "Wants to use…" until that command finishes. Claude Code doesn't report the approval itself.

## Develop

`NotchCore` holds the logic and tests and also builds on Linux (`swift test`). `Notch` is the app.
GitHub Actions runs the tests, builds the app on a Mac for each push and saves it with screenshots.
