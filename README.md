# Notch

A small macOS app that lives in the notch.

- **Beside the notch:** what your Claude Code sessions are doing, most urgent first.
- **Ask:** press ⇧⌥Space and talk, or type. It answers, sets timers, adds reminders and events, opens apps and pages,
  controls music and volume, searches the web, and runs your shortcuts. Esc closes it.
- **Hover:** the notch grows to show every session, plus memory, CPU, disk, network and battery.

Written in Swift with no dependencies. Uses Liquid Glass on macOS 26 and the standard material on macOS 14 and 15.

## Install

Needs Xcode 26 or its command line tools.

    scripts/build-app.sh --install

Then hover over the notch and click **Connect Claude Code**. That adds hooks to `~/.claude/settings.json`
(your previous file is kept as `settings.json.notch-backup`). It needs Claude Code 2.1.335 or later.
Sessions that were already open show up after you restart them.

Right-click the panel to open at login, disconnect Claude Code or quit.

macOS asks for permission the first time you use the microphone, calendar, reminders or music. It asks again after
each rebuild, because the app isn't signed with a developer certificate.

## How it works

Claude Code runs `Notch hook` on each event. That updates one file per session in `~/.notch/sessions`, which the app watches.
Session status never leaves your Mac.

The assistant is Claude Code itself (Haiku), started in the background with your existing sign-in, so questions count
towards your Claude usage. It gets web search and the fixed list of actions in `AssistantTool.swift`: no shell and no file
access. It asks before running a shortcut, and before opening a page once web results are in the conversation.
Speech is turned into text on your Mac when your language supports it, and by Apple otherwise. Your questions, and
anything an action returns such as calendar events, go to Claude.

## Known limits

- There's no wake word. Listening starts only with the shortcut or the microphone button.
- Only sessions running on this Mac appear, not cloud ones.
- After you approve a command, the session says "Wants to use…" until that command finishes. Claude Code doesn't report the approval itself.

## Develop

`NotchCore` holds the logic and tests and also builds on Linux (`swift test`). `Notch` is the app.
GitHub Actions runs the tests, builds the app on a Mac for each push and saves it with screenshots.
