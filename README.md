# WAOSVersion

WhatsApp wants you to update iOS. You want to keep your jailbreak. WAOSVersion lets you stay on your current firmware and choose the iOS version and build number WhatsApp sees. It also targets the full-screen “update iOS” message.

[Download WAOSVersion (.deb)](https://github.com/551UK/WAOSVersion/releases/latest) · Rootless jailbreaks on iOS 15.1 or later · WhatsApp and optional WhatsApp Business support

## What does WhatsApp see?

Say your iPhone runs iOS 16.3. With the relevant switches on, WhatsApp sees your chosen version when it asks iOS directly, reads the system version file, or calls its own version checks. My tweak can also change the iOS version and build number WhatsApp includes when it contacts its servers.

**HTTP User-Agent iOS** directly replaces the `iOS/...` field returned through imported `WABuildHTTPUserAgentString` calls. It uses your selected firmware version and preserves the app version, device model and other fields. Unknown string formats pass through unchanged. In WhatsApp 26.46.74 the original builder also calls `WASystemVersion`, so the existing Internal Version hook can affect this field indirectly. The direct switch does not cover internal calls that bypass the import table.

## What about the update screen?

Under **Primary Hooks · Full-Screen Update Popup**, four switches target the checks WhatsApp uses to mark a build as expired. That expired status can trigger the full-screen warning. You can use these switches on their own, even with version spoofing turned off. Their effect depends on the WhatsApp build.

Under **Primary Hooks · In-App Update Warnings**, the **Hide iOS Update Banner** switch checks whether the update banner is eligible to appear and also hides recognised English-language reminders in the chat list. **Hide Build Expiry Reminders** controls the separate warnings about an expiring WhatsApp build.

The popup section also has individual switches for the saved server expiry date, the app build’s expiry date, the delegate expiry check, and the main-screen expiry action. Single-button iOS update alerts have their own switch in In-App Update Warnings.

## Hook configuration

The six hook sections are Core Hooks · Login Payload, Additional iOS Reporting, Full-Screen Update Popup, In-App Update Warnings, iOS Deprecation Checks, and Secondary Hooks. The four core switches cover the reported login payload and its sources; server acceptance remains unconfirmed.

## Set it up your way

- **Start with the defaults.** On a fresh install, the 29 primary hooks are on. The 17 secondary hooks cover additional checks and start off.
- **Pick your firmware.** Use the bundled target, enter a version and build yourself, or tap **Check Latest Firmware** to look up a signed release for your model.
- **Choose exactly what runs.** Each of the 46 hooks has its own switch and a short explanation. WhatsApp Business has a separate switch if you want it to use the same settings.

**Diagnostics** has its own page in WAOSVersion settings and is off by default. Enable it, fully close and reopen WhatsApp, then return to Diagnostics → View Diagnostic Results. Copy or clear results on your iPhone. Reports include the app version, four core hook call states, startup installation observations for the eight full-screen controls, and configuration status for the remaining primary controls. Reports are captured on launch and when the app enters the background. A registered rebinding is not proof of an actual call; payload calls refer to setters. No messages, account data or payload values are recorded. Existing switch choices are preserved.

After installing, open **Settings → WAOSVersion** once, then fully close and reopen WhatsApp. Relaunch the app after changing hooks or firmware. If you change the master switch, respring first.
