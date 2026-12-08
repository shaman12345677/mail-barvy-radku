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
