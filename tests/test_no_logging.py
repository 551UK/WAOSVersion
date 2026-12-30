"""Ensure optional status-only diagnostics never restore payload logging."""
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
assert defaults['StatusDiagnostics'] is False
assert '@"StatusDiagnostics"' in (r/'WASettings.h').read_text()
source=(r/'Tweak.m').read_text()
assert 'waDiagEnabled=WASettingBool(settings,@"StatusDiagnostics")' in source
assert source.index('if (!settings || !anyHook) return;') < source.index('WAScheduleStatus();')
assert 'if (!waDiagEnabled) return;' in source
assert 'os_log_with_type(' not in source
assert 'WAStatusPathForDocuments(documents)' in source
assert '[report writeToFile:path atomically:YES]' in source
assert 'WAStatusGeneration(current) isEqual:generation' in source
assert 'UIApplicationDidEnterBackgroundNotification' in source
assert '@"states":states,@"calls":calls' in source
assert 'WAProfileNoHooks' in source and 'WAProfileInvalid' in source
assert 'UIPasteboard.generalPasteboard.string=WAStatusResultsText()' in prefs
assert 'WAStatusGeneration(settings)' in prefs
assert 'O_RDONLY|O_NOFOLLOW|O_NONBLOCK' in prefs
assert 'StatusGeneration' in prefs and 'unlink(path.fileSystemRepresentation)' in prefs
assert 'waDiagWriting' in (r/'StatusDiagnostics.h').read_text()
assert 'WADiagSeen(WADiagProcess)' in source and 'WADiagSeen(WADiagNamed)' in source
assert 'WADiagSeen(diagIndex)' in source
assert 'WADiagRegistered' in source and 'WADiagNoClass' in source
assert 'atomic_store_explicit' in (r/'StatusDiagnostics.h').read_text()
assert '@"expiryInstall":expiry' in source and '@"primary":primary' in source
assert 'Installation verified at startup' in prefs and 'Enabled (installation not measured)' in prefs
assert 'App version:' in prefs
print('Default-off, on-device status-only diagnostics: PASS')

