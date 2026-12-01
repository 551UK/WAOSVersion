## Coverage and limits

Covers `UIDevice.systemVersion`, the string and numeric `NSProcessInfo` version getters, `sysctlbyname` and resolved `sysctl` MIBs for `kern.osproductversion`/`kern.osversion`, recognized system-version dictionaries through the CF and Foundation data plist parsers, and type-checked `currentDeviceSystemVersion` Objective-C methods present at startup in WhatsApp images.

API availability checks deliberately retain the real installed OS version. Other apps and on-disk system files are unchanged. The tweak does **not** spoof WhatsApp's app version. It does not claim to cover every possible version source: direct file reads, other plist entry points, MobileGestalt, uname/kernel strings, late-loaded classes, internal cached values and unverified private C functions remain unproven or unhooked. `WASystemVersion` is not hooked using a guessed ABI.

A local hook hit is not proof of the value sent to WhatsApp's servers. No version spoof can guarantee avoiding account logout or server-enforced support checks. On-device testing is required.

