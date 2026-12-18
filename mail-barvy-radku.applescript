property lastFull : 0

on run
	try
		my syncMail()
	on error errMsg
		my logLine("chyba: " & errMsg)
	end try
end run

on idle
	try
		my syncMail()
	on error errMsg
		my logLine("chyba: " & errMsg)
	end try
	return 2
end idle

on syncMail()
	if application "Mail" is not running then return
	set changedSel to 0
	tell application "Mail"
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
				set level to my priorityLevel(my headerText(msg, "X-Priority"), my headerText(msg, "Importance"), my headerText(msg, "X-MSMail-Priority"))
				if level is "high" then
					set targetColor to red
				else if level is "low" then
					set targetColor to gray
				else
					set targetColor to none
				end if
			end if
			if targetColor is not missing value then
				if currentColor is not targetColor then
					set background color of msg to targetColor
					set changedSel to changedSel + 1
				end if
			end if
		end repeat
		if changedSel > 0 then
			try
				if (count of message viewers) > 0 then
					set selected messages of message viewer 1 to sel
				end if
			end try
		end if
	end tell
	set nowSec to my unixNow()
	if (nowSec - lastFull) ≥ 60 then
		set lastFull to nowSec
		set changedFull to my paintInboxMismatches()
		if changedFull > 0 then my logLine("schranka=" & changedFull)
	end if
	if changedSel > 0 then my logLine("vyber=" & changedSel)
end syncMail

on paintInboxMismatches()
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
		set recent to messages of inbox whose flagged status is false and date received > cutoff
		repeat with msg in recent
			set wanted to none
			set level to my priorityLevel(my headerText(msg, "X-Priority"), my headerText(msg, "Importance"), my headerText(msg, "X-MSMail-Priority"))
			if level is "high" then set wanted to red
			if level is "low" then set wanted to gray
			if background color of msg is not wanted then
				set background color of msg to wanted
				set n to n + 1
			end if
		end repeat
		set colored to messages of inbox whose flagged status is false and background color is not none
		repeat with msg in colored
			set wanted to none
			set level to my priorityLevel(my headerText(msg, "X-Priority"), my headerText(msg, "Importance"), my headerText(msg, "X-MSMail-Priority"))
			if level is "high" then set wanted to red
			if level is "low" then set wanted to gray
			if background color of msg is not wanted then
				set background color of msg to wanted
				set n to n + 1
			end if
		end repeat
		return n
	end tell
end paintInboxMismatches

on headerText(msg, headerName)
	tell application "Mail"
		try
			return content of header headerName of msg
		end try
	end tell
	return missing value
end headerText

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

on unixNow()
	return (do shell script "date +%s") as integer
end unixNow

on logLine(txt)
	set logPath to (POSIX path of (path to home folder)) & "Library/Logs/mail-barvy-radku.log"
	do shell script "printf '%s\\n' " & quoted form of ((current date) as text & " " & txt) & " >> " & quoted form of logPath
end logLine
