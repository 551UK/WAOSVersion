# WAOSVersion

Experimental iOS version/build spoof for WhatsApp, with optional Business support. App version and expiry values are untouched.

Enabled by default. OFF physically disables the injection dylib. Respring and relaunch WhatsApp after switching. An explicit physical OFF survives upgrades.

Hooks: UIDevice, NSProcessInfo, sysctl, SystemVersion.plist reads and optional runtime-validated OS payload fields.

Normal WhatsApp diagnostics include startup, hook counts, passive hook activity and log-write responses. Business never logs. Rootless iOS 16+; compatibility and continued login are not guaranteed.

Hook Testing: 19 default-ON switches grouped into Primary hooks (direct version fields) and Additional hooks (system queries and file reads), plus all-OFF/all-ON buttons. Relaunch WhatsApp after every change. Start all OFF, then test one ON at a time; logs record the launch configuration.

The sysctlbyname replacement was removed after a reproducible startup crash. Unreadable settings disable spoofing. All-hooks-OFF skips version queries, spoof setup and diagnostic probes.
