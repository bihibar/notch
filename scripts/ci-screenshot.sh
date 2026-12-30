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

# The shortcut opens the panel over another app; Esc closes it and typing goes back to that app.
# Only reported, because it depends on the runner letting scripts press keys.
pkill -x Notch
open build/Notch.app
open -e README.md
sleep 4
osascript -e 'tell application "System Events" to key code 49 using {shift down, option down}' || true
sleep 3
screencapture -x build/shots/shortcut.png
osascript -e 'tell application "System Events" to key code 53' || true
sleep 1
osascript -e 'tell application "System Events" to keystroke "typed after closing "' || true
sleep 1
screencapture -x build/shots/after.png
pgrep -x Notch
cat ~/.notch/fake-claude.log
grep -q "Timer started" ~/.notch/fake-claude.log
[ "$(ls ~/.notch/sessions/*.json | wc -l)" -eq 3 ]
