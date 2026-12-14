from pathlib import Path
import plistlib
r=Path(__file__).resolve().parents[1]
s=(r/'Tweak.m').read_text(); c=s.split('__attribute__((constructor))',1)[1]
gate=c.index('if (!settings || !anyHook)')
end=c.index('return;',gate)
for token in ('NSDictionary *profile=', 'NSProcessInfo.processInfo', 'installPayloadHooks();', 'installFunction('):
    assert end<c.index(token), token
assert 'callStackSymbols' not in s and 'callStackReturnAddresses' not in s
assert '[settings isKindOfClass:NSDictionary.class] &&' in (r/'WASettings.h').read_text()
p=plistlib.loads((r/'layout/Library/Application Support/WAOSVersion/DefaultSettings.plist').read_bytes())
assert len([k for k in p if k.startswith('Hook')])==61
recommended=["HookPayloadVersion","HookPayloadBuild","HookProcessVersion","HookNamedOSBuild","HookNamedSupportVersion","HookNamedProductVersion","HookInternalVersionImport","HookWAInternalVersion","HookDeviceVersion","HookHTTPUserAgent","HookInitializationBuildExpired","HookRootBuildExpired","HookInitializationServerExpiry","HookDelegateServerExpiry","HookStoredExpiryDate","HookAppExpiryDate","HookDelegateExpiredRead","HookRootExpireAction","HookHideUpdateBanner","HookExpiryWarning","HookUpdateAlert","HookPlatformDeprecatedImport","HookPlatformDeprecated","HookDeprecationCutoffPassedImport","HookDeprecationCutoffPassed","HookDeprecationCutoffDateImport","HookDeprecationCutoffDate","HookDeprecationNagsImport","HookDeprecationNags"]+['HookNumericVersion', 'HookVersionFile', 'HookVersionURL', 'HookFacebookHTTP', 'HookMetaVersion', 'HookVersionFormatter', 'HookFOALoggedOut', 'HookFOAProperties', 'HookHelperFacebook', 'HookHelperLanguage', 'HookHelperWaffle', 'HookHelperSupport', 'HookHelperPita', 'HookGraphFacebook', 'HookGraphLanguage', 'HookGraphWaffle', 'HookGraphSupport', 'HookGraphPita', 'HookPromotionVersion', 'HookDailyBuildRead', 'HookDailyBuildWrite']+["HookVersionFopen","HookVersionStream"]
assert all(v==(k in recommended) for k,v in p.items() if k.startswith('Hook'))
print('Fail-closed settings and early all-OFF exit: PASS')
