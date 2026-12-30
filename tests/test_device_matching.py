from pathlib import Path
import plistlib
r=Path(__file__).resolve().parents[1]
p=plistlib.loads((r/'layout/Library/Application Support/WAOSVersion/Profile.plist').read_bytes())
models={}
for group in p['DeviceFirmware']:
    for model in group['Models']:
        assert model not in models
        models[model]=(group['ProductVersion'],group['ProductBuildVersion'])
assert models['iPhone10,3']==('16.7.16','20H392')
assert models['iPhone11,6']==('18.7.12','22H390')
assert models['iPhone12,1']==models['iPhone15,3']==('27.2.1','24B156')
root=plistlib.loads((r/'prefs/Resources/Root.plist').read_bytes())
switch=next(x for x in root['items'] if x.get('key')=='DeviceSpecificVersion')
assert switch['default'] is False and switch['cell']=='PSSwitchCell'
defaults=plistlib.loads((r/'layout/Library/Application Support/WAOSVersion/DefaultSettings.plist').read_bytes())
assert defaults['DeviceSpecificVersion'] is False
s=(r/'Tweak.m').read_text()
assert s.index('profile=WADeviceFirmware(profile,deviceModel)') < s.index('version=[profile[@"ProductVersion"] copy]')
match=s.split('profile=WADeviceFirmware(profile,deviceModel);',1)[1].split('if (!deviceMatching)',1)[0]
assert 'if (!profile)' in match and 'enabled=NO;' in match and 'return;' in match
print('Device firmware mappings, setting and initialization order: PASS')

assert s.index('profile=WAManualFirmware(settings,profile)') < s.index('version=[profile[@"ProductVersion"] copy]')

for model in ('iPhone8,1','iPhone8,2','iPhone8,4','iPhone9,1','iPhone9,2','iPhone9,3','iPhone9,4'):
    assert models[model]==('15.8.8','19H422')
for path in ('Makefile','prefs/Makefile','helper/Makefile'):
    assert 'iphone:clang:16.5:15.1' in (r/path).read_text()
assert 'firmware (>= 15.1)' in (r/'control').read_text()

# Version-reporting paths must share the selected firmware pair, not literals.
import re
assert not re.search(r'@"\d+\.\d+(?:\.\d+)?"',s), 'Hardcoded iOS version in hook implementation'
assert 'version=[profile[@"ProductVersion"] copy]; build=[profile[@"ProductBuildVersion"] copy];' in s
assert 'strcpy(selectedVersionC,version.UTF8String); strcpy(selectedBuildC,build.UTF8String);' in s
assert 'NSArray *values=@[version,build];' in s
assert 'return targetVersion;' in s
assert 'return respond(selectedVersionC,out,size);' in s
# Availability is truthful by default; only the opt-in HookAvailabilityVersion switch
# answers these gates against the target OS.
assert 'NSOperatingSystemVersion availabilityRef=hookEnabled(@"HookAvailabilityVersion") ? targetVersion : actual;' in s
assert 'return availabilityRef.patchVersion>=q.patchVersion;' in s
print('Shared firmware configuration and truthful API availability: PASS')

# Skip hardware lookup unless automatic matching is enabled.
assert s.index('if (deviceMatching) {') < s.index('sysctlbyname("hw.machine",machineBuf') < s.index('profile=WADeviceFirmware(profile,deviceModel)')
