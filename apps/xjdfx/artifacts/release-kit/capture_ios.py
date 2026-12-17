"""Capture the XJDFX test entry on a newly created, dedicated simulator only.
Usage: python3 capture_ios.py <UDID> <iphone|iphone-large|ipad> <Runner.app>
"""
from pathlib import Path
import re, subprocess, sys, threading, time

device, slot, app = sys.argv[1:]
assert slot in ('iphone', 'iphone-large', 'ipad')
base = Path(__file__).resolve().parent
out = base.parent / 'app-store-previews' / 'source' / slot
out.mkdir(parents=True, exist_ok=True)
identifier = 'com.xdjfx.lite'
def sim(verb, *args):
    return subprocess.check_output(['xcrun', 'simctl', verb, device, *args], text=True).strip()
sim('install', app)
temp = Path(sim('get_app_container', identifier, 'data')) / 'tmp'
p = subprocess.Popen(['xcrun','simctl','spawn',device,'log','stream','--style','compact','--predicate','process == "Runner" AND eventMessage CONTAINS "flutter:"'],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
timer=threading.Timer(200, p.terminate)
timer.start()
captured=set()
try:
    time.sleep(1.5)
    sim('launch',identifier,'-AppleLanguages','(en)','-AppleLocale','en_US')
    with (base / (slot+'-capture.log.txt')).open('w') as log:
        for line in p.stdout:
            if 'VM service' in line or 'Observatory' in line or 'flutter:' not in line: continue
            message=line.split('flutter:',1)[1].strip()
            print(message,file=log,flush=True)
            match=re.search(r'XJDFX-PREVIEW ((?:en|zh)-[a-z]+)',message)
            if match:
                name=match[1]
                time.sleep(.23)
                sim('io','screenshot',str(out/(name+'.png')))
                captured.add(name)
                (temp/('xjdfx-preview-'+name)).unlink(missing_ok=True)
            if 'All tests passed' in message or 'XJDFX-FINISH zh' in message: break
            if 'Some tests failed' in message or 'Test failed.' in message: break
finally:
    timer.cancel()
    p.terminate()
    p.wait(timeout=15)
    sim('terminate',identifier)
print(slot, len(captured), 'screens')
if len(captured)!=14: raise SystemExit('Review '+slot+'-capture.log.txt')
