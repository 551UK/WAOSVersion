# WAOSVersion

Experimental tweak that spoofs the iOS version reported inside WhatsApp to **27.2.1 (24B156)**. Includes optional WhatsApp Business support, an enable switch, and diagnostics with optional logging for normal WhatsApp.

For rootless iOS 16+ with compatible tweak injection. Does not change WhatsApp’s app version.

## Hooks

- `UIDevice` and `NSProcessInfo` version getters
- `sysctl` / `sysctlbyname` version and build queries
- `SystemVersion.plist` parsers, file reads and CF streams
- User-agent payload: `osVersion` and `osBuildNumber`
- `WADeprecatedPlatformCutOffDate`

Disabled by default. Enable in Settings, then fully close and reopen WhatsApp.
