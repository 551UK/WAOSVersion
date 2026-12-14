from pathlib import Path
root=Path(__file__).resolve().parents[1]
source=(root/'Tweak.m').read_text()
for name in ('byMIB','prepareSystemVersionSnapshot','installTelemetryBuild','installFileReaders','installFoundationParser','CFPropertyListCreateWithData','openFile','openStream','rewriteFileResult','WamEventDaily','operatingSystemVersionString','iphone_jailbroken','DCAppAttestService','WAAttestationManager'):
    assert name not in source,name
print('Retired hooks and integrity overrides absent')
