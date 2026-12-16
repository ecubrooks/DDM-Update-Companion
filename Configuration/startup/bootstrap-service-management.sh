#!/bin/bash

set -u

readonly app_path="/Applications/DDM Update Companion.app"
readonly executable_path="${app_path}/Contents/MacOS/DDMUpdateCompanion"
readonly expected_bundle_id="com.ecubrooks.DDMUpdateCompanion"
readonly expected_team_id="9W9ZZE92D9"

console_user=$(/usr/bin/stat -f "%Su" /dev/console)
if [[ -z "${console_user}" || "${console_user}" == "root" || "${console_user}" == "loginwindow" || "${console_user}" == "_mbsetupuser" ]]; then
    echo "No eligible logged-in user; Service Management bootstrap deferred."
    exit 1
fi

if [[ ! -x "${executable_path}" ]]; then
    echo "DDM Update Companion is not installed at ${app_path}."
    exit 1
fi

signing_information=$(/usr/bin/codesign -dv --verbose=4 "${app_path}" 2>&1)
bundle_id=$(/usr/bin/awk -F= '/^Identifier=/{print $2; exit}' <<< "${signing_information}")
team_id=$(/usr/bin/awk -F= '/^TeamIdentifier=/{print $2; exit}' <<< "${signing_information}")

if [[ "${bundle_id}" != "${expected_bundle_id}" || "${team_id}" != "${expected_team_id}" ]]; then
    echo "Signing identity mismatch; bundle ID=${bundle_id:-missing}, Team ID=${team_id:-missing}."
    exit 1
fi

console_uid=$(/usr/bin/id -u "${console_user}")
echo "Launching DDM Update Companion for ${console_user} (uid ${console_uid}) to register its Service Management login item."
/bin/launchctl asuser "${console_uid}" /usr/bin/sudo -u "${console_user}" /usr/bin/open -gj "${app_path}"

for _ in {1..15}; do
    if /usr/bin/pgrep -u "${console_uid}" -f "${executable_path}" >/dev/null 2>&1; then
        echo "DDM Update Companion is running in the logged-in user session."
        exit 0
    fi
    /bin/sleep 1
done

echo "DDM Update Companion did not remain running after bootstrap."
exit 1
