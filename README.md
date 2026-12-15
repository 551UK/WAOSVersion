# WAOSVersion for RootHide

Experimental RootHide build for iOS 15.1 and later. The standard rootless build stays on main.

Download the **WAOSVersion-roothide** artifact from [branch builds](https://github.com/551UK/WAOSVersion/actions?query=branch%3Aroothide). Extract and install the iphoneos-arm64e DEB directly. It uses the same package ID as the standard edition. Install only one edition.

Enable tweak injection for Settings and WhatsApp in your RootHide environment, including WhatsApp Business if used. Open Settings → WAOSVersion. Fully quit and reopen WhatsApp after changes. Respring after changing the master switch.

To check synchronisation, enable diagnostics, reopen WhatsApp, then return to Settings and view results. Change one active hook, relaunch and check the new report. Check each app separately. RootHide stores its own preferences, so review your settings when switching editions.
