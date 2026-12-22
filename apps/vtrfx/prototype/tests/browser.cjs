// Run from prototype with Playwright and Chrome installed.
'use strict';
const {chromium} = require('playwright');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const os=require('node:os');
const {pathToFileURL} = require('node:url');
const url=pathToFileURL(path.resolve(__dirname,process.argv[2]||'../index.html')).href;
const captures=path.resolve(__dirname,'../../docs/product/preview');
const samples=path.join(__dirname,'samples');
const problems=[],requests=[];
const temp=fs.mkdtempSync(path.join(os.tmpdir(),'frameferry-names-'));
async function browse(browser,width,height,locale,colorScheme='light',scale=100){
  const p=await browser.newPage({viewport:{width,height},locale,colorScheme,hasTouch:true});
  p.setDefaultTimeout(8500);
  p.on('pageerror',e=>problems.push(e.message));
  p.on('request',request=>{if(/^https?:/.test(request.url()))requests.push(request.url())});
  p.on('console',m=>{if(m.type()==='error')problems.push(m.text())});
  await p.goto(url);
  const act=key=>p.locator('#page:not([inert]) [data-action="'+key+'"],#sheet [data-action="'+key+'"]').first();
  const click=key=>act(key).click();
  const check=async text=>{await p.getByText(text,{exact:false}).first().waitFor({state:'visible'})};
  const shot=async name=>{
    await p.waitForTimeout(240);
    const fits=await p.evaluate(()=>[document.body,document.querySelector('main'),document.querySelector('#sheet')].every(el=>el.scrollWidth<=el.clientWidth+1));
    assert.ok(fits,name+' overflows across');
    await p.screenshot({path:path.join(captures,name+'.png')});
  };
  const pick=async (action,file)=>{
    const [chooser]=await Promise.all([p.waitForEvent('filechooser'),click(action)]);
    await chooser.setFiles(file);
  };
  if(scale!==100)await p.addStyleTag({content:':root{font-size:'+scale+'%!important}'});
  if(width===393){
    await shot('home'); await click('sample');await click('compress');await click('small');await shot('configure');
    await click('start');await click('cancel');await shot('cancel');await p.keyboard.press('Escape');await click('cancel');await click('abandon');
    assert.equal(await act('small').getAttribute('aria-pressed'),'true');
    await click('start');await check('57.35 MB');await shot('result');await click('save');await click('sim-photo');await check('没有写入');
    await click('dismiss');await click('save');await click('sim-share');await click('dismiss');await click('save');await click('sim-file');await click('home');
    console.log('PASS HEVC demo, stop, resume, cancel, retry, 6 fields and 3 save simulations');
    await click('receive');await click('shared-video');await shot('share');await click('accept');await click('start');await check('已演示无损重封装');
    assert.equal(await p.getByText('179.20 MB',{exact:true}).count(),2);
    await click('edit');await click('home');await click('receive');await click('shared-hls');await click('discard');
    await click('sample-hls');await p.selectOption('#variant','1');await check('1280 × 720');await shot('hls');await click('missing');await check('第 12 段');await click('retry');await check('已演示合并');await check('50.40 MB');await click('home');
    console.log('PASS share handoff, original streams demo, HLS variant, missing segment recovery');
    await click('link');await p.locator('#linkInput').fill('https:bad-host/path.m3u8');await click('check-link');await check('直链');
    await click('dismiss');await click('link');await click('paste-example');await p.keyboard.press('Escape');
    await click('link');await p.locator('#linkInput').fill('https://example.org/file.m3u8?token=REDACTED_TEST');await click('check-link');await check('example.org');
    assert.ok(!(await p.locator('main').innerText()).includes('REDACTED_TEST'));await click('home');
    await pick('pick-video',path.join(samples,'shore.mp4'));await check('640 × 360');await check('00:03.000');await check('无音轨');await check('H.264 High');await shot('local-video');
    await click('play');await p.waitForFunction(()=>document.querySelector('video')?.readyState>=2);await p.locator('video').evaluate(e=>{e.currentTime=1;return e.play()});
    await p.waitForFunction(()=>document.querySelector('video').currentTime>1.1);await click('dismiss');
    await click('start');await check('未生成');await check('预期目标');await click('home');
    console.log('PASS link validation, local MP4 read + original playback and simulated comparison');
    await pick('pick-file',path.join(samples,'unfinished.m3u8'));await check('可能是直播');await shot('error');
    await click('retry-file');await check('可能是直播');
    await pick('pick-file',{name:'locked.m3u8',mimeType:'text/plain',buffer:Buffer.from('#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="private.url"')});
    await check('受保护');await pick('pick-file',path.join(samples,'variants.m3u8'));await check('主清单');await p.selectOption('#variant','1');await check('1280 × 720');
    await click('home');await pick('pick-file',path.join(samples,'segments.m3u8'));await check('00:11.320');
    fs.writeFileSync(path.join(temp,'001.ts'),'NAME-TEST');
    await pick('folder',temp);await check('1 项路径不匹配');await click('start');await check('分片不完整');
    fs.writeFileSync(path.join(temp,'002.ts'),'NAME-TEST');
    await pick('folder',temp);await check('2 项路径均匹配');await shot('local-playlist');
    await click('home');await pick('pick-file',{name:'bad.mp4',mimeType:'video/mp4',buffer:Buffer.from('invalid')});await check('无法继续');await click('home');
    console.log('PASS live, encrypted, malformed file, master, local VOD, folder name check and correction');
    await click('prefs');await click('lang-en');await click('look-dark');await p.reload();await check('Try a sample');await p.waitForSelector('html.dark');
    await click('prefs');await click('lang-auto');await click('look-auto');await p.reload();await check('试用示例');
    assert.equal(await p.evaluate(()=>document.documentElement.classList.contains('dark')),false);
    await p.emulateMedia({colorScheme:'dark'});await p.waitForSelector('html.dark');
    console.log('PASS preference persistence, reset and runtime dark switch');
  }else if(width===320){
    await shot('compact');await click('link');await p.locator('#linkInput').fill('a'.repeat(200));await click('check-link');await shot('link-small');await click('dismiss');
    await pick('pick-file',{name:'录屏'.repeat(20)+'_from_file_with_a_very_long_name.mp4',mimeType:'video/mp4',buffer:fs.readFileSync(path.join(samples,'shore.mp4'))});
    await check('640 × 360');await shot('large-file');await p.locator('summary').click();await check('_from_file_with_a_very_long_name.mp4');await p.locator('summary').click();await click('compress');await act('start').scrollIntoViewIfNeeded();await shot('large-end');
    await click('start');await act('save').waitFor();await shot('large-comparison');await click('save');await click('dismiss');await click('home');
    console.log('PASS 320px, large text, long filename, validation, scroll end, save dialog');
  }else if(width===375){
    await shot('dark');await click('sample-hls');await click('missing');await shot('hls-error');await p.mouse.click(180,60);await click('missing');await click('dismiss');await click('home');
    console.log('PASS dark sheet, outside dismiss, reopen');
  }else if(width===430){
    await check('Choose video');await shot('fallback');await click('link');await p.setViewportSize({width:430,height:418});await shot('link-short');await click('paste-example');await click('check-link');await check('Link demo');await click('home');
    console.log('PASS unsupported locale to English + reduced viewport');
  }else{await shot('desktop');await click('sample');await click('compress');await act('start').scrollIntoViewIfNeeded();await shot('desktop-options')}
  await p.close();
}
(async()=>{
 const browser=await chromium.launch({channel:'chrome',headless:true});
 try{
   console.log('Chrome',browser.version());
   await Promise.all([browse(browser,393,852,'zh-CN'),browse(browser,375,667,'zh-CN','dark'),browse(browser,320,568,'en-US','light',135),browse(browser,430,932,'fr-FR'),browse(browser,1280,800,'zh-CN')]);
   assert.deepEqual(requests,[]);assert.deepEqual(problems,[]);console.log('PASS no HTTP requests or JS errors');
 }finally{
   await browser.close();
   for(const n of ['001.ts','002.ts'])fs.rmSync(path.join(temp,n),{force:true});
   fs.rmdirSync(temp);
 }
})().catch(e=>{console.error(e);process.exitCode=1});
