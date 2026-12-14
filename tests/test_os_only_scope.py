"""Allow explicit build-expiry overrides while preventing app identity spoofing."""
from pathlib import Path
import re
source=(Path(__file__).resolve().parents[1]/'Tweak.m').read_text()
for forbidden in ('WABuildDate', 'WABuildHash', 'WABuildVersion', 'setPrimary:', 'setSecondary:', 'setTertiary:', 'setQuaternary:'):
    assert forbidden not in source, f'Non-OS behaviour found: {forbidden}'
assert 'NSArray *fields=@[@"osVersion",@"osBuildNumber"];' in source
assert 'NSArray *setters=@[@"setOsVersion:",@"setOsBuildNumber:"];' in source
# Diagnostics may read the installed app version for display; no hook may
# replace it. Keep the allowance confined to the existing read-only statement.
version_read='id appVersion=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];'
status=source.split('static void WAWriteStatus(void) {',1)[1].split('static void WAScheduleStatus(void)',1)[0]
assert version_read in status
assert source.count(version_read)==1
assert 'CFBundleShortVersionString' not in source.replace(version_read,'')
assert 'CFBundleVersion' not in source
assert 'installStringGetter(NSBundle' not in source
assert set(re.findall(r'installFunction\("([^"\n]+)"',source)) == {
    'WASystemVersion'
}
assert set(re.findall(r'NSClassFromString\(@"([^"\n]+)"',source)) == {'WAPBClientPayload_UserAgent','QPWhatsAppOSVersionFilter','WAABProperties','METATerminationReporterTerminationReportMetricData'}
adapter=source.split('static void installPayloadHooks(void) {',1)[1].split('static NSString *reportedWASystemVersion(void)',1)[0]
assert not re.search(r'\b\d+\.\d+\.\d+\b',adapter), 'Adapter must not gate on a WhatsApp version'
assert adapter.index('getterType[0]') < adapter.index('class_replaceMethod')
assert 'property_getAttributes' in adapter and 'method_getArgumentType' in adapter
print('OS reporting and explicit expiry hook scope and optional adapter guards: PASS')

assert 'iphone_jailbroken' not in source

# The stream hook associated with chat freezes must remain absent.
for forbidden in ("CFReadStreamCreateWithFile", "HookCFStream", "originalFileStream", "fileStream("):
    assert forbidden not in source, forbidden
