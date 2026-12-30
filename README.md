# Notch

A small macOS app that lives in the notch.

- **Beside the notch:** what your Claude Code and Conductor sessions are doing, most urgent first.
- **Talk:** press ⇧⌥Space, or the microphone, and speak. Your words appear as you say them, the answer replaces them as text, and it listens
  for what's next. It stays that way until you press Escape, which shows the conversation as a chat; Escape again closes it. Music pauses
  meanwhile. After a minute of silence it closes by itself. “Read answers aloud” in Settings speaks the answers too. Before macOS 26 it takes one question at a time.
- **Music:** whatever plays in any app, browsers included, shows beside the notch at once. Open it for the cover, pause and next.
- **Timers and alarms:** “five minutes for the pasta”, or “wake me up at 7”. They go to macOS's own Clock, without a window, once
  you've added two shortcuts in Notch's settings. Until then, and for alarms that repeat or are more than a day away, Notch rings itself.
- **Ask:** type instead. It answers, sets timers and alarms, adds reminders and events, finds files, controls music and
  volume, searches the web, and runs your shortcuts. Esc closes it.
- **Use any app:** "open Slack and tell Sam I'm running late". It reads the app's buttons and fields as text and works them.
  It just does what you ask, and checks first only when something is critical: deleting, paying, or a message like a resignation.
- **Direct messages:** "tell Sam I'm late" goes out in Slack or Discord, or in the chat that's open in your browser. It checks the name,
  the field and the text before it presses Return, and sends nothing if any of them is off.
- **Memory and notes:** it remembers lasting facts you mention and keeps notes, as text files you can edit (Settings > Memory).
- **Running sessions:** click one to open its chat in Claude, Conductor or the terminal. For Claude and Conductor, you can write to it from the notch.
- **Pictures and the screen:** paste, drop or pick a picture, attach the screen, or ask "what's on my screen?"
- **Conductor:** see workspaces by repository, switch with a click or by voice, and start new tasks.
- **Calls:** notices a call in any app and offers to transcribe it. Afterwards you get notes and the transcript. Needs macOS 26.
- **Hover:** the panel comes out of the notch where your pointer is, with everything on it and memory, CPU, disk, network and battery in one line.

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
and open files but not read or change them. It acts without asking, except for critical steps. `AppRules` decides which those are, and Claude
can flag more; terminals, password managers and System
Settings are off limits. Your questions, pictures, and anything an action returns, such as an app's text, go to Claude.

Speech is turned into text on your Mac on macOS 26. Earlier versions may use Apple's servers for some languages.

Plain requests, such as opening an app, a timer or a direct message, are recognized on the Mac and done without Claude. For others, the text of the
window in front goes along when the request seems to be about it, so Claude can act at once. It uses the browser and tab you have open, opens a
new tab for something new, and looks facts up in the background.

What it remembers is in `~/.notch/memory.md` and goes to Claude with each conversation. Notes are in `~/.notch/notes` and go there only when
they're looked up. Passwords and card numbers are refused.

Calls are noticed through Core Audio's own notices, so nothing polls. Audio is never stored. The transcript goes to Claude for
the notes, and both are kept in `~/.notch/calls`. Tell people when you transcribe them; some places require their consent.

Conductor's local database is only read. Switching and new tasks go through its `conductor://` links.

Notch itself uses about 25 to 45 MB. While you talk to it, Claude Code runs beside it with about 50 MB more, and quits a minute after you close.

The glass is Apple's, with less blur than the system's setting. That uses private values; if macOS drops them, it's standard glass.

## Known limits

- There's no wake word. Listening starts only with the shortcut or the microphone button.
- Only sessions running on this Mac appear, not cloud ones.
- Conductor has no way for other apps to press Create on a new task; Notch opens the right place.
- Without headphones, the microphone also hears the replies. Notch filters them out by their words, which can miss.
- Transcripts tell you apart from everyone else, but not the others from each other.
- After you approve a command, the session says "Wants to use…" until that command finishes. Claude Code doesn't report the approval itself.

## Develop

`NotchCore` holds the logic and tests and also builds on Linux (`swift test`). `Notch` is the app.
GitHub Actions runs the tests, builds the app on a Mac for each push and saves it with screenshots.
