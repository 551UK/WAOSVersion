# WAOSVersion

WAOSVersion is for people who want to keep using WhatsApp while staying on their current iOS version and keeping their jailbreak. You choose which iOS version and build number WhatsApp sees. It works on rootless jailbreaks running iOS 15.1 or later, with optional support for WhatsApp Business.

[Download the latest release (.deb)](https://github.com/551UK/WAOSVersion/releases/latest)

## Why use it?

- **Broader coverage.** A tweak that changes a single version check covers only one way WhatsApp can read your iOS version. WAOSVersion covers system queries, system files, WhatsApp’s own checks, and the version and build it reports to its servers.
- **Controls for the iOS update popup.** Four switches grouped under **Primary Hooks · iOS Update Popup** target the expiry checks that can lead to the full-screen update message. You can use these independently of version spoofing. Their effect depends on the WhatsApp build.
- **Your choice of settings.** All 38 hooks have individual on/off switches and a description of what they do. Fresh installs start with 20 primary hooks on and 18 secondary hooks off. You can change one at a time, toggle the secondary group together, or turn the whole tweak off.

## Getting started

Install the package and open **Settings → WAOSVersion** once to apply the defaults. You can use the bundled target, enter your own iOS version and build, or use **Check Latest Firmware** to look up a signed release for your iPhone. Fully close and reopen WhatsApp after changing settings. If you change the master switch, respring first.
