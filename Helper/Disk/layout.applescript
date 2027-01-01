-- Lays out the download's window in Finder, with the disk "Notch" open for writing. Finder keeps it in the disk's .DS_Store,
-- saved here as "layout". It writes that when the disk is ejected, so take it after opening the disk again. It also notes where the
-- .dmg was: overwrite that with as many other letters.
tell application "Finder" to tell disk "Notch"
	open
	set current view of container window to icon view
	set toolbar visible of container window to false
	set statusbar visible of container window to false
	set bounds of container window to {300, 200, 1000, 632}
	set options to icon view options of container window
	set arrangement of options to not arranged
	set icon size of options to 112
	set label position of options to right
	set text size of options to 10
	set background picture of options to file ".background:window.jpg"
	delay 1
	set position of item "Notch.app" to {225, 180}
	set position of item "Applications" to {475, 180}
	delay 1
	close
	delay 1
	open
	delay 2
	get {position of item "Notch.app", position of item "Applications"}
end tell
