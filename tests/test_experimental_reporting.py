"""Validate individual gates and preserve the real runtime availability checks."""
from pathlib import Path
import plistlib
r=Path(__file__).resolve().parents[1]
s=(r/'Tweak.m').read_text()
h=(r/'WASettings.h').read_text()
keys=["HookNamedProductVersion","HookNamedOSBuild","HookNamedSupportVersion","HookInternalVersionImport"]
rows=plistlib.loads((r/'prefs/Resources/Hooks.plist').read_bytes())['items']
rows+=plistlib.loads((r/'prefs/Resources/LocalHooks.plist').read_bytes())['items']
for k in keys:
    assert next(x for x in rows if x.get('key')==k)['default'] is True
    assert k in h and k in s
start=s.index('static void installInternalVersionImport(')
end=s.index('__attribute__((constructor))',start)
b=s[start:end]
assert 'hookEnabled(@"HookInternalVersionImport")' in b
assert b.index('dladdr(')<b.index('wa_rebind_symbols(')
assert 'SharedModules.framework/SharedModules' in b
assert 'installInternalVersionImport();' in s
assert 'isOperatingSystemAtLeastVersion:' in s
assert 'os_upgrade_required' not in s
print('Default-on reporting controls, exact import, runtime compatibility: PASS')

