"""Single manual-firmware path, truthful availability, and the Darwin/CFNetwork user-agent consistency."""
from pathlib import Path
import plistlib, re
r=Path(__file__).resolve().parents[1]
s=(r/'Tweak.m').read_text()
h=(r/'WASettings.h').read_text()
prefs=(r/'prefs/WAPreferences.m').read_text()

# Bundled default firmware is a single valid pair; the device-matching table is gone.
p=plistlib.loads((r/'layout/Library/Application Support/WAOSVersion/Profile.plist').read_bytes())
assert p['ProductVersion']=='27.2.1' and p['ProductBuildVersion']=='24B156'
assert 'DeviceFirmware' not in p

# Device matching is fully removed from the tweak, settings, prefs and tests.
for text in (s,h,prefs):
    for token in ('DeviceSpecificVersion','WADeviceFirmware','WADeviceMatchingEnabled','deviceMatching','WAProfileNoMatch'):
        assert token not in text, token
assert not (r/'tests/test_device_matching.py').exists()
assert 'No matching device firmware' not in prefs

# The single manual-firmware path feeds the shared selected pair before any hook reads it.
assert s.index('profile=WAManualFirmware(settings,profile)') < s.index('version=[profile[@"ProductVersion"] copy]')
assert 'version=[profile[@"ProductVersion"] copy]; build=[profile[@"ProductBuildVersion"] copy];' in s
assert 'strcpy(selectedVersionC,version.UTF8String); strcpy(selectedBuildC,build.UTF8String);' in s

# Version-reporting paths must share the selected firmware pair, not literals.
assert not re.search(r'@"\d+\.\d+(?:\.\d+)?"',s), 'Hardcoded iOS version in hook implementation'
assert 'NSArray *values=@[version,build];' in s
assert 'return targetVersion;' in s
assert 'return respond(selectedVersionC,out,size);' in s
# Availability is truthful by default; only the opt-in HookAvailabilityGate answers against the target OS.
assert 'NSOperatingSystemVersion availabilityRef=hookEnabled(@"HookAvailabilityGate") ? targetVersion : actual;' in s
assert 'return availabilityRef.patchVersion>=q.patchVersion;' in s
print('Shared firmware configuration and truthful API availability: PASS')

# Build toolchain and dependency floor unchanged.
for path in ('Makefile','prefs/Makefile','helper/Makefile'):
    assert 'iphone:clang:16.5:15.1' in (r/path).read_text()
assert 'firmware (>= 15.1)' in (r/'control').read_text()

# Darwin kernel release is year-aligned (iOS 27 -> Darwin 27), NOT iOS-major-1 (the old bug).
darwin=s.split('long dmajor=targetVersion.majorVersion, darwin=0;',1)[1].split('}',1)[0]
assert 'if (dmajor>=26) darwin=dmajor;' in darwin
assert 'else if (dmajor>=13 && dmajor<=18) darwin=dmajor+6;' in darwin
assert 'darwin=dmajor-1' not in s and 'darwin=major-1' not in s
assert 'snprintf(selectedDarwinC,sizeof(selectedDarwinC),"%ld.%ld.0"' in s

# The CFNetwork user-agent hook is gated, matched to the target, and touches only CFNetwork's own version.
assert 'hookEnabled(@"HookCFNetwork")' in s
assert 'CFEqual(identifier,CFSTR("com.apple.CFNetwork"))' in s
assert 'CFEqual(key,kCFBundleVersionKey)' in s
assert 'targetVersion.majorVersion==27' in s
assert s.count('CFBundleVersion')==s.count('kCFBundleVersionKey')
# kern.osrelease is served to the default user agent only when the CFNetwork switch is on.
assert '!strcmp(name,"kern.osrelease") && cfNetworkEnabled && selectedDarwinC[0]' in s
# uname's Darwin release installs under either its own switch or the CFNetwork switch.
assert 'if (hookEnabled(@"HookUname") || hookEnabled(@"HookCFNetwork"))' in s
print('Year-aligned Darwin release and gated CFNetwork user-agent spoof: PASS')

