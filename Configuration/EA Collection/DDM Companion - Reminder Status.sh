#!/bin/zsh

# Jamf Extension Attribute: Why is an automatic reminder visible or suppressed?
# Expected result: a plain-language state such as Automatic reminder is active. or Deferred until 2026-12-06T20:00:00Z.
console_user=$(/usr/bin/stat -f '%Su' /dev/console)
if [[ -z "$console_user" || "$console_user" == "root" || "$console_user" == "loginwindow" ]]; then
    echo '<result>No logged-in user</result>'
    exit 0
fi

plist="/Users/$console_user/Library/Application Support/DDMUpdateCompanion/diagnostics.plist"
value=$(/usr/libexec/PlistBuddy -c 'Print :ReminderStatus' "$plist" 2>/dev/null)
if [[ -n "$value" ]]; then
    echo "<result>$value</result>"
else
    echo '<result>No required update observed</result>'
fi
