"""Regenerate original XJDFX icons with ImageMagick."""
from pathlib import Path
import json, subprocess
root=Path(__file__).resolve().parent.parent
assets=root/'ios/Runner/Assets.xcassets'
app=assets/'AppIcon.appiconset'
master=app/'Icon-App-1024x1024@1x.png'
def convert(*args):
    subprocess.run(['magick',*args],check=True)
import tempfile
with tempfile.TemporaryDirectory() as tmp:
    subprocess.run(['qlmanage','-t','-s','1024','-o',tmp,root/'tool/mark.svg'],check=True)
    convert(Path(tmp)/'mark.svg.png','-alpha','remove','-depth','8','PNG24:'+str(master))
for img in json.loads((app/'Contents.json').read_text())['images']:
    size=str(int(float(img['size'].split('x')[0])*int(img['scale'][0])))
    if img['filename']!=master.name:
        convert(master,'-resize',size,'PNG24:'+str(app/img['filename']))
for scale in (1,2,3):
    path=assets/'LaunchImage.imageset'/('LaunchImage'+('' if scale==1 else '@%sx'%scale)+'.png')
    convert(master,'(','+clone','-alpha','transparent','-fill','white','-draw','roundrectangle 0,0 1023,1023 222,222',')','-compose','copyopacity','-composite','-resize',str(88*scale),path)

# Android's adaptive layers live in res/drawable and are rendered by the OS.
android = root/'android/app/src/main/res'
for density, width in [('mdpi',48),('hdpi',72),('xhdpi',96),('xxhdpi',144),('xxxhdpi',192)]:
    path=android/f'mipmap-{density}/ic_launcher.png'
    convert(master,'-resize',str(width),'PNG24:'+str(path))
convert(assets/'LaunchImage.imageset/LaunchImage@3x.png',android/'drawable-nodpi/xjdfx_launch.png')
