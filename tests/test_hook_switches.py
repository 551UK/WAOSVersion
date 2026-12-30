"""Check switch coverage, defaults and installation gates."""
from pathlib import Path
import plistlib, re
root=Path(__file__).resolve().parents[1]
s=(root/'Tweak.m').read_text(); h=(root/'WASettings.h').read_text()
def page(name):
    return plistlib.loads((root/'prefs/Resources'/name).read_bytes())['items']
local=page('LocalHooks.plist')
app=page('Hooks.plist')
main=page('Root.plist')
for rows,count in ((local,13),(app,31)):
    assert sum(x['cell']=='PSSwitchCell' for x in rows)==count
    assert {x['action'] for x in rows if x['cell']=='PSButtonCell'}=={'allHooksOn','allHooksOff'}
camera=next(x for x in main if x.get('key')=='HookLegacyCamera')
assert not camera['default']
for key,detail in [('LocalEnabled','WALocalHooks'),('ApplicationEnabled','WAHooks')]:
    i=next(i for i,x in enumerate(main) if x.get('key')==key)
    assert main[i]['default'] and main[i-1]['cell']=='PSGroupCell' and main[i+1]['detail']==detail
items=[camera]+local+app
switches={x['key'] for x in items if x.get('cell')=='PSSwitchCell'}
assert len(switches)==45
defaults=plistlib.loads((root/'layout/Library/Application Support/WAOSVersion/DefaultSettings.plist').read_bytes())
ui_defaults={item['key']:item['default'] for item in items if item.get('cell')=='PSSwitchCell'}
assert ui_defaults=={key:value for key,value in defaults.items() if key.startswith('Hook')}
recommended=["HookPayloadVersion","HookPayloadBuild","HookProcessVersion","HookNamedOSBuild","HookNamedSupportVersion","HookNamedProductVersion","HookInternalVersionImport","HookWAInternalVersion","HookDeviceVersion","HookHTTPUserAgent","HookInitializationBuildExpired","HookRootBuildExpired","HookInitializationServerExpiry","HookDelegateServerExpiry","HookStoredExpiryDate","HookAppExpiryDate","HookDelegateExpiredRead","HookRootExpireAction","HookHideUpdateBanner","HookExpiryWarning","HookUpdateAlert","HookPlatformDeprecatedImport","HookPlatformDeprecated","HookDeprecationCutoffPassedImport","HookDeprecationCutoffPassed","HookDeprecationCutoffDateImport","HookDeprecationCutoffDate","HookDeprecationNagsImport","HookDeprecationNags"]+['HookNumericVersion', 'HookVersionFile', 'HookVersionURL', 'HookMetaVersion', 'HookVersionFormatter', 'HookFOALoggedOut', 'HookFOAProperties']+["HookVersionFopen","HookVersionStream","HookSwiftOSVersion"]+["HookUpdateBannerProperties","HookDropUpdateBanner"]
assert all(x['default']==(x['key'] in recommended) for x in items if x.get('cell')=='PSSwitchCell')
assert switches==set(re.findall(r'@"(Hook[A-Za-z]+)"',h))
assert switches==set(re.findall(r'@"(Hook[A-Za-z]+)"',s))
assert 'if (!key || !hookEnabled(key)) return NO;' in s
payload=s.split('static void installPayloadHooks(void) {')[1].split('static NSString *reportedWASystemVersion(void)')[0]
assert payload.index('!WAHookEnabled')<payload.index('NSClassFromString')
assert 'if (!hookEnabled(i==0?@"HookPayloadVersion":@"HookPayloadBuild")) continue;' in payload
assert 'if (hookEnabled(@"HookDeviceVersion")) installStringGetter' in s
assert 'if (hookEnabled(@"HookProcessVersion")) {' in s
assert 'HookSysctlByName' not in s and 'HookSysctlByName' not in h
assert 'runtimeGuard' not in s
assert 'installFunction("sysctlbyname"' not in s
assert 'HookNamedSysctl' not in switches and 'HookNamedSysctl' not in h
# Reject retired identifiers, not substrings of unrelated identifiers.
assert not re.search(r"\b(?:originalNamedSysctl|namedSysctl|respondNamed|namedVersion|namedBuild)\b", s)
assert 'wa_rebind_symbols(&binding,1)' in s

# Compact native sections preserve all independent switches and their defaults.
ordered=[x['key'] for x in items if x.get('cell')=='PSSwitchCell']
assert len(ordered)==len(set(ordered))==45
grouped={}
group='standalone'
grouped[group]=[]
for item in items:
    if item.get('cell')=='PSGroupCell':
        group=item['label']; grouped[group]=[]
    elif item.get('cell')=='PSSwitchCell':
        grouped[group].append(item['key'])
