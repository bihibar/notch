# Notch

A small macOS app that lives in the notch. It shows what your coding agents are doing, types what you say, and answers questions.

![Notch showing a weather forecast, a day's schedule and a week in numbers](docs/notch.jpg)

**Needs** a Mac with Apple silicon and macOS 14 or later. Dictation, calls and open-ended conversation need macOS 26. On a
display without a notch, it hides at the top edge, leans out as the pointer comes near the middle, and opens once you're on it. With several displays, it's on the one your pointer is on.

- **Beside the notch:** what your coding agents are doing, most urgent first.
- **Agents, wherever they run:** Claude Code, Codex, OpenCode, Gemini CLI, Cursor, Amp, Aider and others, in a terminal, Conductor, T3 Code, the
  Claude app or an editor. Each shows its project, the app it runs in, and whether it's working, done or needs you.
- **Dictate:** hold the 🌐 (Fn) key and talk, or press it twice and once more when you're done. What you said goes in where the cursor is, in any app. ⌃⌥V types the last one again. Correct a name it got wrong, and it writes it your way from then on; `~/.notch/words.txt` has what it learned, and takes short forms of your own.
  If no text field is selected, or an app won't take it, Notch keeps your words and shows a Copy button.
  Escape throws it away. All of it happens on your Mac. Needs macOS 26.
- **Talk:** press ⇧⌥Space, or the microphone, and speak. Your words appear as you say them, the answer replaces them as text, and it listens
  for what's next. It stays that way until you press Escape, which shows the conversation as a chat; Escape again closes it. Music pauses
  meanwhile. Voices quieter than yours are ignored.
  Say “close”, or stay silent for a minute, and it closes by itself. “Read answers aloud” in Settings speaks the answers too. Before macOS 26 it takes one question at a time.
- **Music:** whatever plays in any app, browsers included, shows beside the notch at once. Open it for the cover, pause and next.
  Several things at once each get a row, down to the browser tab; click one to go there.
- **Timers and alarms:** “five minutes for the pasta”, or “wake me up at 7”. They go to macOS's own Clock, without a window, once
  you've added two shortcuts in Notch's settings. Until then, and for alarms that repeat or are more than a day away, Notch rings itself.
- **Ask:** type instead. It answers, sets timers and alarms, adds reminders and events, finds files, controls music and
  volume, searches the web, and runs your shortcuts. Esc closes it.
- **Use any app:** "open Slack and tell Sam I'm running late". It reads the app's buttons and fields as text and works them.
  It just does what you ask, and checks first only when something is critical: deleting, paying, or a message like a resignation.
- **Direct messages:** "tell Sam I'm late" goes out in Slack or Discord, or in the chat that's open in your browser. It checks the name,
  the field and the text before it presses Return, and sends nothing if any of them is off.
- **Memory and notes:** it remembers lasting facts you mention and keeps notes, as text files you can edit (Settings > Memory).
- **Drawn answers:** where a picture says more than a sentence, the answer is one: charts, tables, timelines, steps, recipes, bills, flights, clocks, translations and
  about fifty others.
- **Weather and currencies:** asked for the weather or an amount in another currency, it gets today's real numbers.
- **Where you are:** "coffee near me", "how long to the airport" and "remind me to buy milk when I get to the shop" work as they are, with a map. It asks for your location the first time a question needs it, and never looks otherwise.
- **Running agents:** click one to read its last message and answer it from the notch, in Claude, Conductor, T3 Code, Terminal, iTerm and Ghostty. Others open.
- **Pictures and the screen:** paste, drop or pick a picture, attach the screen, or ask "what's on my screen?"
- **Your apps:** Settings > Apps has a switch for each app with agents, and a pin for the one that gets a button on the front page.
- **Conductor:** see workspaces by repository, switch with a click or by voice, and start new tasks.
- **Calls:** notices a call in any app and offers to transcribe it. Waves beside the notch move with whoever is speaking, white for you and blue for the others; hover for the words as they're said. Afterwards you get notes and a transcript that says who said
  what. Needs macOS 26.
- **Hover:** the panel comes out of the notch where your pointer is, with what's going on now. Three agents show, the rest are one click away.

Written in Swift. The app itself has no dependencies; the part that writes down calls uses FluidAudio. Uses Liquid Glass on macOS 26 and the standard material on macOS 14 and 15.

## Install

1. Download `Notch.dmg` from the [latest release](https://github.com/bihibar/notch/releases/latest), open it, and drag Notch onto Applications.
2. Open Notch. macOS stops it the first time, because the app isn't notarized by Apple.
3. Go to System Settings > Privacy & Security, scroll down, and press Open Anyway next to Notch.

The first time, Notch opens by itself with a short list: connect an AI, follow your coding agents, dictate, download the better recognizer, let it use other apps, and open at login. Each line has one button, asks for its permission only when you press it, and ticks itself once it's done. Skip any of it; Settings brings the list back.

After that, hover over the notch. To update, quit Notch in its settings and do the same with the new download. macOS then asks for its permissions again.

### Build it yourself

This takes a few minutes and needs Xcode 26 or its command line tools (`xcode-select --install`).

    git clone https://github.com/bihibar/notch.git
    cd notch
    scripts/build-app.sh --install

This puts Notch in `~/Applications` and opens it. Hover over the notch to begin. To update, run `git pull` and the script again.

## Connect an AI

Questions and call notes need Claude or ChatGPT. Notch works with the account you already have, through the program that's signed in to it, so
there's no key to paste.

1. Install [Claude Code](https://claude.com/claude-code) for Claude, or [Codex](https://developers.openai.com/codex/cli) for ChatGPT.
2. Hover over the notch and press Sign in, in the first steps or in Settings under AI.
3. Ask it something. With both connected, choose between them in the same place.

You can also have your agent do it. In Claude Code or Codex, paste:

    Read the README of github.com/bihibar/notch, then install Notch on this Mac and check that it's connected.

Timers, music and other simple requests work without either.

## Agents

It also follows your Claude Code sessions, by adding hooks to `~/.claude/settings.json` (your previous file is kept as
`settings.json.notch-backup`). That happens when you press Follow in the first steps, or turn on “Follow Claude Code” in Notch's settings, and not before. Turn it off in the same place. It needs Claude Code 2.1.335 or later.
Sessions that were already open show up after you restart them.

macOS asks for permission the first time you use the microphone, calendar, reminders or music. Using other apps needs
Accessibility, and seeing the screen or transcribing calls needs Screen & System Audio Recording, both in System Settings >
Privacy & Security. With an Apple Development certificate on the Mac, these last across rebuilds. Without one, macOS asks again after each build.

### Remove it

1. In Notch's settings, turn off “Follow Claude Code”, which takes its hooks out of `~/.claude/settings.json`. Then press Quit Notch.
2. Delete Notch from your Applications folder (`~/Applications` if you built it), and `~/.notch`, which holds your call notes, notes and memory. The speech models are in `~/Library/Application Support/Notch`.

## How it works

Claude Code runs `Notch hook` on each event. That updates one file per session in `~/.notch/sessions`, which the app watches.
Session status never leaves your Mac.

Other agents don't have to be set up. For Codex, OpenCode and T3 Code, Notch reads the files they keep anyway. Any other is found by its process, and
counts as working while its terminal keeps changing. A reply goes to the exact tab, through the terminal's own scripting, or nowhere.

The assistant is Claude Code itself (Haiku) or Codex (your account's standard model), started in the background with your existing sign-in, so questions
count towards your usage there. Neither gets your own tools or settings, and nothing is kept in their history. It gets web search and the fixed list of actions in `AssistantTool.swift`: no shell, and it can find
and open files but not read or change them. It acts without asking, except for critical steps. `AppRules` decides which those are, and Claude
can flag more; terminals, password managers and System
Settings are off limits. Your questions, pictures, and anything an action returns, such as an app's text, go to the AI you chose, which this page calls Claude from here on.

An answer that's drawn is plain text, such as `bars: Mon 4 | Tue 7`, which Notch turns into its own views. The AI can't send code or markup, and
only links to websites open. `Drawing.swift` and `Everyday.swift` list every piece.

The weather comes from [Open-Meteo](https://open-meteo.com) and exchange rates from [ExchangeRate-API](https://www.exchangerate-api.com), both without an account. They get the name of the
place or the currency, and nothing else about you. If you don't name a place, it's the city of your Mac's time zone. Places, directions and maps come from Apple Maps. Your location goes to Apple for those and, rounded to about two kilometers, to Open-Meteo for the weather. The AI gets names and distances, not coordinates.

Speech is turned into text on your Mac on macOS 26. Earlier versions may use Apple's servers for some languages.

Plain requests, such as opening an app, a timer or a direct message, are recognized on the Mac and done without Claude. For others, the text of the
window in front goes along when the request seems to be about it, so Claude can act at once. It uses the browser and tab you have open, opens a
new tab for something new, and looks facts up in the background.

What it remembers is in `~/.notch/memory.md` and goes to Claude with each conversation. Notes are in `~/.notch/notes` and go there only when
they're looked up. Passwords and card numbers are refused.

Core Audio says when an app starts or stops using sound. While one does, Notch looks once a second whether that includes the
microphone; otherwise nothing polls. An app that listens and plays is on a call; one that only listens is too if it has a meeting
open, going by its window's title. During a call Notch saves the sound of both sides, 8 KB a second, looks at most once a second at who
the call app says is talking, and transcribes both sides with Apple's recognizer. That takes about 5% of one core and is what the live
page shows. The transcript is saved as soon as you hang up, and Claude writes the notes from it right away. Meanwhile the transcript is gone over once more:

1. `CallHelper`, a program of its own, turns the sound into words ([Parakeet](https://huggingface.co/moondream/parakeet-redux)) and
   tells voices apart (pyannote), both through [FluidAudio](https://github.com/FluidInference/FluidAudio), then quits. The models
   aren't part of the app: “Understand you better”, in the first steps or in Settings, downloads them once, 231 MB. Without them, in Low Power Mode or on a hot Mac, Apple's recognizer does it.
2. The recording is deleted once it's written down. What the microphone heard of the other side is dropped, and voices get the names
   the call app showed.
3. Misheard names are compared with the people on the call, your projects and the packages they use.
4. Claude Haiku lists what was said, decided and promised, with line numbers. Whatever those lines don't support is dropped, and the
   notes are written from the rest. Only the text goes to Claude. "Keep calls on this Mac" uses Apple's on-device model instead.

Notes and transcripts are kept in `~/.notch/calls`. Tell people when you transcribe them; some places require their consent.

Conductor's local database is only read. Switching and new tasks go through its `conductor://` links.

Notch itself uses about 25 to 45 MB. While you talk to it, Claude Code runs beside it with about 50 MB more, and quits a minute after you close.
Dictating uses about 200 MB more, and a little less for the minute after, so that the next one is ready at once. That's once the models for calls are downloaded.
It leaves out “um” and what you take back: “at five, no, six” is typed as “at six”.

The glass is Apple's, with less blur than the system's setting. That uses private values; if macOS drops them, it's standard glass.

## Known limits

- macOS lets apps control only one of several things playing at once, plus Spotify and Music. The others can be shown and opened, not paused.
- Codex doesn't say when it waits for an approval, so it shows as working then. An unknown agent can't show "Needs you" either.
- There's no wake word. Listening starts only with the shortcut or the microphone button.
- Only sessions running on this Mac appear, not cloud ones.
- Conductor has no way for other apps to press Create on a new task; Notch opens the right place.
- With Bluetooth headphones, Notch listens through the Mac's own microphone, so that they go on playing at full quality. With the lid closed it uses theirs.
- Without headphones, the microphone also hears the replies. Notch filters them out by their words, which can miss.
- Voices are told apart by how loud they are. A television as loud as you is heard too, and the AI is asked to ignore what isn't meant for it.
- Tried on a MacBook Air with M4. The sizes of other notches are only simulated, so reports from other Macs are welcome.
- Transcripts tell you apart from everyone else, but not the others from each other.
- After you approve a command, the session says "Wants to use…" until that command finishes. Claude Code doesn't report the approval itself.

## Develop

`NotchCore` holds the logic and tests and also builds on Linux. `Notch` is the app, and `CallHelper` writes down calls.

    swift test              # the logic
    scripts/build-app.sh    # the app, in build/Notch.app
    scripts/build-app.sh --dmg    # a download for others, in build/Notch.dmg

GitHub Actions runs the tests and builds the app on a Mac for each push and pull request, and saves it with screenshots.

Found a bug? Open an issue with your Mac, its macOS version, and what you did. Leave out private text: Notch sees your screen and your calls.

## License

[MIT](LICENSE). [FluidAudio](https://github.com/FluidInference/FluidAudio) is under Apache 2.0. The speech models are downloaded separately and have
their own terms: [Parakeet](https://huggingface.co/moondream/parakeet-redux) and
[pyannote](https://huggingface.co/pyannote/speaker-diarization-community-1) are under CC BY 4.0.

Notch isn't made by or connected to Apple, Anthropic, OpenAI, Conductor or the other apps it works with.
