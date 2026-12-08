#!/bin/zsh

# Jamf Extension Attribute: When did the app last display the active reminder?
# Expected result: the last display time in ISO 8601 UTC format, for example 2026-12-06T18:45:00Z, or No reminder recorded.
console_user=$(/usr/bin/stat -f '%Su' /dev/console)
if [[ -z "$console_user" || "$console_user" == "root" || "$console_user" == "loginwindow" ]]; then
    echo '<result>No logged-in user</result>'
    exit 0
fi

plist="/Users/$console_user/Library/Application Support/DDMUpdateCompanion/diagnostics.plist"
value=$(/usr/libexec/PlistBuddy -c 'Print :LastReminderShown' "$plist" 2>/dev/null)
if [[ -n "$value" ]]; then
    echo "<result>$value</result>"
else
    echo '<result>No reminder recorded</result>'
fi
