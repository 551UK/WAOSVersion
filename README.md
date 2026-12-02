WAOSVersion

An experimental iOS version spoofing tweak for WhatsApp, supporting rootless jailbreaks on iOS 15.1 and above.

Includes 9 independently configurable hooks, custom firmware targeting and automatic firmware lookup. Relaunch WhatsApp after making changes.

A final release will only be considered once the tweak has been proven effective following WhatsApp's upcoming iOS compatibility restrictions.

The necessary hooks and effectiveness after WhatsApp enforces its restrictions remain unconfirmed.

The sysctlbyname runtime guard rebinds app imports. When enabled, general OS APIs retain the installed firmware; WhatsApp-specific OS reporting uses the selected target. This avoids advertising unavailable APIs to local runtime checks. Relaunch after changing it.

After upgrading from an older release, open WAOSVersion in Settings once to remove retired configuration and files.
