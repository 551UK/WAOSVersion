"""Check switch coverage, defaults and installation gates."""
from pathlib import Path
import plistlib, re
root=Path(__file__).resolve().parents[1]
s=(root/'Tweak.m').read_text(); h=(root/'WASettings.h').read_text()
items=plistlib.loads((root/'prefs/Resources/Hooks.plist').read_bytes())['items']
switches={x['key'] for x in items if x.get('cell')=='PSSwitchCell'}
assert len(switches)==46
defaults=plistlib.loads((root/'layout/Library/Application Support/WAOSVersion/DefaultSettings.plist').read_bytes())
ui_defaults={item['key']:item['default'] for item in items if item.get('cell')=='PSSwitchCell'}
assert ui_defaults=={key:value for key,value in defaults.items() if key.startswith('Hook')}
recommended=["HookPayloadVersion","HookPayloadBuild","HookProcessVersion","HookNamedOSBuild","HookNamedSupportVersion","HookNamedProductVersion","HookInternalVersionImport","HookWAInternalVersion","HookDeviceVersion","HookHTTPUserAgent","HookInitializationBuildExpired","HookRootBuildExpired","HookInitializationServerExpiry","HookDelegateServerExpiry","HookStoredExpiryDate","HookAppExpiryDate","HookDelegateExpiredRead","HookRootExpireAction","HookHideUpdateBanner","HookExpiryWarning","HookUpdateAlert","HookPlatformDeprecatedImport","HookPlatformDeprecated","HookDeprecationCutoffPassedImport","HookDeprecationCutoffPassed","HookDeprecationCutoffDateImport","HookDeprecationCutoffDate","HookDeprecationNagsImport","HookDeprecationNags"]
assert all(x['default']==(x['key'] in recommended) for x in items if x.get('cell')=='PSSwitchCell')
assert switches==set(re.findall(r'@"(Hook[A-Za-z]+)"',h))
assert switches==set(re.findall(r'@"(Hook[A-Za-z]+)"',s))
assert 'if (!key || !hookEnabled(key)) return NO;' in s
payload=s.split('static void installPayloadHooks(void) {')[1].split('static NSString *reportedWASystemVersion(void)')[0]
assert payload.index('!WAHookEnabled')<payload.index('NSClassFromString')
assert 'if (!hookEnabled(i==0?@"HookPayloadVersion":@"HookPayloadBuild")) continue;' in payload
assert 'if (hookEnabled(@"HookDeviceVersion")) installStringGetter' in s
assert 'if (hookEnabled(@"HookProcessVersionString")) installStringGetter' in s
assert 'if (hookEnabled(@"HookProcessVersion")) {' in s
assert 'HookSysctlByName' not in s and 'HookSysctlByName' not in h
assert 'runtimeGuard' not in s
assert 'installFunction("sysctlbyname"' not in s
assert 'HookNamedSysctl' not in switches and 'HookNamedSysctl' not in h
# Reject retired identifiers, not substrings of unrelated identifiers.
assert not re.search(r"\b(?:originalNamedSysctl|namedSysctl|respondNamed|namedVersion|namedBuild)\b", s)
assert 'wa_rebind_symbols(&binding,1)' in s
print('Forty-six hook switches and install gates: PASS')

# Compact native sections preserve all independent switches and their defaults.
ordered=[x['key'] for x in items if x.get('cell')=='PSSwitchCell']
assert ordered[:29]==recommended
assert len(ordered)==len(set(ordered))==46
grouped={}
for item in items:
    if item.get('cell')=='PSGroupCell':
        group=item['label']; grouped[group]=[]
    elif item.get('cell')=='PSSwitchCell':
        grouped[group].append(item['key'])
assert grouped['CORE HOOKS · LOGIN PAYLOAD']==recommended[:4]
assert grouped['PRIMARY HOOKS · ADDITIONAL iOS REPORTING']==recommended[4:10]
assert grouped['PRIMARY HOOKS · FULL-SCREEN UPDATE POPUP']==recommended[10:18]
assert grouped['PRIMARY HOOKS · IN-APP UPDATE WARNINGS']==recommended[18:21]
assert grouped['PRIMARY HOOKS · iOS DEPRECATION CHECKS']==recommended[21:]
assert list(grouped)==["CORE HOOKS · LOGIN PAYLOAD","PRIMARY HOOKS · ADDITIONAL iOS REPORTING","PRIMARY HOOKS · FULL-SCREEN UPDATE POPUP","PRIMARY HOOKS · IN-APP UPDATE WARNINGS","PRIMARY HOOKS · iOS DEPRECATION CHECKS","SECONDARY HOOKS","QUICK CONTROLS"]
assert len(grouped['SECONDARY HOOKS'])==17
assert set(grouped['SECONDARY HOOKS'])==switches-set(recommended)
assert all(x.get('footerText') for x in items if x.get('cell')=='PSGroupCell')
assert {x['action'] for x in items if x.get('cell')=='PSButtonCell'}=={'allHooksOn','allHooksOff'}
root_items=plistlib.loads((root/'prefs/Resources/Root.plist').read_bytes())['items']
assert {x['key'] for x in root_items if x.get('cell')=='PSSwitchCell'}=={'Enabled','SecondaryHooks','IncludeBusiness','DeviceSpecificVersion'}
assert not any(x.get('cellClass')=='WABrandCell' for x in root_items)
assert {x['detail'] for x in root_items if x.get('cell')=='PSLinkCell'}=={'WAHooks','WAStatusPage'}
prefs=(root/'prefs/WAPreferences.m').read_text()
assert 'table.tableHeaderView = header;' in prefs and 'CAGradientLayer' in prefs
assert 'UITableViewStyleInsetGrouped' in prefs and 'Cold Bar' not in prefs
assert 'heading.text = @"WAOSVersion";' in prefs
print('Native grouped layout, branding and all controls: PASS')

