property priorityEnabled : true
property highColorName : "red"
property lowColorName : "gray"

if application "Mail" is not running then return "off"

set cutoff to (current date) - 2 * days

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
	if my priorityEnabled then
		set recent to messages of inbox whose flagged status is false and date received > cutoff
		repeat with msg in recent
			set wanted to my priorityWanted(msg)
			if background color of msg is not wanted then
				set background color of msg to wanted
				set n to n + 1
			end if
		end repeat
	end if
	set colored to messages of inbox whose flagged status is false and background color is not none
	repeat with msg in colored
		set wanted to none
		if my priorityEnabled then set wanted to my priorityWanted(msg)
		if background color of msg is not wanted then
			set background color of msg to wanted
			set n to n + 1
		end if
	end repeat
	return "changed=" & n
end tell

on headerText(msg, headerName)
	tell application "Mail"
		try
			return content of header headerName of msg
		end try
	end tell
	return missing value
end headerText

on priorityWanted(msg)
	set level to my priorityLevel(my headerText(msg, "X-Priority"), my headerText(msg, "Importance"), my headerText(msg, "X-MSMail-Priority"))
	if level is "high" then return my colorNamed(my highColorName)
	if level is "low" then return my colorNamed(my lowColorName)
	tell application "Mail" to return none
end priorityWanted

on colorNamed(colorName)
	tell application "Mail"
		if colorName is "red" then return red
		if colorName is "orange" then return orange
		if colorName is "yellow" then return yellow
		if colorName is "green" then return green
		if colorName is "blue" then return blue
		if colorName is "purple" then return purple
		if colorName is "gray" then return gray
		return none
	end tell
end colorNamed

on priorityLevel(xPriority, importance, msPriority)
	if xPriority is not missing value then
		ignoring case
			if xPriority begins with "1" or xPriority begins with "2" then return "high"
			if xPriority begins with "4" or xPriority begins with "5" then return "low"
		end ignoring
	end if
	if importance is not missing value then
		ignoring case
			if importance contains "high" then return "high"
			if importance contains "low" then return "low"
		end ignoring
	end if
	if msPriority is not missing value then
		ignoring case
			if msPriority contains "high" then return "high"
			if msPriority contains "low" then return "low"
		end ignoring
	end if
	return "normal"
end priorityLevel
