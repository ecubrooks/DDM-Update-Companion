#!/bin/zsh

# Jamf Extension Attribute: When did the app most recently see an applicable update?
# Expected result: the last-observed time in ISO 8601 UTC format, for example 2026-12-06T18:50:00Z, or Never.
console_user=$(/usr/bin/stat -f '%Su' /dev/console)
if [[ -z "$console_user" || "$console_user" == "root" || "$console_user" == "loginwindow" ]]; then
    echo '<result>No logged-in user</result>'
    exit 0
fi

plist="/Users/$console_user/Library/Application Support/DDMUpdateCompanion/diagnostics.plist"
value=$(/usr/libexec/PlistBuddy -c 'Print :LastObservedAt' "$plist" 2>/dev/null)
if [[ -n "$value" ]]; then
    echo "<result>$value</result>"
else
    echo '<result>Never</result>'
fi
