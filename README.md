# WAOSVersion

Experimental WhatsApp-only OS-version compatibility tweak for rootless iOS 16.3 (arm64). Version 0.2.0. Target: WhatsApp 26.32.75. Reports iOS 27.2.1 (24B156) through candidate version getters; does not change the WhatsApp app version or system files.

The project distinguishes version values from feature-availability checks and warning/status identifiers. It does not alter account data, suppress warning flags, patch iOS vulnerabilities, or establish that the service accepts any reported value. No guarantee of continued login. Untested on a physical device. Back up chats and uninstall the tweak if it causes problems.

Build: `make package THEOS_PACKAGE_SCHEME=rootless FINALPACKAGE=1` using Theos and an iOS SDK. GitHub Actions builds a package artifact on pushes and manual dispatch.

Diagnostics: look for WAOSVersion messages in the device log; these indicate which local hooks were actually called, not server acceptance.
