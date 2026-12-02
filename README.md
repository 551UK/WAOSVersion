WAOSVersion

An experimental iOS version spoofing tweak for WhatsApp, supporting rootless jailbreaks on iOS 15.1 and above.

Includes 9 independently configurable hooks, custom firmware targeting, automatic firmware lookup and diagnostics. Relaunch WhatsApp after making changes.

A final release will only be considered once the tweak has been proven effective following WhatsApp's upcoming iOS compatibility restrictions.

At present, it remains unconfirmed which hooks are essential and which are redundant. Version 0.3.28 removes 15 general-purpose file access and parsing hooks to reduce compatibility risks following reports of chat freezing.

The sysctlbyname runtime guard rebinds app imports. When enabled, general OS APIs retain the installed firmware; WhatsApp-specific OS reporting uses the selected target. This avoids advertising unavailable APIs to local runtime checks. Relaunch after changing it.
