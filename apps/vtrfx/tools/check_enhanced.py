"""Cross-platform media integration on a fresh isolated simulator or emulator only."""
import io
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import time

os.chdir(Path(__file__).resolve().parents[1])
device, destination = sys.argv[1:3]
transfer = '--transfer' in sys.argv
test_file='transfer' if transfer else 'enhanced'
a = device.startswith('emulator-')
bid = 'com.vtrfx.lite'
ev = Path('docs/release/evidence')
current = Path('docs/release/v1.1')
out = current / destination
assert out.resolve().parent == current.resolve()
out.mkdir(exist_ok=False)
adb = ['adb','-s',device]
sim = ['xcrun','simctl']
def capture(cmd):
    return subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout
if a:
    name = capture(adb+['emu','avd','name']).decode().splitlines()[0]
    assert 'frameferry' in name.lower(), name
else:
    assert ('FrameFerry-11-Test ('+device+') (Booted)') in capture(sim+['list','devices']).decode()

def root():
    if a: return Path('files')
    path=capture(sim+['get_app_container',device,bid,'data']).decode().strip()
    return Path(path)/'Library/Application Support' if path.startswith('/') else None

def flag(key):
    base = root()
    if not base:return False
    f=base/'Checks11'/key
    return capture(adb+['exec-out','run-as',bid,'cat',str(f)])==b'go' if a else f.exists()

def put(path, data):
    if a:
        subprocess.run(adb+['shell','run-as',bid,'mkdir','-p',str(path.parent)],check=True)
        subprocess.run(adb+['shell','-T','run-as',bid,'tee',str(path)],input=data,stdout=subprocess.DEVNULL,check=True)
    else:
        path.parent.mkdir(parents=True,exist_ok=True)
        path.write_bytes(data)

def seed(base):
    cases=base/'Ferry/cases'
    for f in ['sdr-dual.mp4','hlg-dual.mp4']:
        put(cases/f,(current/'ios-media/samples'/f).read_bytes())
    put(cases/'short.mp4',(ev/'hls/original.mp4').read_bytes())
    for group in ['mpegts','fmp4']:
        for f in (ev/'hls'/group).iterdir():
            if f.is_file():put(cases/'.parts'/group/f.name,f.read_bytes())
    text=(ev/'hls/master.m3u8').read_text().replace('mpegts/','.parts/mpegts/').replace('fmp4/','.parts/fmp4/')
    put(cases/'master.m3u8',text.encode())
    put(base/'Checks11/seeded',b'ok')

def collect(base):
    if a:
        stream=capture(adb+['exec-out','run-as',bid,'tar','-cf','-','files/Checks11','files/Outputs'])
        with tarfile.open(fileobj=io.BytesIO(stream)) as arc:
            for entry in arc:
                f=Path(entry.name)
                if entry.isfile() and f.suffix in ['.png','.mp4']:
                    (out/f.name).write_bytes(arc.extractfile(entry).read())
    else:
        for p in [base/'Checks11',base/'Outputs']:
            for f in p.iterdir():
                if f.suffix in ['.png','.mp4'] and f.is_file():shutil.copyfile(f,out/f.name)
    assert len(list(out.glob('*.mp4')))>=(1 if transfer else 4)
    put(base/'Checks11/saved',b'ok')

print('Device',device,'evidence',out,flush=True)
with (out/'test.log').open('w') as log:
    runner=subprocess.Popen(['fvm','flutter','test','--no-pub',f'integration_test/{test_file}_test.dart','-d',device,'-r','expanded'],stdout=log,stderr=subprocess.STDOUT)
    seeded=saved=away=returned=False
    while runner.poll() is None:
        if not seeded and flag('ready'):
            if a and transfer:
                subprocess.run(adb+['shell','pm','grant',bid,'android.permission.POST_NOTIFICATIONS'],check=True)
            seed(root())
            seeded=True
            print('Synthetic inputs ready',flush=True)
        if transfer and seeded and not away and flag('armed'):
            if a:
                info=capture(adb+['shell','dumpsys','activity','services',bid]).decode()
                (out/'service.txt').write_text('\n'.join(line for line in info.splitlines() if 'TransferService' in line or 'isForeground' in line))
                subprocess.run(adb+['shell','input','keyevent','KEYCODE_HOME'],check=True)
            else:
                subprocess.run(sim+['launch',device,'com.apple.Preferences'],check=True)
            time.sleep(1)
            put(root()/'Checks11/away',b'ok')
            timer=time.time()
            away=True
        if transfer and away and not returned and (flag('processed') or time.time()-timer>8):
            if a:subprocess.run(adb+['shell','am','start','-n',bid+'/.MainActivity'],check=True)
            else:subprocess.run(sim+['launch',device,bid],check=True)
            put(root()/'Checks11/returned',b'ok')
            returned=True
        if seeded and not saved and flag('finished'):
            collect(root())
            saved=True
            print('Outputs collected',flush=True)
        time.sleep(.7)
print((out/'test.log').read_text()[-1300:])
sys.exit(runner.returncode or (0 if saved else 1))
