# Notch

A small macOS app that lives in the notch.

- **Beside the notch:** what your Claude Code and Conductor sessions are doing, most urgent first.
- **Ask:** press ⇧⌥Space and talk, or type. It answers, sets timers, adds reminders and events, finds files, controls music and
  volume, searches the web, and runs your shortcuts. Esc closes it.
- **Use any app:** "open Slack and tell Sam I'm running late". It reads the app's buttons and fields as text and works them.
  It asks before anything is sent, deleted or bought.
- **Pictures and the screen:** paste, drop or pick a picture, attach the screen, or ask "what's on my screen?"
- **Conductor:** see workspaces by repository, switch with a click or by voice, and start new tasks.
- **Calls:** notices a call in any app and offers to transcribe it. Afterwards you get notes and the transcript. Needs macOS 26.
- **Hover:** the notch grows to show all of it, with memory, CPU, disk, network and battery in one line.

Written in Swift with no dependencies. Uses Liquid Glass on macOS 26 and the standard material on macOS 14 and 15.

## Install

Needs Xcode 26 or its command line tools.

    scripts/build-app.sh --install

It connects to Claude Code by itself, by adding hooks to `~/.claude/settings.json` (your previous file is kept as
`settings.json.notch-backup`). Turn that off in Notch's settings, behind the gear. It needs Claude Code 2.1.335 or later.
Sessions that were already open show up after you restart them.

macOS asks for permission the first time you use the microphone, calendar, reminders or music. Using other apps needs
Accessibility, and seeing the screen or transcribing calls needs Screen & System Audio Recording, both in System Settings >
Privacy & Security. With an Apple Development certificate on the Mac, these last across rebuilds.

## How it works

Claude Code runs `Notch hook` on each event. That updates one file per session in `~/.notch/sessions`, which the app watches.
Session status never leaves your Mac.

The assistant is Claude Code itself (Haiku), started in the background with your existing sign-in, so questions count
towards your Claude usage. It gets web search and the fixed list of actions in `AssistantTool.swift`: no shell, and it can find
and open files but not read or change them. It asks before running a shortcut, and before opening a page once text from
elsewhere is in the conversation. `AppRules` decides what needs approval in other apps; terminals, password managers and System
Settings are off limits. Your questions, pictures, and anything an action returns, such as an app's text, go to Claude.

Speech is turned into text on your Mac on macOS 26. Earlier versions may use Apple's servers for some languages.

Calls are noticed through Core Audio's own notices, so nothing polls. Audio is never stored. The transcript goes to Claude for
the notes, and both are kept in `~/.notch/calls`. Tell people when you transcribe them; some places require their consent.

Conductor's local database is only read. Switching and new tasks go through its `conductor://` links.

The glass is Apple's, with less blur than the system's setting. That uses private values; if macOS drops them, it's standard glass.

## Known limits

- There's no wake word. Listening starts only with the shortcut or the microphone button.
- Only sessions running on this Mac appear, not cloud ones.
- Conductor has no way for other apps to send to an existing local chat or to press Create; Notch opens the right place.
- Transcripts tell you apart from everyone else, but not the others from each other.
- After you approve a command, the session says "Wants to use…" until that command finishes. Claude Code doesn't report the approval itself.

## Develop

`NotchCore` holds the logic and tests and also builds on Linux (`swift test`). `Notch` is the app.
GitHub Actions runs the tests, builds the app on a Mac for each push and saves it with screenshots.
