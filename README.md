# WAOSVersion

WhatsApp and optional WhatsApp Business iOS version reporting for rootless iOS 16 (arm64). Version 0.3.1.
Reports **iOS 27.2.1 (24B156)**, verified against [Apple's release listing](https://developer.apple.com/news/releases/release-20261109b/) on 1 December 2026. The profile is bundled locally; it does not automatically track future releases.

## Settings

Open **Settings → WAOSVersion**. Enabled defaults to on. Fully close WhatsApp in the app switcher and reopen it after changing Enabled. Disabled starts without installing version hooks. **Include WhatsApp Business** defaults to off and also requires the master Enabled switch. Fully close and reopen Business after changing either switch. Logging, diagnostic notifications, and the Settings log viewer apply to normal WhatsApp only; Business never writes a diagnostic log.

**Diagnostics** contains the Logging switch (off by default), Run Diagnostic Snapshot, View Log, Open Log Location in Filza, and Copy Full Log Path. Turn logging on, open WhatsApp, reproduce the update warning, then read the log. Logging changes are delivered live; suspended apps receive changes when they resume or relaunch.

Logs are in WhatsApp's data container at `Documents/WAOSVersion/diagnostics.log`. The Settings page resolves the container automatically. Logs rotate at approximately 512 KB and retain one previous file. No messages, account identifiers, authentication tokens, or network bodies are logged.

- `INSTALL`: whether a hook was installed, failed or unavailable.
- `PROBE`: diagnostic self-tests; these are not app-originated calls.
- `HIT`: first observed call per hook since logging was enabled. Calls from frameworks in WhatsApp's process are included.

## Coverage and limits

Covers `UIDevice.systemVersion`, the string and numeric `NSProcessInfo` version getters, `sysctlbyname` and resolved `sysctl` MIBs for `kern.osproductversion`/`kern.osversion`, recognized system-version dictionaries through the CF and Foundation data plist parsers, and type-checked `currentDeviceSystemVersion` Objective-C methods present at startup in WhatsApp images.

API availability checks deliberately retain the real installed OS version. Other apps and on-disk system files are unchanged. The tweak does **not** spoof WhatsApp's app version. It does not claim to cover every possible version source: direct file reads, other plist entry points, MobileGestalt, uname/kernel strings, late-loaded classes, internal cached values and unverified private C functions remain unproven or unhooked. `WASystemVersion` is not hooked using a guessed ABI.

A local hook hit is not proof of the value sent to WhatsApp's servers. No version spoof can guarantee avoiding account logout or server-enforced support checks. On-device testing is required.

## Build and validation

Build using Theos: `make package FINALPACKAGE=1`. Requires an iOS SDK, arm64 toolchain and PreferenceLoader. Run `python3 tests/test_sysctl_contract.py` for the actual C helper's size-only, normal, truncated, zero-length and null-length buffer cases.

WhatsApp icon artwork comes from its Apple App Store listing and belongs to WhatsApp/Meta. This tweak is unofficial.
