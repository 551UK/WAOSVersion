"""Ensure the shipped tweak has no logging or diagnostics implementation."""
from pathlib import Path
import plistlib
r=Path(__file__).resolve().parents[1]
for path in ('Tweak.m','Rebind.c','Rebind.h','WASettings.h','prefs/WAPreferences.m'):
    s=(r/path).read_text()
    for token in ('LoggingEnabled','runDiagnostics','diagnosticStatus','recordHit(', 'recordValueHit(', 'installedHooks','logQueue','wa_rebind_count','wa_rebind_failures','WADiagnostics','WALogController','CFNotificationCenterAddObserver','NSLog('):
        assert token not in s, (path,token)
# Legacy names exist only in the Settings cleanup routine, not the injected library.
prefs=(r/'prefs/WAPreferences.m').read_text()
assert prefs.count('"diagnostics.log"')==1 and prefs.count('"diagnostics.log.previous"')==1
assert 'diagnostics.log' not in (r/'Tweak.m').read_text()
assert 'unlinkat(dir,"diagnostics.log",0)' in prefs
assert 'unlinkat(dir,"diagnostics.log.previous",0)' in prefs
assert 'unlinkat(dir,"SystemVersion.plist",0)' in prefs
assert 'WAActiveSettings(settings)' in prefs
assert not (r/'prefs/Resources/Diagnostics.plist').exists()
defaults=plistlib.loads((r/'layout/Library/Application Support/WAOSVersion/DefaultSettings.plist').read_bytes())
assert 'LoggingEnabled' not in defaults
assert (r/'layout/Library/Application Support/WAOSVersion/THIRD_PARTY_LICENSES').exists()
print('No runtime logging or diagnostics: PASS')
