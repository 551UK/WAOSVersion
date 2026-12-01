"""Guard the two startup regressions found in the device crash report."""
from pathlib import Path
import plistlib
root=Path(__file__).resolve().parents[1]
source=(root/'Tweak.m').read_text()
# These runtime APIs realize unrelated Swift classes during dyld initialization.
for forbidden in ('objc_copyClassList(', 'objc_getClassList(', 'objc_copyClassNamesForImage('):
    assert forbidden not in source, f'Unsafe global discovery returned: {forbidden}'
constructor=source[source.index('__attribute__((constructor))'):]
gate=constructor.index('if (access(')
for operation in ('validVersion(', 'NSProcessInfo.processInfo', 'dispatch_queue_create(', 'installPayloadHooks(', 'installFunction('):
    assert gate<constructor.index(operation), f'{operation} happens before the master switch'
assert 'CFPreferencesCopyAppValue' not in source
prefs=(root/'prefs/WAPreferences.m').read_text()
assert 'WAReadSettings()' in prefs
assert 'WAReadSettings()' not in source
assert 'WAReadSettingsAtPath(startupSettingsPath,&readError)' in constructor
header=(root/'WASettings.h').read_text()
assert 'WASettingsPathForDocuments(WAProcessDocumentsDirectory())' in header
assert 'WASettingsPathForDocuments(WADocumentsDirectoryForContainer(home))' in prefs
assert 'WAProcessDocumentsDirectory() stringByAppendingPathComponent:@"WAOSVersion/diagnostics.log"' in constructor
assert 'NSHomeDirectory()' not in header
assert 'payload[@"WAOSVersionProfile"]=profile' in prefs
assert 'settings[@"WAOSVersionProfile"]' in constructor
assert 'syncSettings(WAReadSettings())' in prefs
assert 'syncSettings(saved)' in prefs
assert '[saved isEqualToDictionary:settings]' in prefs
assert '#import "WASettings.h"' in source
assert '#import "../WASettings.h"' in (root/'prefs/WAPreferences.m').read_text()
plist=plistlib.loads((root/'prefs/Resources/Root.plist').read_bytes())
assert next(x for x in plist['items'] if x.get('key')=='Enabled')['default'] is True
print('Startup safety invariants: PASS')
