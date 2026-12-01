"""Guard the two startup regressions found in the device crash report."""
from pathlib import Path
import plistlib
root=Path(__file__).resolve().parents[1]
source=(root/'Tweak.m').read_text()
# These runtime APIs realize unrelated Swift classes during dyld initialization.
for forbidden in ('objc_copyClassList(', 'objc_getClassList(', 'objc_copyClassNamesForImage('):
    assert forbidden not in source, f'Unsafe global discovery returned: {forbidden}'
constructor=source[source.index('__attribute__((constructor))'):]
gate=constructor.index('if (!WASettingBool(settings,@"Enabled")) return;')
for operation in ('validVersion(', 'NSProcessInfo.processInfo', 'dispatch_queue_create(', 'installPayloadHooks(', 'installFunction('):
    assert gate<constructor.index(operation), f'{operation} happens before the master switch'
assert 'CFPreferencesCopyAppValue' not in source
assert 'WAReadSettings()' in (root/'prefs/WAPreferences.m').read_text()
assert '#import "WASettings.h"' in source
assert '#import "../WASettings.h"' in (root/'prefs/WAPreferences.m').read_text()
plist=plistlib.loads((root/'prefs/Resources/Root.plist').read_bytes())
assert next(x for x in plist['items'] if x.get('key')=='Enabled')['default'] is False
print('Startup safety invariants: PASS')