assert all(x.get('waSubtitle') and x.get('waDescription') and x.get('height')==94 for x in items if x.get('cell')=='PSSwitchCell')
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
query_rows = {x['key']: x for x in items if x.get('key') in ('HookSysctl', 'HookNamedProductVersion', 'HookNamedOSBuild', 'HookNamedSupportVersion')}
assert query_rows['HookSysctl']['label'] == 'Numeric System Query'
assert query_rows['HookSysctl']['waSubtitle'] == 'sysctl'
assert all(row['height']==94 for row in query_rows.values())
assert sum(x.get('cell') == 'PSGroupCell' for x in items) == 7
footer = next(x['footerText'] for x in items if x.get('label') == 'SECONDARY HOOKS')
assert 'estimated relevance' in footer
assert 'Minimum-version checks still use the installed iOS version' in next(x['waDescription'] for x in items if x.get('key')=='HookProcessVersion')
assert grouped['SECONDARY HOOKS'][0]=='HookSysctl' and grouped['SECONDARY HOOKS'][-1]=='HookDailyOSBuild'

assert 'HookCFStream' not in switches and 'CFReadStreamCreateWithFile' not in s
assert 'HookCFStream' not in h
assert 'prepareSystemVersionSnapshot();' in s
assert 'Firmware.plist' in s

main_keys=[x.get('key') for x in root_items]
assert main_keys.index('IncludeBusiness')==main_keys.index('Enabled')+1
assert list(sections)==['GENERAL','MANUAL FIRMWARE','SECONDARY HOOKS','DEVICE COMPATIBILITY','DIAGNOSTICS']
assert [x.get('key') for x in sections['GENERAL']]==['Enabled','IncludeBusiness']
assert sections['GENERAL'][1]['default'] is True
assert plistlib.loads((root/'layout/Library/Application Support/WAOSVersion/DefaultSettings.plist').read_bytes())['IncludeBusiness'] is True
secondary=sections['SECONDARY HOOKS']
assert len(secondary)==2 and secondary[0]['key']=='SecondaryHooks' and secondary[1]['detail']=='WAHooks'
assert secondary[0]['label']=='Enable All Secondary Hooks' and secondary[0]['default'] is False
assert root_items[-1]['detail']=='WAStatusPage'
assert root_items[-2]['label']=='DIAGNOSTICS'
assert len(sections['DIAGNOSTICS'])==1 and sections['DIAGNOSTICS'][0]['detail']=='WAStatusPage'
status_items=plistlib.loads((root/'prefs/Resources/Status.plist').read_bytes())['items']
assert {x['key'] for x in status_items if x.get('cell')=='PSSwitchCell'}=={'StatusDiagnostics'}
assert {x['action'] for x in status_items if x.get('cell')=='PSButtonCell'}=={'viewStatusResults','copyStatusResults','clearStatusResults'}
assert next(x for x in status_items if x.get('key')=='StatusDiagnostics')['default'] is False
assert 'WASecondaryEnabledCount(WAReadSettings())==WASecondaryHookKeys().count' in prefs
assert next(x for x in root_items if x.get('key')=='SecondaryHooks')['height']==52
assert 'PRIMARY HOOKS' not in sections
assert [x.get('label') for x in items if x.get('cell')=='PSGroupCell'].count('CORE HOOKS · LOGIN PAYLOAD')==1
assert not any('crash' in x.get('footerText','').lower() or 'freez' in x.get('footerText','').lower() for x in root_items)

assert query_rows['HookNamedSupportVersion']['label']=='iOS Support Version'
assert query_rows['HookNamedSupportVersion']['waSubtitle']=='sysctlbyname · kern.iossupportversion'

assert 'propertyForKey:@"waDescription"' in prefs
assert 'title.numberOfLines=description.length ? 5 : 2;' in prefs
assert len({x['waDescription'] for x in items if x.get('cell')=='PSSwitchCell'})==46

# Every version-reporting description identifies the configured target firmware.
assert sum('target iOS' in x['waDescription'] for x in items if x.get('cell')=='PSSwitchCell')==27
non_reporting = {"HookInitializationBuildExpired", "HookRootBuildExpired", "HookInitializationServerExpiry", "HookDelegateServerExpiry", "HookPlatformDeprecated", "HookDeprecationCutoffPassed", "HookDeprecationCutoffDate", "HookDeprecationNags"}
non_reporting.update({"HookHideUpdateBanner","HookExpiryWarning","HookStoredExpiryDate","HookAppExpiryDate","HookDelegateExpiredRead","HookRootExpireAction","HookUpdateAlert","HookPlatformDeprecatedImport", "HookDeprecationNagsImport", "HookDeprecationCutoffDateImport", "HookDeprecationCutoffPassedImport"})
assert all(('target iOS' in x['waDescription']) == (x['key'] not in non_reporting) for x in items if x.get('cell')=='PSSwitchCell')

# Shared expiry controls are grouped after direct reporting; their popup effect is unconfirmed.
assert ordered[10:14] == ["HookInitializationBuildExpired","HookRootBuildExpired","HookInitializationServerExpiry","HookDelegateServerExpiry"]
assert all(x['default'] and 'may affect' in x['waDescription'] for x in items if x.get('key') in ordered[10:14])
assert 'effect on the iOS update popup is unconfirmed' in next(x['footerText'] for x in items if x.get('label')=='PRIMARY HOOKS · FULL-SCREEN UPDATE POPUP')
assert all('cutoff' in x['waDescription'] for x in items if 'Cutoff' in x.get('key',''))

import sys, subprocess
if sys.platform == 'darwin':
    subprocess.run([sys.executable, str(root/'tests/test_banner.py')], check=True)
