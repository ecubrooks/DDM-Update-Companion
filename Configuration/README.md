# Managed configuration

Preference domain: `com.ecubrooks.DDMUpdateCompanion`.

Customize the example mobileconfig or deploy the same keys with your MDM's custom-preferences feature. The JSON schema is available for products that support schema-driven settings, including Jamf Pro Application & Custom Settings. Deploy the app and logo separately. The settings profile does not create a DDM software update enforcement declaration.

Forced values disable their GUI controls and are never overwritten by Save. Production preferences refresh every 60 seconds; local saves trigger a refresh immediately. Display-Only Mode selection occurs at launch and requires an app restart.

For JSON import, saving the app's copied plist, and MDM upload instructions, follow the [step-by-step configuration guide](https://github.com/ecubrooks/DDM-Update-Companion/wiki/Managed-Configuration).

For Unified Logging, simple Jamf Extension Attributes, analytics or SIEM collection, and a Service Background Tasks Blueprint example, see [Logging and Diagnostics](https://github.com/ecubrooks/DDM-Update-Companion/wiki/Logging-and-Diagnostics). For the purpose and setup of each Extension Attribute, see the [EA Collection guide](EA%20Collection/README.md).

For startup choices, the managed login-item approval profile, first-user launch, Jamf Pro Service Background, and LaunchAgent fallback, see the [startup deployment guide](startup/README.md).

## Production keys

| Key | Type | Default | Meaning |
| --- | --- | --- | --- |
| `PopupEnabled` | Boolean | true | Enable automatic popups; manual Show Update Reminder remains available. |
| `PopupTitle` | String | macOS Update Required | Nonempty heading. |
| `PopupMessage` | String | A software update is required for your Mac. | Plain text; no template variables. |
| `PopupLeadDays` | Integer | 0 | 0 starts immediately; 1–365 begins that many days before the deadline. |
| `PopupPosition` | String | upperRight | Reminder-window position: `upperRight`, `upperLeft`, or `center`. The setting also applies to Preview Window. |
| `ReminderIntervalMinutes` | Integer | 60 | 1–1440 minutes when more than 24 hours remain; 60 minutes within 24 hours and 15 minutes within eight hours. |
| `HideRemindLaterButton` | Boolean | false | Hide Remind Later at the configured remaining-time threshold. |
| `HideRemindLaterButtonDays` | Integer | 0 | 0–365 days in the hide threshold. |
| `HideRemindLaterButtonHours` | Integer | 0 | 0–23 additional hours in the hide threshold. |
| `HideIconWhenInactive` | Boolean | true | Hide the icon without a pending update. |
| HidePreferences | Boolean | false | Hide the Preferences menu item; Command-comma remains available while the app or its menu is active. This does not restrict access. |
| AllowQuit | Boolean | true | Set false to grey out Quit and disable Command-Q in app menus. Does not block Force Quit, logout, or shutdown. |
| StatusDotEnabled | Boolean | false | Show a small red dot over the Software Update icon, independently of popups and deferrals. |
| StatusDotLeadDays | Integer | 0 | 0 shows immediately; 1–365 starts that many days before the deadline. |
| StatusDotFlashHours | Integer | 24 | Flash the visible dot during the final 1–8760 hours and while overdue; 0 disables flashing. Reduce Motion keeps it steady. |
| `CustomLogoPath` | String | Empty | Absolute local image path, up to 5 MB. |
| `SupportURL` | String | Empty | HTTPS help URL; empty hides the help button. |

Invalid timing values fall back to defaults. Empty title/message values use default copy. Unreadable or oversized images use the Software Update symbol. The GUI validates local input before saving.

**Copy Settings** saves and copies effective production settings as an XML preferences dictionary. It includes effective managed values for the 17 fields exposed in Preferences and omits Display-Only Mode keys and runtime state. It does not export the ten profile-only keys: the four `DisplayOnly…` keys, `HidePreferences`, `AllowQuit`, `StatusDotEnabled`, `StatusDotLeadDays`, `StatusDotFlashHours`, and `LaunchAtLoginMode`. Add those through the schema or example profile. This is not a complete mobileconfig; use your MDM's preferences payload for the domain above.

The schema and example mobileconfig contain all 23 production keys across the two production tables on this page, plus four Display-Only Mode keys. Copy Settings exports the 17 Preferences fields; the six profile-only production keys are `HidePreferences`, `AllowQuit`, `StatusDotEnabled`, `StatusDotLeadDays`, `StatusDotFlashHours`, and `LaunchAtLoginMode`. Remove keys you do not intend to enforce: a profile containing defaults still locks those preferences. Replace the example support URL and logo path, or remove them. Generate unique profile and payload UUIDs for your deployment.

## Display-Only Mode keys

| Key | Type | Default | Meaning |
| --- | --- | --- | --- |
| `DisplayOnlyModeEnabled` | Boolean | false | Select a simulated reminder provider in Debug and Release builds. Requires an app restart. |
| `DisplayOnlyRequiredVersion` | String | Automatic | Version label for the simulated update. |
| `DisplayOnlyScenario` | String | days | days, hours, minutes, dueNow, overdue, farFuture, or custom. |
| `DisplayOnlyDeadline` | String | Empty | ISO 8601 timestamp for custom, such as 2027-12-31T17:00:00Z. |

Display-Only Mode does not read, create, or enforce a DDM declaration. Its reminder title and message clearly identify the simulation. Unknown scenarios and invalid custom deadlines fall back to three days. Launch arguments `--display-only --display-only-scenario hours` provide the same mode for local testing. Disable Display-Only Mode and restart the app before live DDM testing.

## Deployment

Use your MDM's custom-preferences or custom-profile workflow. Jamf administrators can use Application & Custom Settings; other MDM products can deliver the included mobile config or equivalent Apple payloads. Avoid overlapping profiles for the same keys.

Runtime state is separate: `com.ecubrooks.DDMUpdateCompanion.state`. Do not manage that domain. It stores deferrals and the ten-minute Update Now pause.

The default installer uses the built-in macOS login item and does not install a LaunchAgent. It opens the app once for the active console user so launch at login can be enabled. When installation occurs without a logged-in user, use the MDM first-user launch described below.

The optional LaunchAgent example assumes `/Applications/DDM Update Companion.app`. Administrators that require the fallback can deploy it to `/Library/LaunchAgents` with root ownership and mode 0644. It does not install the app or managed preferences. Its label must remain `com.ecubrooks.DDMUpdateCompanion.launcher` for automatic detection.

During an upgrade, the default installer unloads and removes both `com.ecubrooks.DDMUpdateCompanion.launcher` and the legacy `com.ecubrooks.DDMUpdateCompanion.agent` job before starting the installed app. This migrates existing package installations to Service Management and prevents either agent from loading again at a later login.

## Reminder scheduling and startup

Remind Later uses ReminderIntervalMinutes while more than 24 hours remain, then 60 minutes at 24 hours and 15 minutes at eight hours. The deadline schedule overrides the configured interval. Saved deferrals are shortened at schedule boundaries, never extended by a refresh. Once overdue, the reminder cannot be deferred.

When HideRemindLaterButton is enabled, its days and hours are combined into one remaining-time threshold. For example, 1 day and 6 hours hides the button at 30 hours remaining. Both values at 0 hide it for the entire reminder lifecycle. These settings do not alter the schedule above, automatic popup presentation, or the DDM-enforced deadline.

The three related preferences are managed independently. Managing `HideRemindLaterButton` locks only the main toggle; manage `HideRemindLaterButtonDays` and `HideRemindLaterButtonHours` as well to lock the complete threshold configuration. If the managed toggle is false, the Days and Hours controls are inactive because the feature is disabled, even if either threshold value is also managed.

PopupEnabled and PopupLeadDays still govern automatic presentation. Quiet hours can suppress it; manual Show Update Reminder remains available. Preferences shows the current reminder status and deferred-until time. Reset Deferral clears both Remind Later and the Update Now pause, then rereads DDM and applies the current presentation rules.

### Startup and quiet-hours keys

Five startup and quiet-hours keys are available in Preferences and are included in Copy Settings. `LaunchAtLoginMode` is profile-only.

| Key | Type | Default | Meaning |
| --- | --- | --- | --- |
| LaunchAtLogin | Boolean | false | Register the main app through Service Management when `LaunchAtLoginMode` is `serviceManagement`. Set true for the preferred managed deployment. |
| LaunchAtLoginMode | String | serviceManagement | Startup mechanism: `serviceManagement` or `externalLaunchAgent`. Use the latter only with the separately deployed fallback agent. |
| QuietHoursEnabled | Boolean | false | Pause automatic popups during quiet hours. |
| QuietHoursStartHour | Integer | 22 | Local start hour, 0–23 inclusive. |
| QuietHoursEndHour | Integer | 8 | Local end hour, 0–23 exclusive; may cross midnight. Equal hours disable quiet hours. |
| QuietHoursUrgentOverride | Boolean | true | Ignore quiet hours in the final eight hours and while overdue. |

#### Valid launch-at-login combinations

| `LaunchAtLogin` | `LaunchAtLoginMode` | Result |
| --- | --- | --- |
| `true` | `serviceManagement` | The app registers and launches at login through macOS Service Management. Deploy the matching managed login-item approval payload. |
| `false` | `serviceManagement` | Launch at login is disabled; Service Management remains the selected mechanism if it is enabled later. |
| `false` | `externalLaunchAgent` | The separately deployed LaunchAgent owns startup; the app does not register its Service Management login item. |

Do not use `LaunchAtLogin = true` with `LaunchAtLoginMode = externalLaunchAgent`; that combination conflicts with the external LaunchAgent deployment model.

### Default managed startup

1. Install the signed app at `/Applications/DDM Update Companion.app`.
2. Manage `LaunchAtLogin = true` and `LaunchAtLoginMode = serviceManagement`.
3. Start the app once in the logged-in user's session so it can enable its macOS login item.
4. Deploy Apple's `com.apple.servicemanagement` payload through your MDM with a rule matching bundle identifier `com.ecubrooks.DDMUpdateCompanion` and the exact signing Team ID.

Preferences reports **Enabled via Service Management** when registration is enabled. If macOS reports that approval is still required, Preferences shows **Waiting for user approval**. Validate initial registration after a fresh installation before any user login, as Service Management registration is per-user and occurs after the app first runs.

### LaunchAgent fallback

Use the LaunchAgent only where the managed login-item payload is unavailable or where the MDM must own startup directly. Manage `LaunchAtLogin = false` and `LaunchAtLoginMode = externalLaunchAgent`; the required job label is `com.ecubrooks.DDMUpdateCompanion.launcher`.

When external mode is selected, the app unregisters its own Service Management item. When the known LaunchAgent is loaded, the app suppresses new Service Management registration and reports **Managed by the organization**. If both mechanisms remain active, Preferences reports **Configuration conflict — both Service Management and LaunchAgent are enabled**. The administrator with MDM system is responsible for installing, unloading, and removing the external LaunchAgent.

Do not deploy both mechanisms intentionally. When migrating from the fallback to Service Management, unload and remove the LaunchAgent before changing `LaunchAtLoginMode` to `serviceManagement`.

Completion remains based on the DDM target: the app rereads local DDM persistence every 60 seconds and compares the target version/build with the installed system. When no pending target remains, it clears the popup, dot, countdown, and saved deferral (or shows the inactive icon when configured). Removing a declaration also clears it and is not reported as proof of installation. Read errors preserve the last known pending update. This relies on softwareupdated's local persistence format.
