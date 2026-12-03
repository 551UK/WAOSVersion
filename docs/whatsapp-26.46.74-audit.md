# WhatsApp 26.46.74 restriction audit

Reviewed the decrypted main executable and SharedModules against WAOSVersion main 7b2737d. This is static analysis, not an on-device login test or a guarantee of server acceptance.

## Confirmed compatibility change fixed in 0.3.74

In the earlier supplied SharedModules binary, `WAIsPlatformDeprecated` and `WAShouldShowPlatformDeprecationNags` alias the normal function prologue at 0x1e3b00 (`0xa9bf7bfd`). In 26.46.74 they both resolve to 0x22b75c, whose first instruction is `B +4` (`0x14000001`). The body starts at 0x22b760 with `stp x29,x30,[sp,#-16]!; mov x29,sp`.

The existing ARM64 guard rejects unconditional branch entries, so both implementation hooks were skipped. Import rebinding still covers imported calls, but does not replace the SharedModules body. Direct calls to the body occur in `WAIsAfterDeprecatedPlatformCutoffDate` at 0x7d7f08 and `WADeprecatedPlatformCutOffDate` at 0xbbb1e0. Those functions have their own hooks, so this finding does not prove a popup bypass with every primary toggle enabled. It does prove the two implementation switches did not install as intended on this build.

The resolver now follows only the verified B +4 form, checks the complete expected prologue, and bounds reads to the loaded SharedModules __TEXT,__text section. Arbitrary jumps remain rejected. Existing target deduplication prevents double-hooking the aliased body. Existing toggles and defaults remain unchanged.

## Other paths traced

- Main executable `WADeprecationBanner.isEligible` calls the flag wrapper at 0x100539f24; wrapper 0x100539ff0 loads the `ios_deprecation_banner_enabled` selector reference at 0x10a37c9e0. The false flag branches to the false return at 0x100539fe0. Existing `HookHideUpdateBanner` replaces `isEligible`.
- SharedModules `+[WAQuickPromotionFilterTypeValuesV2 whatsAppUserHasMinimumOSVersion]` at 0x328244 returns the identifier string `whatsapp_user_has_min_os_version`, not a BOOL. Its selector reference exists at 0x468a9c0.
- `QPContextualFilterHelperV2.checkFilter:withContext:forPromotion:` consumes that identifier and selects `QPWhatsAppOSVersionFilter` at 0x326980. The filter at 0xc41a6c reads `param`, calls `WASystemVersion` at 0xc41a8c, and compares version strings numerically through `version:isSmallerThanOrEqualTo:`. `WASystemVersion` at 0x14e540 obtains `NSProcessInfo.operatingSystemVersion`. Existing version-source hooks cover these reads if installed and enabled.
- Main `WARootViewController.transitionToExpiredBuildStateIfNeeded` at 0x1002bbe94 calls `isBuildExpired`, and only a true result proceeds to state 12. Existing root expiry getter hook covers this entry.
- Main `WARootViewController.viewControllerForState:` constructs `WAExpiredBuildViewController` through the initializer call at 0x1002ac820. This remains a live full-screen UI path.

## Limits

The audit indexed Objective-C classes/categories and searched OS-deprecation/build-expiry strings in both binaries, then disassembled the relevant paths above. It has not exhaustively reconstructed all Swift control flow, every reader of WAChatManager._serverBuildExpired, every remote configuration, or every server-side rejection cause. No speculative hook was added for those unresolved areas.

## Validation

Portable regression tests cover the old prologue, the new veneer, invalid alignment, truncated section ranges, self/backward/arbitrary branches, and mismatched prologues. Full Objective-C fixture tests and packaging run in the macOS build workflow. On-device validation is still required.
