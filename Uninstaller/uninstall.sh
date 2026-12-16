#!/bin/bash
set -euo pipefail

label="com.ecubrooks.DDMUpdateCompanion.launcher"
legacy_label="com.ecubrooks.DDMUpdateCompanion.agent"
bundle_id="com.ecubrooks.DDMUpdateCompanion"
process_name="DDMUpdateCompanion"
app_path="/Applications/DDM Update Companion.app"
launch_agent="/Library/LaunchAgents/$label.plist"
legacy_launch_agent="/Library/LaunchAgents/$legacy_label.plist"
package_id="com.ecubrooks.DDMUpdateCompanion.pkg"

if [[ "$(/usr/bin/id -u)" -ne 0 ]]; then
  echo "ERROR: Run this uninstaller as root: sudo $0" >&2
  exit 1
fi

echo "Stopping DDM Update Companion..."

# Unload the agent and request a graceful quit for the active desktop user.
console_user="$(/usr/bin/stat -f '%Su' /dev/console)"
if [[ -n "$console_user" && "$console_user" != "root" && "$console_user" != "loginwindow" ]]; then
  if console_uid="$(/usr/bin/id -u "$console_user" 2>/dev/null)"; then
    domain="gui/$console_uid"
    /bin/launchctl bootout "$domain/$label" 2>/dev/null || true
    /bin/launchctl bootout "$domain/$legacy_label" 2>/dev/null || true
    /bin/launchctl asuser "$console_uid" /usr/bin/osascript \
      -e "tell application id \"$bundle_id\" to quit" 2>/dev/null || true
  fi
fi

for _ in {1..20}; do
  /usr/bin/pgrep -x "$process_name" >/dev/null 2>&1 || break
  /bin/sleep 0.25
done

if /usr/bin/pgrep -x "$process_name" >/dev/null 2>&1; then
  /usr/bin/pkill -TERM -x "$process_name" 2>/dev/null || true
fi

for _ in {1..20}; do
  /usr/bin/pgrep -x "$process_name" >/dev/null 2>&1 || break
  /bin/sleep 0.25
done

if /usr/bin/pgrep -x "$process_name" >/dev/null 2>&1; then
  /usr/bin/pkill -KILL -x "$process_name" 2>/dev/null || true
fi

echo "Removing installed files..."
/bin/rm -rf -- "$app_path"
/bin/rm -f -- "$launch_agent"
/bin/rm -f -- "$legacy_launch_agent"

if /usr/sbin/pkgutil --pkg-info "$package_id" >/dev/null 2>&1; then
  /usr/sbin/pkgutil --forget "$package_id" >/dev/null
fi

echo "DDM Update Companion was uninstalled. User preferences were preserved."
