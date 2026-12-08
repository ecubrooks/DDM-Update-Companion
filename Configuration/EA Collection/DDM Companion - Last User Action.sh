#!/bin/zsh

# Jamf Extension Attribute: What was the user's last Companion reminder action?
# Expected result: an action and ISO 8601 UTC time, for example Remind Later selected at 2026-12-06T18:55:00Z, or No user action recorded.
console_user=$(/usr/bin/stat -f '%Su' /dev/console)
if [[ -z "$console_user" || "$console_user" == "root" || "$console_user" == "loginwindow" ]]; then
    echo '<result>No logged-in user</result>'
    exit 0
fi

plist="/Users/$console_user/Library/Application Support/DDMUpdateCompanion/diagnostics.plist"
value=$(/usr/libexec/PlistBuddy -c 'Print :LastUserAction' "$plist" 2>/dev/null)
if [[ -n "$value" ]]; then
    echo "<result>$value</result>"
else
    echo '<result>No user action recorded</result>'
fi
