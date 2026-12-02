"""Check switch coverage, defaults and installation gates."""
from pathlib import Path
import plistlib, re
root=Path(__file__).resolve().parents[1]
s=(root/'Tweak.m').read_text(); h=(root/'WASettings.h').read_text()
items=plistlib.loads((root/'prefs/Resources/Hooks.plist').read_bytes())['items']
switches={x['key'] for x in items if x.get('cell')=='PSSwitchCell'}
assert len(switches)==34
experimental=['HookDelegateServerExpiry', 'HookInitializationServerExpiry', 'HookInitializationBuildExpired', 'HookRootBuildExpired']+["HookNamedProductVersion","HookNamedOSBuild","HookInternalVersionImport"]
assert all(x['default']==(x['key'] not in experimental) for x in items if x.get('cell')=='PSSwitchCell')
assert switches==set(re.findall(r'@"(Hook[A-Za-z]+)"',h))
assert switches==set(re.findall(r'@"(Hook[A-Za-z]+)"',s))
assert 'if (!key || !hookEnabled(key)) return NO;' in s
payload=s.split('static void installPayloadHooks(void) {')[1].split('static NSString *reportedWASystemVersion(void)')[0]
assert payload.index('!WAHookEnabled')<payload.index('NSClassFromString')
assert 'if (!hookEnabled(i==0?@"HookPayloadVersion":@"HookPayloadBuild")) continue;' in payload
assert 'if (hookEnabled(@"HookDeviceVersion")) installStringGetter' in s
assert 'if (hookEnabled(@"HookProcessVersionString")) installStringGetter' in s
assert 'if (hookEnabled(@"HookProcessVersion")) {' in s
assert 'HookSysctlByName' in s and 'HookSysctlByName' in h
assert 'installFunction("sysctlbyname"' not in s
assert 'HookNamedSysctl' not in switches and 'HookNamedSysctl' not in h
# Reject retired identifiers, not substrings of unrelated identifiers.
assert not re.search(r"\b(?:originalNamedSysctl|namedSysctl|respondNamed|namedVersion|namedBuild)\b", s)
assert 'wa_rebind_symbols(&binding,1)' in s
print('Thirty-four hook switches and install gates: PASS')

# Compact native sections preserve all independent switches and their defaults.
ordered=[x['key'] for x in items if x.get('cell')=='PSSwitchCell']
assert ordered[4:11]==["HookDeviceVersion","HookProcessVersionString","HookProcessVersion","HookPayloadVersion","HookPayloadBuild","HookWAInternalVersion","HookDailyOSBuild"]
assert ordered[11]=='HookSysctl'
assert [x['label'] for x in items if x.get('cell')=='PSGroupCell']==["QUICK CONTROLS","OS DEPRECATION PROTECTION","PRIMARY HOOKS","ADDITIONAL · SYSTEM QUERIES","EXPERIMENTAL · VERSION REPORTING","ADDITIONAL · PROPERTY LISTS","ADDITIONAL · FILE ACCESS","ADDITIONAL · DATA READERS","ADDITIONAL · DICTIONARY READERS","EXPERIMENTAL · BUILD EXPIRY"]
assert all(x.get('footerText') for x in items if x.get('cell')=='PSGroupCell')
assert {x['action'] for x in items if x.get('cell')=='PSButtonCell'}=={'allHooksOn','allHooksOff'}
root_items=plistlib.loads((root/'prefs/Resources/Root.plist').read_bytes())['items']
assert {x['key'] for x in root_items if x.get('cell')=='PSSwitchCell'}=={'Enabled','IncludeBusiness','DeviceSpecificVersion'}
assert not any(x.get('cellClass')=='WABrandCell' for x in root_items)
assert {x['detail'] for x in root_items if x.get('cell')=='PSLinkCell'}=={'WAHooks'}
prefs=(root/'prefs/WAPreferences.m').read_text()
assert 'table.tableHeaderView = header;' in prefs and 'CAGradientLayer' in prefs
assert 'UITableViewStyleInsetGrouped' in prefs and 'Cold Bar' not in prefs
assert 'heading.text = @"WAOSVersion";' in prefs
print('Native grouped layout, branding and all controls: PASS')

assert all(x.get('waSubtitle') and x.get('height')==62 for x in items if x.get('cell')=='PSSwitchCell')
assert {x['action'] for x in root_items if x.get('cell')=='PSButtonCell'}=={'editFirmware','checkLatestFirmware','resetFirmware'}
assert 'saveManualFirmware:' in prefs and 'WALatestSignedFirmware(json,model)' in prefs

# Manual and automatic firmware options have separate, ordered sections.
sections={}
current=None
for item in root_items:
    if item.get('cell')=='PSGroupCell':
        current=item.get('label')
        sections[current]=[]
    elif current:
        sections[current].append(item)
assert [x.get('action') for x in sections['MANUAL FIRMWARE']]==['editFirmware','checkLatestFirmware','resetFirmware']
assert [x.get('key') for x in sections['DEVICE COMPATIBILITY']]==['DeviceSpecificVersion']
assert sections['DEVICE COMPATIBILITY'][0]['default'] is False
assert 'edit.text=@"Edit ›";' in prefs and 'cell.accessoryView=edit;' in prefs
assert 'NSDictionary *pair=WAManualFirmware(WAReadSettings(),WABundledFirmware());' in prefs

assert 'requireRealMatch' not in s
assert 'WAVisibleFirmware' not in prefs

assert next(x for x in root_items if x.get('detail')=='WAHooks')['label']=='Hook Configuration'
assert plistlib.loads((root/'prefs/Resources/Hooks.plist').read_bytes())['title']=='Hook Configuration'

# Keep the two system query rows visually consistent and use one section footer.
query_rows = {x['key']: x for x in items if x.get('key') in ('HookSysctl', 'HookSysctlByName')}
assert query_rows['HookSysctl']['label'] == 'Numeric System Query'
assert query_rows['HookSysctl']['waSubtitle'] == 'sysctl'
assert query_rows['HookSysctlByName']['label'] == 'Runtime Guard'
assert query_rows['HookSysctlByName']['waSubtitle'] == 'sysctlbyname · installed iOS for local APIs'
assert query_rows['HookSysctl']['height'] == query_rows['HookSysctlByName']['height'] == 62
assert sum(x.get('cell') == 'PSGroupCell' for x in items) == 10
footer = next(x['footerText'] for x in items if x.get('label') == 'ADDITIONAL · SYSTEM QUERIES')
assert 'installed firmware' in footer and 'selected target' in footer

assert 'HookCFStream' not in switches and 'CFReadStreamCreateWithFile' not in s
assert 'HookCFStream' not in h
assert 'prepareSystemVersionSnapshot();' in s
assert 'Firmware.plist' in s
