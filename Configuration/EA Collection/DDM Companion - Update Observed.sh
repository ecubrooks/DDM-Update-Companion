#!/bin/zsh

# Jamf Extension Attribute: Does the app currently see a required update?
# Expected result: Yes — followed by the required version, for example Yes — macOS 27.1, or No required update observed.
console_user=$(/usr/bin/stat -f '%Su' /dev/console)
if [[ -z "$console_user" || "$console_user" == "root" || "$console_user" == "loginwindow" ]]; then
    echo '<result>No logged-in user</result>'
    exit 0
fi

plist="/Users/$console_user/Library/Application Support/DDMUpdateCompanion/diagnostics.plist"
if [[ ! -r "$plist" ]]; then
    echo '<result>App has not reported</result>'
    exit 0
fi

observed=$(/usr/libexec/PlistBuddy -c 'Print :UpdateObserved' "$plist" 2>/dev/null)
version=$(/usr/libexec/PlistBuddy -c 'Print :RequiredVersion' "$plist" 2>/dev/null)
if [[ "$observed" == "true" && -n "$version" ]]; then
    echo "<result>Yes — $version</result>"
else
    echo '<result>No required update observed</result>'
fi
