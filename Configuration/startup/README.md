# Managed login startup deployment

DDM Update Companion supports three administrator-managed startup methods. Choose exactly one method for each Mac.

| Method | Use | Required settings |
| --- | --- | --- |
| Built-in macOS login item | Default and vendor-neutral choice | `LaunchAtLogin = true`; `LaunchAtLoginMode = serviceManagement` |
| Jamf Pro Service Background | Jamf owns a tamper-resistant login task on supervised macOS 15 or later | `LaunchAtLogin = false`; `LaunchAtLoginMode = externalLaunchAgent` |
| Standalone LaunchAgent package | Fallback for MDM products without either managed option | `LaunchAtLogin = false`; `LaunchAtLoginMode = externalLaunchAgent` |

Do not combine these methods. The app reports **Configuration conflict — both Service Management and LaunchAgent are enabled** if the built-in login item and a managed LaunchAgent are both active.

## Required identities

| Field | Value |
| --- | --- |
| Installed path | `/Applications/DDM Update Companion.app` |
| Bundle identifier | `com.ecubrooks.DDMUpdateCompanion` |
| Signing Team ID | `9W9ZZE92D9` |
| Preference domain | `com.ecubrooks.DDMUpdateCompanion` |

Verify these values against the signed production app. A build signed by another team will not match the supplied approval profile or first-user validation.

## 1. Deploy managed preferences

Deliver these values in the `com.ecubrooks.DDMUpdateCompanion` preference domain:

```xml
<key>LaunchAtLogin</key>
<true/>
<key>LaunchAtLoginMode</key>
<string>serviceManagement</string>
```

`LaunchAtLoginMode` is a profile-only setting. Supported values are:

| Value | Use |
| --- | --- |
| `serviceManagement` | Preferred path using the app's macOS Service Management login item and the Apple managed login-item payload. |
| `externalLaunchAgent` | Fallback path using the separately deployed LaunchAgent. Set `LaunchAtLogin` to false. |

Unknown values safely fall back to `serviceManagement`. A forced MDM value takes precedence over the LaunchAgent command-line hint. The complete preference example is in `../DDMUpdateCompanion.example.mobileconfig`; the JSON schema can be used by MDM products that accept schema-driven custom preferences.

## 2. Approve the built-in login item

Upload `../DDMUpdateCompanion.service-management.mobileconfig` as a custom device profile or reproduce its Apple payload in your MDM:

| Rule field | Value |
| --- | --- |
| Payload type | `com.apple.servicemanagement` |
| Rule type | `BundleIdentifier` |
| Rule value | `com.ecubrooks.DDMUpdateCompanion` |
| Team identifier constraint | `9W9ZZE92D9` |

The device-channel payload requires user-approved MDM and auto-enables and auto-allows matching items after registration. Replace the example organization and UUIDs if required by your profile workflow.

## 3. Install and perform the first-user launch

Install the signed app at `/Applications/DDM Update Companion.app`. The project's default PKG opens the app once in an active console user's session; it does not install a LaunchAgent. Registration cannot be performed as root because it belongs to the logged-in user.

If the PKG is installed while no eligible user is logged in, deploy `bootstrap-service-management.sh` with your MDM's user-login script or policy facility. Despite its filename, this is simply a first-user launch script:

- Trigger after an eligible user logs in.
- Run once per user per Mac.
- Run after the app, managed preferences, and Service Management profile are installed.
- Retry when the script reports that no GUI user is available.

The script validates the installed app and signing team, then opens the app in the logged-in user's desktop session. The app enables its macOS login item, and macOS handles subsequent logins. For Jamf Pro, a Login-triggered policy with frequency **Once per user per computer** is one suitable implementation.

## 4. Verify

Preferences should report **Enabled via Service Management**, or temporarily **Waiting for user approval** while management state converges.

```bash
sfltool dumpbtm
codesign -dv --verbose=4 "/Applications/DDM Update Companion.app"
spctl --assess --type execute --verbose=4 "/Applications/DDM Update Companion.app"
log show --last 15m --predicate 'subsystem == "com.ecubrooks.DDMUpdateCompanion" && category == "loginItem"'
log show --last 15m --predicate 'subsystem == "com.apple.backgroundtaskmanagement" && category == "mcx"'
```

Confirm that the app appears once in System Settings > General > Login Items, starts once after logout/login, remains an accessory application without a Dock icon, and agrees with the status reported by the MDM.

## Externally managed startup

Use `../com.ecubrooks.DDMUpdateCompanion.launcher.plist` only when the Service Management payload is not preferred:

```xml
<key>LaunchAtLogin</key>
<false/>
<key>LaunchAtLoginMode</key>
<string>externalLaunchAgent</string>
```

The fallback job label is `com.ecubrooks.DDMUpdateCompanion.launcher`. Do not deploy it alongside the Service Management login item. The default installer removes both this fallback and the legacy `com.ecubrooks.DDMUpdateCompanion.agent` job during upgrades.

Install the app separately before deploying the LaunchAgent. Manage `LaunchAtLogin = false` and `LaunchAtLoginMode = externalLaunchAgent` on Macs receiving it.

### Jamf Pro Service Background

For supervised Macs on macOS 15 or later, create a ZIP containing the managed service path below and calculate its SHA-256 value for the Blueprint:

```text
Library/
└── LaunchAgents/
    └── com.ecubrooks.DDMUpdateCompanion.launcher.plist
```

Host the ZIP at a trusted HTTPS URL and enter its SHA-256 value in the Jamf Pro **Service background tasks** Blueprint component. Install `/Applications/DDM Update Companion.app` separately with the default app PKG. On Macs receiving this Blueprint, manage `LaunchAtLogin = false` and `LaunchAtLoginMode = externalLaunchAgent` so the app does not also enable its built-in login item.

Do not deploy the standalone LaunchAgent PKG and the Service background tasks Blueprint to the same Macs. Removing the Blueprint should be tested in a pilot group to confirm the managed task is unloaded and removed as expected before changing the app back to `serviceManagement` mode.
