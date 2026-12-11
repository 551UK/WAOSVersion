# HTTP user-agent iOS field (0.3.75)

Examined the supplied decrypted WhatsApp 26.46.74 arm64 SharedModules binary.
`WABuildHTTPUserAgentString` is exported at unslid address `0x19335c`.
The entry and its register-save helper consume no input arguments. It constructs
an NSString and returns through `objc_autoreleaseReturnValue`.

Relevant calls:

- `0x193368` calls `WABuildVersion` (`0x13dcac`).
- `0x193388` calls `WASystemVersion` (`0x14e540`).
- `0x193398` calls `WAUIDevicesModelName` (`0x1507d4`).
- The format at `0x4132ca0` is `%@/%@%@ %@/%@ Device/%@%@`; the app name
  at `0x4132c80` is `WhatsApp`.
- The main executable imports `WABuildHTTPUserAgentString`.

Consequently the existing inline Internal Version hook can already affect this
builder. The new independent switch rebinds imported calls to the builder, calls
the original export, then replaces only a recognized numeric `iOS/...` token.
It uses the same validated target version as the other reporting hooks. No app
version or device spoofing is added. Nil and unknown formats pass through.
Internal direct calls bypassing import slots remain outside this new hook.

Validation: executable formatter/callback/installer tests run in macOS CI, plus
the existing settings and safety checks and the rootless package build. This is
static binary analysis and host testing, not an on-device or server-acceptance test.
