"""Check switch coverage, defaults and installation gates."""
from pathlib import Path
import plistlib, re
root=Path(__file__).resolve().parents[1]
s=(root/'Tweak.m').read_text(); h=(root/'WASettings.h').read_text()
items=plistlib.loads((root/'prefs/Resources/Hooks.plist').read_bytes())['items']
switches={x['key'] for x in items if x.get('cell')=='PSSwitchCell'}
assert len(switches)==24
assert all(x['default'] is True for x in items if x.get('cell')=='PSSwitchCell')
assert switches==set(re.findall(r'@"(Hook[A-Za-z]+)"',h))
assert switches==set(re.findall(r'@"(Hook[A-Za-z]+)"',s))
assert 'if (!key || !hookEnabled(key)) return NO;' in s
assert s.count('if (!hookEnabled(keys[name])) continue;')==2
payload=s.split('static void installPayloadHooks(void) {')[1].split('static void runDiagnostics(void)')[0]
assert payload.index('!WAHookEnabled')<payload.index('NSClassFromString')
assert 'if (!hookEnabled(i==0?@"HookPayloadVersion":@"HookPayloadBuild")) continue;' in payload
assert 'if (!hookEnabled(@"HookFoundationParser")) return;' in s
assert 'if (hookEnabled(@"HookDeviceVersion")) installStringGetter' in s
assert 'if (hookEnabled(@"HookProcessVersionString")) installStringGetter' in s
assert 'if (hookEnabled(@"HookProcessVersion")) {' in s
assert 'HOOK_CONFIG' in s
assert 'HookSysctlByName' not in s and 'HookSysctlByName' not in h
assert 'installFunction("sysctlbyname"' in s
assert 'HookNamedSysctl' in switches
assert 'originalByName' not in s and 'static int byName(' not in s
print('Twenty-four hook switches and install gates: PASS')

# Presentation-only grouping must retain all individual controls.
ordered=[x['key'] for x in items if x.get('cell')=='PSSwitchCell']
assert ordered[:5]==["HookDeviceVersion","HookProcessVersionString","HookProcessVersion","HookPayloadVersion","HookPayloadBuild"]
headings=[x for x in items if x.get('cellClass')=='WASectionHeaderCell']
assert [x['label'] for x in headings]==['PRIMARY HOOKS','ADDITIONAL HOOKS']
assert all(x['cell']=='PSStaticTextCell' and x['height']>=60 and 'key' not in x for x in headings)
assert items[items.index(headings[0])+1]['key']=='HookDeviceVersion'
assert items[items.index(headings[1])+1]['key']=='HookSysctl'
prefs=(root/'prefs/WAPreferences.m').read_text()
assert '@interface WASectionHeaderCell : PSTableCell' in prefs
assert 'boldSystemFontOfSize:23.0' in prefs and 'waDivider.frame=' in prefs

assert ordered[5:7]==['HookWAInternalVersion','HookDailyOSBuild']
assert ordered.index('HookDictionaryInitFile')>ordered.index('HookSysctl')
assert ordered.index('HookDictionaryURLError')>ordered.index('HookSysctl')
