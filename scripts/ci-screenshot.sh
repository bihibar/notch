#!/bin/bash
# Runs the built app with a few sample sessions and photographs it closed and open.
set -euo pipefail
cd "$(dirname "$0")/.."
bin=$PWD/build/Notch.app/Contents/MacOS/Notch
mkdir -p build/shots

send() { echo "$1" | "$bin" hook; }
send '{"session_id":"a","cwd":"/x/notch","hook_event_name":"UserPromptSubmit"}'
send '{"session_id":"a","cwd":"/x/notch","hook_event_name":"PreToolUse","tool_name":"Edit","tool_input":{"file_path":"/x/NotchView.swift"}}'
send '{"session_id":"b","cwd":"/x/website","hook_event_name":"PermissionRequest","tool_name":"Bash"}'
send '{"session_id":"c","cwd":"/x/api","hook_event_name":"Stop"}'
ls ~/.notch/sessions
[ "$(ls ~/.notch/sessions/*.json | wc -l)" -eq 3 ]

# A light, busy wallpaper makes the shape and the glass visible.
swift - <<'SWIFT'
import AppKit
let size = NSSize(width: 1024, height: 768)
let image = NSImage(size: size, flipped: false) { rect in
    NSGradient(colors: [.systemTeal, .systemYellow, .systemPink])!.draw(in: rect, angle: 35)
    NSColor.white.setFill()
    for x in stride(from: 0, to: 1024, by: 64) { NSRect(x: x, y: 0, width: 12, height: 768).fill() }
    return true
}
let url = URL(fileURLWithPath: "build/wallpaper.png").absoluteURL
try NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: url)
try NSWorkspace.shared.setDesktopImageURL(url, for: NSScreen.main!, options: [:])
RunLoop.main.run(until: Date(timeIntervalSinceNow: 2))
SWIFT

open build/Notch.app
sleep 5
screencapture -x build/shots/closed.png
swift - <<'SWIFT'
import AppKit
let width = CGDisplayBounds(CGMainDisplayID()).width
CGWarpMouseCursorPosition(CGPoint(x: width / 2, y: 5))
SWIFT
sleep 6
screencapture -x build/shots/open.png
pgrep -x Notch
pkill -x Notch
swift - <<'SWIFT'
import AppKit
CGWarpMouseCursorPosition(CGPoint(x: 40, y: 600))
SWIFT

# The assistant, with a stand-in for Claude that really calls the timer tool.
mkdir -p ~/.local/bin
cp scripts/ci-fake-claude.py ~/.local/bin/claude
chmod +x ~/.local/bin/claude
open build/Notch.app --args --ask "Set a pasta timer for ten minutes"
sleep 12
screencapture -x build/shots/ask.png
pkill -x Notch
for id in a b c; do send "{\"session_id\":\"$id\",\"cwd\":\"/x\",\"hook_event_name\":\"SessionEnd\"}"; done
open build/Notch.app
sleep 3
screencapture -x build/shots/timer.png
sleep 11
screencapture -x build/shots/ringing.png

# Esc closes the assistant and typing goes back to the app underneath.
pkill -x Notch
echo "start " > build/typing.txt
open -e build/typing.txt
sleep 3
open -g build/Notch.app --args --ask "Set a pasta timer"
sleep 5
osascript -e 'tell application "System Events" to keystroke "follow-up"'
sleep 1
screencapture -x build/shots/typing.png
osascript -e 'tell application "System Events" to key code 53'
sleep 1
osascript -e 'tell application "System Events" to keystroke "back "'
sleep 1
screencapture -x build/shots/after.png
osascript -e 'tell application "System Events" to keystroke "s" using command down'
sleep 1
cat build/typing.txt
grep -qi "back" build/typing.txt
if grep -qi "follow-up" build/typing.txt; then exit 1; fi

pgrep -x Notch
grep -q "Timer started" ~/.notch/fake-claude.log
