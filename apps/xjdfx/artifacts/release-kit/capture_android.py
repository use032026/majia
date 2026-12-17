"""Record the release-kit flow using Flutter 3.47.7, adb, Python 3 and Pillow.

Run only against a fresh temporary API 35 emulator named XJDFX_Capture_API35
(1080 x 1920 at 400 dpi). Use an isolated copy of apps/xjdfx under
.codex-build/android-capture. Run flutter pub get --offline in that copy,
then copy capture_test.dart over the copy's integration_test/repair_test.dart.
From the original app root, run:
  python3 artifacts/release-kit/capture_android.py emulator-5588
This records only Debug integration UI. It does not prepare a release build.
"""
from hashlib import sha256
from io import BytesIO
from pathlib import Path
import re
import subprocess
import sys
import time

from PIL import Image


def capture(serial):
    base = Path(__file__).resolve().parent
    app = base.parents[1]
    work = app / '.codex-build' / 'android-capture'
    entry = 'integration_test/repair_test.dart'
    token = 'com.xdjfx.lite'
    expected = {
        f'{language}-{scene}' for language in ['en', 'zh']
        for scene in ['desk', 'detail', 'costs', 'quote', 'export', 'records', 'settings']
    }

    def adb(*args):
        return subprocess.check_output(['adb', '-s', serial, *args], timeout=12)

    def shell(*args):
        return adb('shell', *args).decode().strip()

    def in_app(*args):
        return adb('exec-out', 'run-as', token, *args)

    if not re.fullmatch(r'emulator-\d+', serial):
        raise SystemExit('An Android emulator is required.')
    if (shell('getprop', 'ro.kernel.qemu') != '1' or
            shell('getprop', 'ro.boot.qemu.avd_name') != 'XJDFX_Capture_API35' or
            shell('getprop', 'ro.build.version.sdk') != '35' or
            shell('pm', 'list', 'packages', token)):
        raise SystemExit('Use an empty, dedicated API 35 emulator.')
    test = (base / 'capture_test.dart').read_bytes()
    if work.resolve() != work or (work / entry).read_bytes() != test:
        raise SystemExit('Prepare the matching capture_test.dart in the isolated source copy.')
    if (shell('wm', 'size').split()[-1] != '1080x1920' or
            shell('wm', 'density').split()[-1] != '400'):
        raise SystemExit('Set the emulator size and density before recording.')

    shell('settings', 'put', 'secure', 'show_ime_with_hard_keyboard', '0')
    shell('settings', 'put', 'global', 'sysui_demo_allowed', '1')
    for command in ['enter', 'clock -e hhmm 0941', 'network -e wifi show -e level 4 -e fully true',
                    'network -e mobile show -e level 4 -e fully true -e datatype lte',
                    'battery -e plugged false -e level 100', 'notifications -e visible false']:
        shell('am', 'broadcast', '-a', 'com.android.systemui.demo', '-e', 'command', *command.split())

    command = ['flutter', '--no-version-check', 'test', '--no-pub', '-d', serial,
               '-r', 'expanded', entry]
    shots = {}
    success = False
    log = ['Android API 35 emulator, 1080x1920, 400 dpi, System UI demo mode.',
           'Capture entry SHA-256: ' + sha256(test).hexdigest(), 'Command: ' + ' '.join(command)]
    with subprocess.Popen(command, cwd=work, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, text=True, bufsize=1) as task:
        for line in task.stdout:
            if 'VM service' in line or 'Observatory' in line:
                continue
            print(line, end='', flush=True)
            if 'All tests passed!' in line:
                success = True
                log.append(line.strip())
            match = re.search(r'XJDFX-PREVIEW ((?:en|zh)-[a-z]+)', line)
            if not match:
                continue
            name = match[1]
            if name not in expected or name in shots:
                raise SystemExit('Unexpected or repeated scene ' + name)
            signal = 'xjdfx-preview-' + name
            time.sleep(.27)
            paths = in_app('find', 'cache', 'code_cache', '-name', signal).decode().splitlines()
            path = next((p for p in paths if p in ('cache/' + signal, 'code_cache/' + signal)), None)
            if not path:
                raise SystemExit('Missing capture signal ' + signal)
            data = adb('exec-out', 'screencap', '-p')
            with Image.open(BytesIO(data)) as image:
                if image.format != 'PNG' or image.size != (1080, 1920):
                    raise SystemExit('Unexpected format or dimensions.')
                image.verify()
            shots[name] = data
            log.append(name + '.png  ' + sha256(data).hexdigest())
            in_app('rm', '-f', path)
    if task.returncode or not success or shots.keys() != expected or len(set(shots.values())) != len(expected):
        raise SystemExit('Incomplete run. Existing source screenshots were preserved.')
    output = base.parent / 'google-play-listing' / 'source'
    output.mkdir(exist_ok=True, parents=True)
    for name, data in shots.items():
        (output / (name + '.png')).write_bytes(data)
    log.append(f'Test exit 0, {len(shots)} screenshots collected via adb exec-out screencap -p.')
    (base / 'android-capture.log.txt').write_text('\n'.join(log) + '\n', encoding='utf-8')


if __name__ == '__main__':
    capture(sys.argv[1])
