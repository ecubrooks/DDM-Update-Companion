#!/bin/zsh

# Jamf Extension Attribute: What deadline does the app currently see?
# Expected result: the active DDM deadline in ISO 8601 UTC format, for example 2026-12-15T22:00:00Z.
console_user=$(/usr/bin/stat -f '%Su' /dev/console)
if [[ -z "$console_user" || "$console_user" == "root" || "$console_user" == "loginwindow" ]]; then
    echo '<result>No logged-in user</result>'
    exit 0
fi

plist="/Users/$console_user/Library/Application Support/DDMUpdateCompanion/diagnostics.plist"
value=$(/usr/libexec/PlistBuddy -c 'Print :Deadline' "$plist" 2>/dev/null)
if [[ -n "$value" ]]; then
    echo "<result>$value</result>"
else
    echo '<result>No active deadline</result>'
fi
