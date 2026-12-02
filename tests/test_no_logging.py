"""Ensure the shipped tweak has no logging or diagnostics implementation."""
from pathlib import Path
import plistlib
r=Path(__file__).resolve().parents[1]
for path in ('Tweak.m','Rebind.c','Rebind.h','WASettings.h','prefs/WAPreferences.m'):
    s=(r/path).read_text()
    for token in ('LoggingEnabled','runDiagnostics','diagnosticStatus','diagnostics.log','recordHit(', 'recordValueHit(', 'installedHooks','logQueue','wa_rebind_count','wa_rebind_failures','WADiagnostics','WALogController','CFNotificationCenterAddObserver','NSLog('):
        assert token not in s, (path,token)
assert not (r/'prefs/Resources/Diagnostics.plist').exists()
defaults=plistlib.loads((r/'layout/Library/Application Support/WAOSVersion/DefaultSettings.plist').read_bytes())
assert 'LoggingEnabled' not in defaults
assert (r/'layout/Library/Application Support/WAOSVersion/THIRD_PARTY_LICENSES').exists()
print('No runtime logging or diagnostics: PASS')
