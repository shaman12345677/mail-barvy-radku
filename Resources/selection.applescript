property priorityEnabled : true
property highColorName : "red"
property lowColorName : "gray"

if application "Mail" is not running then return "off"

tell application "Mail"
	set changed to 0
	set sel to selection
	repeat with msg in sel
		set fIdx to flag index of msg
		set isFlagged to flagged status of msg
		set currentColor to background color of msg
		set targetColor to missing value
		if isFlagged then
			if fIdx is 0 then
				set targetColor to red
			else if fIdx is 1 then
				set targetColor to orange
			else if fIdx is 2 then
				set targetColor to yellow
			else if fIdx is 3 then
				set targetColor to green
			else if fIdx is 4 then
				set targetColor to blue
			else if fIdx is 5 then
				set targetColor to purple
			else if fIdx is 6 then
				set targetColor to gray
			end if
		else if my priorityEnabled then
			set level to my priorityLevel(my headerText(msg, "X-Priority"), my headerText(msg, "Importance"), my headerText(msg, "X-MSMail-Priority"))
			if level is "high" then
				set targetColor to my colorNamed(my highColorName)
			else if level is "low" then
				set targetColor to my colorNamed(my lowColorName)
			else
				set targetColor to none
			end if
		else
			set targetColor to none
		end if
		if targetColor is not missing value then
			if currentColor is not targetColor then
				set background color of msg to targetColor
				set changed to changed + 1
			end if
		end if
	end repeat
	if changed > 0 then
		try
			if (count of message viewers) > 0 then
				set selected messages of message viewer 1 to sel
			end if
		end try
	end if
	return "changed=" & changed
end tell

on headerText(msg, headerName)
	tell application "Mail"
		try
			return content of header headerName of msg
		end try
	end tell
	return missing value
end headerText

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
