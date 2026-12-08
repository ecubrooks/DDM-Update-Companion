# Jamf Extension Attributes

Each script in this folder returns one plain-language value from the current console user's DDM Update Companion diagnostic state. Create one Jamf Pro Extension Attribute per script, set the data type to **String**, choose **Script** as the input type, and paste the complete script into Jamf. **Last Update Observed** remains available after an update is no longer active; the other update-specific values describe the current update.

The values update when Jamf inventory runs; they are not a live event stream. Use Unified Logging or a data analytics or SIEM platform for the chronological history. A result of `No logged-in user` means inventory ran at the login window, where there is no per-user Companion state to inspect. `App has not reported` means that user has not run a version of the app that writes diagnostic state.

## What each EA tells support

| Extension Attribute | Support meaning |
| --- | --- |
| Update Observed | Whether the Companion currently sees an applicable required update and, when it does, the required version. |
| First Observed | When the Companion first noticed the currently active update. This is not necessarily when Jamf sent the declaration. |
| Last Update Observed | The most recent time the Companion saw an applicable update. This remains available after the active update clears. |
| Update Deadline | The deadline currently read from local DDM state. |
| Last Reminder Shown | The most recent time the Companion displayed the current reminder window. |
| Reminder Status | The current reason a reminder is visible, deferred, outside its lead time, suppressed by quiet hours, disabled, or inactive. |
| Last User Action | The most recent recorded action, such as Remind Later, Update Now, Show Reminder, or dismissal. |

For a user who says no reminder appeared, start with Update Observed and Reminder Status. Then compare First Observed, Last Reminder Shown, and Last User Action. Those inventory values provide a quick current summary; use Unified Logging when exact event order or repeated dismissals and deferrals matter.

The app writes only sanitized support state to:

```text
~/Library/Application Support/DDMUpdateCompanion/diagnostics.plist
```

It does not include custom reminder text, support URLs, usernames, raw DDM declarations, or raw managed configuration values. Do not modify this file through Jamf.
