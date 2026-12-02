"""Prevent app-version/expiry hooks from returning to the OS-only tweak."""
from pathlib import Path
import re
source=(Path(__file__).resolve().parents[1]/'Tweak.m').read_text()
for forbidden in ('WADeprecatedPlatformCutOffDate', 'WAAppExpirationDate', 'WABuildDate', 'WABuildHash', 'WABuildVersion', 'isBuildExpired', 'expireBuild', 'setPrimary:', 'setSecondary:', 'setTertiary:', 'setQuaternary:'):
    assert forbidden not in source, f'Non-OS behaviour found: {forbidden}'
assert 'NSArray *fields=@[@"osVersion",@"osBuildNumber"];' in source
assert 'NSArray *setters=@[@"setOsVersion:",@"setOsBuildNumber:"];' in source
assert 'CFBundleShortVersionString' not in source and 'CFBundleVersion' not in source
assert 'installStringGetter(NSBundle' not in source
assert set(re.findall(r'installFunction\("([^"\n]+)"',source)) == {
    'WASystemVersion','sysctl'
}
assert set(re.findall(r'NSClassFromString\(@"([^"\n]+)"',source)) == {'WAPBClientPayload_UserAgent','WamEventDaily'}
adapter=source.split('static void installPayloadHooks(void) {',1)[1].split('static NSString *reportedWASystemVersion(void)',1)[0]
assert not re.search(r'\b\d+\.\d+\.\d+\b',adapter), 'Adapter must not gate on a WhatsApp version'
assert adapter.index('getterType[0]') < adapter.index('class_replaceMethod')
assert 'property_getAttributes' in adapter and 'method_getArgumentType' in adapter
print('OS-only hook scope and optional adapter guards: PASS')

assert 'iphone_jailbroken' not in source

# Removed general-purpose file/data/parser interceptors must stay absent.
for forbidden in ("installFoundationParser(", "installFileReaders(", "installAdditionalDictionaryReaders(", "prepareSystemVersionSnapshot(", "redirectReadPath(", "rewriteFileResult(", "replaceSystemDictionary(", "originalParse", "CFReadStreamCreateWithFile"):
    assert forbidden not in source, forbidden