assert all(x.get('footerText') for x in items if x.get('cell')=='PSGroupCell')
assert {x['action'] for x in items if x.get('cell')=='PSButtonCell'}=={'allHooksOn','allHooksOff'}
root_items=plistlib.loads((root/'prefs/Resources/Root.plist').read_bytes())['items']
assert {x['key'] for x in root_items if x.get('cell')=='PSSwitchCell'}=={'Enabled','IncludeBusiness','DeviceSpecificVersion','HookLegacyCamera','LocalEnabled','ApplicationEnabled','ExtensionsEnabled'}
# Extension spoofing defaults ON so the Notification Service extension reports the same
# spoofed OS as the main app. The UI switch, the fresh-install seed, and the runtime
# helper (absent key -> on) must all agree.
ext_switch=next(x for x in root_items if x.get('key')=='ExtensionsEnabled')
assert ext_switch['default'] is True
assert defaults['ExtensionsEnabled'] is True
assert 'static inline BOOL WAExtensionsEnabled(' in h and re.search(r'WAExtensionsEnabled\(NSDictionary \*settings\)\s*\{[^}]*return YES;', h, re.S)
assert 'WAExtensionsEnabled(settings)' in s and 'WASettingBool(settings,@"ExtensionsEnabled")' not in s
assert not any(x.get('cellClass')=='WABrandCell' for x in root_items)
assert {x['detail'] for x in root_items if x.get('cell')=='PSLinkCell'}=={'WALocalHooks','WAHooks','WAStatusPage'}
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
assert [x.get('key') for x in sections['DEVICE COMPATIBILITY']]==['DeviceSpecificVersion','HookLegacyCamera']
assert sections['DEVICE COMPATIBILITY'][0]['default'] is False
assert 'edit.text=@"Edit ›";' in prefs and 'cell.accessoryView=edit;' in prefs
assert 'NSDictionary *pair=WAManualFirmware(WAReadSettings(),WABundledFirmware());' in prefs

assert 'requireRealMatch' not in s
assert 'WAVisibleFirmware' not in prefs

assert next(x for x in root_items if x.get('detail')=='WAHooks')['label']=='Application Hooks'
assert plistlib.loads((root/'prefs/Resources/Hooks.plist').read_bytes())['title']=='Application Hooks'

# Keep the two system query rows visually consistent and use one section footer.
query_rows = {x['key']: x for x in items if x.get('key') in ('HookNamedProductVersion', 'HookNamedOSBuild', 'HookNamedSupportVersion')}
assert all(row['height']==94 for row in query_rows.values())
assert 'Minimum-version checks still use the installed iOS version' in next(x['waDescription'] for x in items if x.get('key')=='HookProcessVersion')

assert 'HookCFStream' not in switches and 'CFReadStreamCreateWithFile' in s
assert 'HookCFStream' not in h

main_keys=[x.get('key') for x in root_items]
assert main_keys.index('IncludeBusiness')==main_keys.index('Enabled')+1
assert list(sections)==['GENERAL','MANUAL FIRMWARE','System-Level OS Spoofing (Local)','Application-Level OS Reporting (Network & Compatibility)','EXTENSIONS','DEVICE COMPATIBILITY','DIAGNOSTICS']
assert [x.get('key') for x in sections['GENERAL']]==['Enabled','IncludeBusiness']
assert sections['GENERAL'][1]['default'] is True
assert plistlib.loads((root/'layout/Library/Application Support/WAOSVersion/DefaultSettings.plist').read_bytes())['IncludeBusiness'] is True
assert root_items[-1]['detail']=='WAStatusPage'
assert root_items[-2]['label']=='DIAGNOSTICS'
assert len(sections['DIAGNOSTICS'])==1 and sections['DIAGNOSTICS'][0]['detail']=='WAStatusPage'
status_items=plistlib.loads((root/'prefs/Resources/Status.plist').read_bytes())['items']
assert {x['key'] for x in status_items if x.get('cell')=='PSSwitchCell'}=={'StatusDiagnostics'}
assert {x['action'] for x in status_items if x.get('cell')=='PSButtonCell'}=={'viewStatusResults','copyStatusResults','clearStatusResults'}
assert next(x for x in status_items if x.get('key')=='StatusDiagnostics')['default'] is False
assert not any('crash' in x.get('footerText','').lower() or 'freez' in x.get('footerText','').lower() for x in root_items)

assert query_rows['HookNamedSupportVersion']['label']=='iOS Support Version'
assert query_rows['HookNamedSupportVersion']['waSubtitle']=='sysctlbyname · kern.iossupportversion'

assert 'propertyForKey:@"waDescription"' in prefs
assert 'title.numberOfLines=warning.length ? 6 : (description.length ? 5 : 2);' in prefs
assert len({x['waDescription'] for x in items if x.get('cell')=='PSSwitchCell'})==45

