if application "Mail" is not running then return "off"

tell application "Mail"
	set n to 0
	set batch to messages of inbox whose flag index is 0 and background color is not red
	repeat with msg in batch
		set background color of msg to red
		set n to n + 1
	end repeat
	set batch to messages of inbox whose flag index is 1 and background color is not orange
	repeat with msg in batch
		set background color of msg to orange
		set n to n + 1
	end repeat
	set batch to messages of inbox whose flag index is 2 and background color is not yellow
	repeat with msg in batch
		set background color of msg to yellow
		set n to n + 1
	end repeat
	set batch to messages of inbox whose flag index is 3 and background color is not green
	repeat with msg in batch
		set background color of msg to green
		set n to n + 1
	end repeat
	set batch to messages of inbox whose flag index is 4 and background color is not blue
	repeat with msg in batch
		set background color of msg to blue
		set n to n + 1
	end repeat
	set batch to messages of inbox whose flag index is 5 and background color is not purple
	repeat with msg in batch
		set background color of msg to purple
		set n to n + 1
	end repeat
	set batch to messages of inbox whose flag index is 6 and background color is not gray
	repeat with msg in batch
		set background color of msg to gray
		set n to n + 1
	end repeat
	set batch to messages of inbox whose flagged status is false and background color is not none
	repeat with msg in batch
		set background color of msg to none
		set n to n + 1
	end repeat
	return "changed=" & n
end tell
