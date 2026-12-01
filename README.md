# WAOSVersion

Experimental WhatsApp-only OS-version compatibility tweak for rootless iOS 16.3 (arm64). Version 0.2.0. Target: WhatsApp 26.32.75. Reports iOS 27.2.1 (24B156) through candidate version getters; does not change the WhatsApp app version or system files.

Diagnostics: look for WAOSVersion messages in the device log; these indicate which local hooks were actually called, not server acceptance.