# Every version-reporting description identifies the configured target firmware.
assert sum('target iOS' in x['waDescription'] for x in items if x.get('cell')=='PSSwitchCell')==21
non_reporting = {"HookExpiryScreen", "HookLegacyCamera", "HookInitializationBuildExpired", "HookRootBuildExpired", "HookInitializationServerExpiry", "HookDelegateServerExpiry", "HookPlatformDeprecated", "HookDeprecationCutoffPassed", "HookDeprecationCutoffDate", "HookDeprecationNags"}
non_reporting.update({"HookHideUpdateBanner","HookExpiryWarning","HookStoredExpiryDate","HookAppExpiryDate","HookDelegateExpiredRead","HookRootExpireAction","HookUpdateAlert","HookPlatformDeprecatedImport", "HookDeprecationNagsImport", "HookDeprecationCutoffDateImport", "HookDeprecationCutoffPassedImport","HookUpdateBannerProperties","HookDropUpdateBanner","HookAvailabilityGate"})
assert all(('target iOS' in x['waDescription']) == (x['key'] not in non_reporting) for x in items if x.get('cell')=='PSSwitchCell')

# Shared expiry controls are grouped after direct reporting; their popup effect is unconfirmed.
assert all('cutoff' in x['waDescription'] for x in items if 'Cutoff' in x.get('key',''))

import sys, subprocess
if sys.platform == 'darwin':
    subprocess.run([sys.executable, str(root/'tests/test_banner.py')], check=True)

assert grouped['standalone']==['HookLegacyCamera']
assert set(grouped['System-Level OS Spoofing (Local)'])=={'HookVersionFopen','HookVersionStream','HookNumericVersion','HookVersionFile','HookVersionURL','HookProcessVersion','HookDeviceVersion','HookNamedOSBuild','HookNamedSupportVersion','HookNamedProductVersion','HookUname','HookSwiftOSVersion'}
# The opt-in @available gate (the only crash-prone control) has its own section, stays
# OFF by default, and carries its warning on the switch. The section footer stays short
# (no symbol list). The safe Swift OS read lives in System-Level.
assert grouped['EXPERIMENTAL']==['HookAvailabilityGate']
gate=next(x for x in local if x.get('key')=='HookAvailabilityGate')
assert gate.get('waWarning') and 'may crash' in gate['waWarning'].lower() and gate['default'] is False
experimental_footer=next(x['footerText'] for x in local if x.get('cell')=='PSGroupCell' and x.get('label')=='EXPERIMENTAL')
assert '_availability_version_check' not in experimental_footer and len(experimental_footer)<=80
assert len(grouped['Application-Level OS Reporting (Network & Compatibility)'])==31
assert 'loadSpecifiersFromPlistName:@"LocalHooks"' in prefs
assert prefs.count('for (NSString *key in [self pageHookKeys])')==2
assert 'SecondaryHooks' not in prefs+h
assert ordered[-18:]==[k for k in recommended[10:29] if k!='HookHideUpdateBanner']
assert ordered.index('HookHideUpdateBanner')==ordered.index('HookUpdateBannerProperties')+1
assert len(re.findall(r'installAgentMethod\(@"',s))==2
print('40 hook switches, groups and defaults: PASS')
optional=re.findall(r'@"(Hook\w+)"',h.split('WAOptionalKeys(void) {')[1].split('}')[0])
assert optional[:2]==['HookMetaVersion','HookVersionFormatter'] and len(optional)==4
for index,key in enumerate(optional[2:14],2):
    line=next(line for line in s.splitlines() if key in line)
    assert line.endswith(f',1u<<{index});')
assert '[self pageHookKeys].count' in prefs

for key in ('LocalEnabled','ApplicationEnabled'):
    index=next(i for i,row in enumerate(main) if row.get('key')==key)
    assert 'footerText' not in main[index-1]
assert 'if (!main && !statusPage) {' in prefs and 'note.text=WARelaunchNote;' in prefs
setter=prefs.split('- (void)setPreferenceValue:',1)[1].split('- (void)saveManualFirmware:',1)[0]
after=setter.split('if (!verified)',1)[1]
assert 'if ([key isEqual:@"LocalEnabled"] || [key isEqual:@"ApplicationEnabled"]) {\n        [self showMessage:WARelaunchNote];' in after

# The initial table width can be zero. Only measure after UIKit lays out the table.
load=prefs.split('- (void)viewDidLoad {',1)[1].split('- (void)viewDidLayoutSubviews',1)[0]
layout=prefs.split('- (void)viewDidLayoutSubviews {',1)[1].split('- (void)viewWillAppear:',1)[0]
assert 'note sizeThatFits:' not in load
assert layout.index('[super viewDidLayoutSubviews]') < layout.index('CGRectGetWidth(table.bounds)') < layout.index('width>=200') < layout.index('note sizeThatFits:')
assert 'CGRectGetMaxY(self.versionHero.frame)+10' in layout
assert 'CGSizeMake(width,top+height+4)' in layout
assert 'if (changed) table.tableHeaderView=header;' in layout
