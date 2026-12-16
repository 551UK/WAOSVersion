"""Exercise actual helper file transitions without privileges in a temporary directory."""
from pathlib import Path
import os, subprocess, tempfile, fcntl
root=Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as tmp:
    d=Path(tmp); lock=d/'control.lock'; lock.touch()
    exe=d/'helper'; active=d/'WAOSVersion.dylib'; inactive=d/'WAOSVersion.dylib.disabled'
    subprocess.run(['cc','-Wall','-Wextra','-Werror','-DWA_TEST',
        '-DWA_DIR="'+tmp+'"','-DWA_LOCK="'+str(lock)+'"',
        str(root/'helper/main.c'),'-o',str(exe)],check=True)
    def run(arg): return subprocess.run([str(exe),arg]).returncode
    active.write_bytes(b'package payload')
    assert run('off')==0 and not active.exists() and inactive.read_bytes()==b'package payload'
    assert run('off')==0
    assert run('on')==0 and active.read_bytes()==b'package payload' and not inactive.exists()
    assert run('on')==0
    assert run('invalid')!=0 and active.exists()
    with lock.open('r+') as held:
        fcntl.flock(held,fcntl.LOCK_EX | fcntl.LOCK_NB)
        assert subprocess.run([str(exe),'off'],timeout=2).returncode==73
        assert active.exists() and not inactive.exists()
    inactive.write_bytes(b'ambiguous')
    assert run('off')==85 and active.exists()
    inactive.unlink(); active.unlink()
    assert run('on')==84
    outside=d/'outside'; outside.write_bytes(b'untouched'); active.symlink_to(outside)
    assert run('off')==82 and outside.read_bytes()==b'untouched'
print('Physical injection control: PASS')
