from pathlib import Path
import plistlib
r=Path(__file__).resolve().parents[1]
s=(r/'Tweak.m').read_text(); c=s.split('__attribute__((constructor))',1)[1]
gate=c.index('if (!settings || !anyHook)')
end=c.index('return;',gate)
for token in ('NSDictionary *profile=', 'NSProcessInfo.processInfo', 'prepareSystemVersionSnapshot();', 'installPayloadHooks();', 'installFunction('):
    assert end<c.index(token), token
assert 'callStackSymbols' not in s and 'callStackReturnAddresses' not in s
diagnostics=s.split('static void runDiagnostics(void) {',1)[1].split('__attribute__((constructor))',1)[0]
for forbidden in ('sysctlbyname(', 'sysctl(', 'UIDevice.', 'NSProcessInfo.', 'fopen(', 'propertyListWithData:'):
    assert forbidden not in diagnostics, forbidden
assert '[settings isKindOfClass:NSDictionary.class] &&' in (r/'WASettings.h').read_text()
p=plistlib.loads((r/'layout/Library/Application Support/WAOSVersion/DefaultSettings.plist').read_bytes())
assert len([k for k in p if k.startswith('Hook')])==24
assert all(v is True for k,v in p.items() if k.startswith('Hook'))
print('Fail-closed settings and early all-OFF exit: PASS')
