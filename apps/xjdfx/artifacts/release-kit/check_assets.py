"""Run locally with Pillow. Verify all full PNGs against the XJDFX runtime captures."""
import hashlib
import json
from pathlib import Path
from PIL import Image, ImageChops, ImageOps

root = Path(__file__).resolve().parents[2]
kit = root / 'artifacts/release-kit'
play = root / 'artifacts/google-play-listing'
apple = root / 'artifacts/app-store-previews'
copy = root / 'artifacts/app-store-listing'
report = ['XJDFX · Full-resolution image and text checks']
sha = lambda path: hashlib.sha256(path.read_bytes()).hexdigest()
dimensions = {'iphone':(1206,2622),'iphone-large':(1320,2868),'ipad':(2064,2752),'phone':(1080,1920)}
for slot, size in dimensions.items():
    sources = play / 'source' if slot == 'phone' else apple / 'source' / slot
    log = (kit / (('android' if slot == 'phone' else slot) + '-capture.log.txt')).read_text()
    files = list(sources.glob('*.png'))
    assert len(files) == len({sha(f) for f in files}) == 14
    for f in files:
        assert 'XJDFX-PREVIEW '+f.stem in log and 'XJDFX-FINISH '+f.stem.split('-')[0] in log
        if slot == 'phone':
            assert sha(f) in log
        with Image.open(f) as img:
            assert img.size == size
            img.verify()
    report.append(f'PASS {slot} | 14 distinct capture files | {size[0]}x{size[1]} | en + zh')
for base in [apple,play]:
    spec=json.loads((base/'preview-spec.json').read_text())
    assert set(base.glob('final/**/*.png')) == {base/item['output'] for item in spec['items']}
    for item in spec['items']:
        path=base/item['output']
        with Image.open(path) as img:
            img.load()
            w,h=img.size
            assert img.format=='PNG' and img.mode=='RGB' and 'transparency' not in img.info
            assert [w,h]==item['size']
            if item['kind']=='feature_graphic':
                assert (w,h)==(1024,500) and not ('icon' in item or 'source' in item)
                method='no UI source'
            else:
                source=base/item['source']
                slot=path.parent.name
                assert source.name == item['locale'][:2]+'-'+path.name[3:]
                assert img.size==dimensions[slot]
                with Image.open(source) as raw:
                    cap=ImageOps.exif_transpose(raw).convert('RGB')
                if base==apple:
                    assert source.parent.name==slot
                    start=round(h*.285)
                    available=h-start-round(h*.045)
                    cap.thumbnail((round(w*.84),available),Image.Resampling.LANCZOS)
                    y=start+(available-cap.height)//2
                    margin=round(min(w,h)*.025)
                else:
                    assert slot=='phone'
                    start=round(h*.2)
                    cap.thumbnail((w,h-start),Image.Resampling.LANCZOS)
                    y=start+(h-start-cap.height)//2
                    margin=0
                x=(w-cap.width)//2
                diff=ImageChops.difference(cap,img.crop((x,y,x+cap.width,y+cap.height)))
                assert diff.crop((margin,0,cap.width-margin,cap.height)).getbbox() is None, path
                assert diff.crop((0,margin,cap.width,cap.height-margin)).getbbox() is None, path
                method='source match '+str(source.relative_to(base))
            report.append(f'PASS {path.relative_to(root)} | {w}x{h} RGB | {method}')
icon=play/'icon-512.png'
with Image.open(icon) as img:
    img.load()
    assert img.size==(512,512) and img.mode=='RGBA' and img.format=='PNG' and icon.stat().st_size<=1024*1024
assert sha(root/'website/assets/app-icon.png')==sha(root/'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png')
for p in (root/'website/assets').glob('??-*.png'):
    assert sha(p)==sha(apple/'source/iphone'/p.name)
report.append(f'PASS Play icon | 512x512 RGBA | {icon.stat().st_size} bytes. Website icon and previews match originals.')
meta=json.loads((copy/'listing-fields.json').read_text())
for lang,play_lang in [('en','en'),('zh-Hans','zh-CN')]:
    text=(copy/('description-'+lang+'.txt')).read_text().strip()
    kw=(copy/('keywords-'+lang+'.txt')).read_text().strip()
    short=(play/('short-description-'+play_lang+'.txt')).read_text().strip()
    assert 0<len(text)<=4000 and 0<len(kw.encode())<=100 and 0<len(short)<=80 and '\n' not in short
    assert min(map(len,kw.split(',')))>2 and len(set(kw.split(',')))==len(kw.split(','))
    fields=meta['en-US' if lang=='en' else lang]
    assert max(len(fields[k]) for k in ['name','apple_subtitle','play_title'])<=30
    assert len(fields['apple_promotional_text'])<=170
    report.append(f'PASS {lang} | description {len(text)} chars | keywords {len(kw.encode())} bytes | short {len(short)} chars')
(kit/'ASSET_QA.txt').write_text('\n'.join(report)+'\n')
print('\n'.join(report[-3:]))
