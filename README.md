WAOSVersion

[Download latest release (.deb)](https://github.com/551UK/WAOSVersion/releases/latest)

An experimental iOS version spoofing tweak for WhatsApp, supporting rootless jailbreaks on iOS 15.1 and above.

Includes 34 configurable controls, including four experimental OS deprecation controls, custom firmware targeting and automatic firmware lookup. Open the tweak’s Settings once after installing to apply its configuration, then relaunch WhatsApp after changes.

The OS Deprecation Protection section targets the platform deprecation checks identified in WhatsApp 26.32.75. Two of its exports share one implementation on that version. Effectiveness against the full-screen restriction remains unconfirmed.

Runtime Guard preserves installed iOS values for local compatibility; WhatsApp-specific reporting uses the selected firmware.

Experimental Version Reporting adds three opt-in controls for named product-version and build queries and the WhatsApp internal version import. The named queries require Runtime Guard off. No diagnostics or logging are included. These additions have not been verified to remove the unsupported-OS screen.

A final release will only be considered once the tweak has been proven effective following WhatsApp's upcoming iOS compatibility restrictions.

The necessary hooks and effectiveness after WhatsApp enforces its restrictions remain unconfirmed.

Experimental Build Expiry adds four independent, default-off overrides for the two setBuildExpiredByServer methods and two isBuildExpired methods. They respect the master injection switch and optional Business scope, and work without firmware spoofing enabled. Relaunch after changes. Removing an expiry screen does not establish that authentication or messaging works; device verification is still required.
