"""Run after tool/sim-build.sh UDID integration_test/repair_test.dart on an idle simulator."""
from pathlib import Path
import subprocess,sys,os,threading,time
os.chdir(Path(__file__).resolve().parent.parent)
device=sys.argv[1]
ev=Path('docs/release/evidence') / (sys.argv[2] if len(sys.argv)>2 else '')
ev.mkdir(parents=True,exist_ok=True)
app=Path('.codex-build/DerivedData/Build/Products/Debug-iphonesimulator/Runner.app')
identifier='local.bench.xjdfx'
def sim(verb,*args):
    return subprocess.run(['xcrun','simctl',verb,device,*args],check=True,stdout=subprocess.DEVNULL,stderr=None)
sim('install',app)
tmp=Path(subprocess.check_output(['xcrun','simctl','get_app_container',device,identifier,'data'],text=True).strip())/'tmp'
p=subprocess.Popen(['xcrun','simctl','spawn',device,'log','stream','--style','compact','--predicate','process == "Runner" AND eventMessage CONTAINS "flutter:"'],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
timer=threading.Timer(165,p.terminate)
timer.start()
passed=False
try:
    time.sleep(1)
    sim('launch',identifier,'-AppleLanguages','(zh-Hans)','-AppleLocale','zh_CN')
    with (ev/'interaction.log').open('w') as f:
        for line in p.stdout:
            if 'VM service' in line or 'Observatory' in line or 'flutter:' not in line: continue
            print(line,file=f,flush=True,end='')
            if 'XJDFX-PREVIEW ' in line:
                name=line.split('XJDFX-PREVIEW ')[-1].strip()
                if name.replace('-','').isalpha():
                    time.sleep(.08)
                    sim('io','screenshot',str(ev/(name+'.png')))
                    (tmp/('xjdfx-preview-'+name)).unlink(missing_ok=True)
            if 'All tests passed' in line:
                for ext in ['png','pdf']:
                    file=tmp/('xjdfx-sample.'+ext)
                    (ev/('handover.'+ext)).write_bytes(file.read_bytes())
                    file.unlink()
                passed=True
                break
            if 'Some tests failed' in line or 'Test failed.' in line:break
finally:
    timer.cancel()
    p.terminate()
    p.wait(timeout=15)
    sim('terminate',identifier)
if not passed: raise SystemExit('Review interaction.log')
