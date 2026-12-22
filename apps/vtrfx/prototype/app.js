'use strict';
const $ = id => document.getElementById(id);
const page = $('page'), sheet = $('sheet'), overlay = $('overlay');
const readPref = name => { try {return localStorage.getItem('ff:'+name)} catch {return null} };
let language = readPref('language'), appearance = readPref('appearance');
const dark = matchMedia('(prefers-color-scheme: dark)');
const zh = () => language ? language === 'zh' : /^zh/i.test(navigator.language);
const t = (a,b) => zh() ? a : b;
function theme(){
  document.documentElement.classList.toggle('dark',appearance ? appearance === 'dark' : dark.matches);
  document.documentElement.lang = t('zh-CN','en');
  document.title = t('VTRFX · 视频转 MP4','VTRFX · Video to MP4');
}
dark.addEventListener('change',theme);
window.addEventListener('languagechange',()=>{if(!language){theme(); if(view==='home')home()}});
theme();
const icons = {
  add:'M3 6a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v7M3 6v12a2 2 0 0 0 2 2h8M9 8l6 4-6 4zM19 15v7m-3.5-3.5h7',
  folder:'M2 8h20l-2 12H4L2 8zm1 0V4h6l2 2h8a2 2 0 0 1 2 2',
  link:'M10 13a5 5 0 0 0 7 .2l3-3a5 5 0 0 0-7-7L11 5m3 6a5 5 0 0 0-7-.2l-3 3a5 5 0 0 0 7 7L13 19',
  shield:'M12 2c3 2 5 3 9 4 0 9-2 12-9 16C5 18 3 15 3 6q5-1 9-4zM8 12l3 3 5-6',
  share:'M8 9H5a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2v-9a2 2 0 0 0-2-2h-3M12 15V2M7.5 6.5L12 2l4.5 4.5',
  next:'M9 5l7 7-7 7',back:'M15 5l-7 7 7 7',close:'M6 6l12 12M6 18L18 6',
  check:'M5 12l5 5L20 6',settings:'M3 7h3m5 0h10M3 17h10m5 0h3M6 7a2.5 2.5 0 1 0 5 0 2.5 2.5 0 1 0-5 0M13 17a2.5 2.5 0 1 0 5 0 2.5 2.5 0 1 0-5 0',
  film:'M3 4h18v16H3zM7 4v16M17 4v16M3 9h4m10 0h4M3 15h4m10 0h4',
  shrink:'M4 4l6 6m0-6v6H4m16 10l-6-6m0 6v-6h6M4 16v4h4m12-12V4h-4',
  list:'M3 5h2m4 0h12M3 12h2m4 0h12M3 19h2m4 0h12',
  warn:'M12 8v5m0 3.5v.1M12 2a10 10 0 1 0 .01 0',
  save:'M12 2v13m-5-5 5 5 5-5M3 15v4q0 2 2 2h14q2 0 2-2v-4',
  play:'M9 7l8 5-8 5zM12 2a10 10 0 1 0 .01 0',
  down:'M5 9l7 7 7-7',
};
const icon = key => `<svg class="ico" fill="none" stroke="currentColor" stroke-linejoin="round" stroke-linecap="round" stroke-width="1.8" aria-hidden="true" viewBox="0 0 24 24"><path d="${icons[key]}"/></svg>`;
const logo = `<svg class="mark" viewBox="0 0 40 40" aria-hidden="true"><rect width="40" height="40" rx="12" fill="#00695f"/><path fill="#f7fff6" d="M6 26h28l-6 6H12zM8 23l13-17v17z"/><path fill="#ffbf76" d="M24 12l8 11h-8z"/></svg>`;
const escapeText = str => String(str??'').replace(/[&<>"']/g, c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'})[c]);
const btn=(action,content,cls='',extra='')=>`<button type="button" data-action="${action}" class="${cls}" ${extra}>${content}</button>`;
const circle=(action,key,label)=>btn(action,icon(key),'circle',`aria-label="${label}"`);
const more=()=>`<span class="chev">${icon('next')}</span>`;
const tag=txt=>`<span class="tag">${txt}</span>`;
const unknown=()=>t('未知','Unknown');
function time(seconds,precise=false){
  if(!Number.isFinite(seconds)||seconds<=0)return unknown();
  const ms = Math.round(seconds*1000);
  const pad = n => String(Math.floor(n)).padStart(2,'0');
  return (ms>=3600000?pad(ms/3600000)+':':'')+pad(ms/60000%60)+':'+pad(ms/1000%60)+(precise?'.'+String(ms%1000).padStart(3,'0'):'');
}
const size = bytes => !bytes ? unknown() : bytes<1000000 ? (bytes/1000).toFixed(1)+' KB' : (bytes/1000000).toFixed(2)+' MB';
const resolution = item => item?.width && item?.height ? item.width+' × '+item.height : unknown();
const thumb = (type,stamp) => `<span class="thumb">${type?`<img src="${type}.svg" alt="">`:icon(source?.hls?'list':'film')}${stamp?`<time>${stamp}</time>`:''}</span>`;
const row=(action,leading,title,detail)=>btn(action,`${leading}<span class="copy"><span>${title}</span>${detail?`<small>${detail}</small>`:''}</span>${more()}`,'row');
const header=(title,action='home')=>`<div class="toolbar">${circle(action,'back',t('返回','Back'))}<h2>${title}</h2><span></span></div>`;
const footer=()=>`<div class="foot">${icon('shield')}${t('交互原型 · 文件留在本机，仅演示转换','Prototype · Local files stay here. Conversion is simulated.')}</div>`;
const note=()=>t('演示模式，不会生成或保存视频','Simulation only. No video is created or saved.');
let source, mode, quality, view, selection, focusBefore, timer, token=0, playURL, lastFile, progress, paused, playlistError;
function dismiss(){
  if(overlay.hidden)return;
  if(playURL){URL.revokeObjectURL(playURL); playURL=null}
  overlay.hidden=true; sheet.replaceChildren(); page.inert=false;
  if(focusBefore?.isConnected)focusBefore.focus({preventScroll:true});
  if(view==='working')paused=false;
}
function dialog(title,body){
  if(overlay.hidden)focusBefore=document.activeElement;
  if(view==='working')paused=true;
  page.inert=true;overlay.hidden=false;
  sheet.innerHTML=`<header class="between"><h2 id="dialogTitle">${title}</h2>${circle('dismiss','close',t('关闭','Close'))}</header><div class="column">${body}</div>`;
  sheet.scrollTop=0; sheet.focus({preventScroll:true});
}
overlay.onclick=e=>{if(e.target===overlay)dismiss()};
document.addEventListener('keydown',e=>{
  if(!overlay.hidden){
    if(e.key==='Escape'){e.preventDefault();dismiss()}
    if(e.key==='Tab'){
      const focusable=[...sheet.querySelectorAll('button,input,select,video')];
      if(e.shiftKey && [sheet,focusable[0]].includes(document.activeElement)){e.preventDefault();focusable.at(-1).focus()}
      else if(!e.shiftKey && document.activeElement===focusable.at(-1)){e.preventDefault();focusable[0].focus()}
    }
  }else if(e.key==='Escape'&&view!=='home')view==='working'?askCancel():home();
});
function show(name,body){
  dismiss();clearInterval(timer);token++;view=name;
  page.innerHTML=body; page.scrollTop=0;page.focus({preventScroll:true});
}
function home(){
  source=null; lastFile=null;
  show('home',`<div class="hero">
    <div class="between"><div class="logotype">${logo}VTRFX</div>${circle('prefs','settings',t('设置','Settings'))}</div>
    <h1>${t('视频转 MP4','Video to MP4')}</h1><p>${t('本机处理，保留原片','On device. Originals kept.')}</p>
    </div>
    <div class="panel lift">${btn('pick-video',icon('add')+t('选择视频','Choose video'),'primary')}
      <div class="sources">${btn('pick-file',icon('folder')+t('从文件导入','Import file'))}${btn('link',icon('link')+t('M3U8 链接','M3U8 link'))}</div>
    </div>
    <div class="section"><h2>${t('试用示例','Try a sample')}</h2>${btn('receive',icon('share')+t('模拟分享导入','Simulate share'),'text')}</div>
    <div class="panel samples">
      ${row('sample',thumb('coast','02:48'),t('海湾帆影.mp4','Sailing.mp4'),'HEVC · 179.20 MB')}
      ${row('sample-hls',thumb('ridge','03:12'),t('山间落日.m3u8','Sunset.m3u8'),t('点播 · 3 种清晰度','VOD · 3 resolutions'))}
    </div>
    <div class="grow"></div>${footer()}`);
}
function prefs(){
  const options=(key,items,value)=>`<div class="segments">${items.map(([v,l])=>btn(key+'-'+v,l,'',`aria-pressed="${(value||'auto')===v}"`)).join('')}</div>`;
  dialog(t('设置','Settings'),`<h3>${t('外观','Appearance')}</h3>${options('look',[['auto',t('跟随系统','System')],['light',t('浅色','Light')],['dark',t('深色','Dark')]],appearance)}
    <h3>${t('语言','Language')}</h3>${options('lang',[['auto',t('跟随系统','System')],['zh','中文'],['en','English']],language)}
    <p class="note">${t('原型可读取本地 MP4 参数和 M3U8 清单。网络读取、分享导入、转换与保存均为演示。','The prototype inspects local MP4 files and M3U8 playlists. Links, share imports, conversion and saving are simulated.')}</p>`);
}
function setPref(key,value){
  if(value==='auto')value=null;
  if(key==='language')language=value;else appearance=value;
  try{if(value)localStorage.setItem('ff:'+key,value);else localStorage.removeItem('ff:'+key)}catch{}
  theme();home();prefs();
}
function sample(){
  return {name:t('海湾帆影.mp4','Sailing.mp4'),art:'coast',sample:true,width:1170,height:2532,duration:168.53,codec:'HEVC',pixel:'yuvj420p',audio:t('AAC 双声道','AAC stereo'),bytes:179200000};
}
function hlsSample(name,remote=false){
  const hls=parseHLS('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=4200000,RESOLUTION=1920x1080\nhigh.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=2100000,RESOLUTION=1280x720\nmedium.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=980000,RESOLUTION=854x480\nlow.m3u8');
  return {name:name||t('山间落日.m3u8','Sunset.m3u8'),hls,art:'ridge',sample:true,remote,duration:192,count:32,codec:'H.264 High',pixel:'yuv420p',audio:t('AAC 双声道','AAC stereo')};
}
function linkSheet(){
  dialog(t('粘贴 M3U8 链接','Paste an M3U8 link'),`<input type="url" id="linkInput" placeholder="https://…/index.m3u8" aria-label="M3U8 URL" inputmode="url" autocomplete="off" autocapitalize="none" spellcheck="false" maxlength="8192">
    <div id="linkError" role="alert" class="danger" hidden></div><p>${t('原型仅检查 HTTPS 链接格式，用示例清单演示后续步骤，不会连接源站。','Only the HTTPS URL format is checked. A sample playlist opens without contacting the site.')}</p>
    ${btn('check-link',t('用示例清单继续','Continue with sample'),'primary')}${btn('paste-example',t('填入示例链接','Insert example URL'),'text')}`);
  $('linkInput').focus();
  $('linkInput').onkeydown=e=>{if(e.key==='Enter')linkCheck()};
}
function linkCheck(){
  try{
    const raw=$('linkInput').value.trim();
    if(!/^https:\/\/[^/\s]/i.test(raw)||/[\s\\]/.test(raw))throw Error();
    const url=new URL(raw);
    if(url.protocol!=='https:' || url.username || url.password || !/\.m3u8$/i.test(url.pathname))throw Error();
    begin(hlsSample(url.hostname,true));
  }catch{
    $('linkError').hidden=false;
    $('linkError').textContent=t('请输入以 https:// 开头的 .m3u8 直链。','Enter a direct HTTPS link to an .m3u8 file.');
  }
}
function receive(){
  dialog(t('模拟从其他 App 分享','Simulate incoming share'),`<p>${t('选择要从“文件”分享给 VTRFX 的示例。','Pick a sample to share from Files to VTRFX.')}</p><div class="panel">${row('shared-video',thumb('coast'),sample().name,'MP4 · 179.20 MB')}${row('shared-hls',thumb('ridge'),hlsSample().name,'M3U8')}</div>`);
}
function shared(hls){
  source=hls?hlsSample():sample();
  dialog(t('已接收 · 演示','Received · Demo'),`<div class="panel">${row('accept',thumb(source.art),source.name,t('待选择转换方式','Ready to set up'))}</div>${btn('accept',t('打开 VTRFX 继续','Open VTRFX'),'primary')}${btn('discard',t('移除示例','Remove sample'),'danger')}`);
}
function explain(error){
  if(zh())return escapeText(error.message);
  const messages={INVALID:'The file is not a valid playlist.',LIVE:'This playlist has not ended. Choose on-demand video.',MISSING:'The playlist is incomplete. Choose a complete copy.',ENCRYPTED:'Only unencrypted, authorized video is supported.',UNSUPPORTED:'This playlist structure is not supported.',LIMIT:'Choose a smaller playlist.'};
  return messages[error.code] || 'Cannot inspect this file. Choose a local, unencrypted, single-track MP4 or a complete M3U8 playlist.';
}
function failure(msg,retry){
  show('error',`${header(t('检查素材','Check source'))}<div class="grow"></div><section class="wrap center column"><div class="symbol">${icon('warn')}</div><h2>${t('无法继续','Unable to continue')}</h2><p role="alert">${msg}</p></section><div class="grow"></div><div class="cta">${btn('pick-file',t('重新选择文件','Choose another file'),'primary')}${retry?btn('retry-file',t('重试','Retry'),'text'):''}</div>`);
}
async function inspect(file){
  if(!file)return;
  lastFile=file;
  show('reading',header(t('读取文件','Reading file'))+`<div class="grow"></div><p class="wrap center">${escapeText(file.name)}</p><div class="grow"></div>`);
  const id=token;
  try{
    const meta={name:file.name,bytes:file.size,file};
    if(/\.m3u8$/i.test(file.name)){
      if(file.size>4194304)throw Object.assign(Error('清单超过 4 MB，请选择较小的清单。'),{code:'LIMIT'});
      meta.hls=parseHLS(await file.text());
      if(meta.hls.variants.length>256)throw Object.assign(Error('清晰度选项过多，请直接选择子清单。'),{code:'LIMIT'});
      meta.duration=meta.hls.duration;meta.count=meta.hls.count;
    }else if(/\.mp4$/i.test(file.name)){
      Object.assign(meta,await readMP4(file));
      if(!meta.hasAudio)meta.audio=t('无音轨','No audio');
      if(!zh()&&meta.audio)meta.audio=meta.audio.replace('双声道','stereo').replace('单声道','mono');
    }else throw Error('请选择 MP4 视频或 M3U8 清单。');
    if(id===token)begin(meta);
  }catch(err){if(id===token)failure(explain(err),true)}
}
function begin(item){
  source=item;mode=item.hls?'merge':'copy';quality='high';selection=0;playlistError=false;configure();
}
const currentVariant=()=>source.hls?.variants[selection]??source;
const field=(label,value)=>`<div><small>${label}</small><span class="num">${value}</span></div>`;
function configure(keep=false,focus=''){
  const prev=page.scrollTop, h=source.hls;
  const label=source.sample?t('示例素材','Sample'):h?t('本地清单','Local playlist'):t('本地视频','Local video');
  const where=source.remote?t('链接演示','Link demo'):label;
  const m=mode==='copy';
  const radio=active=>`<span class="radio">${active?icon('check'):''}</span>`;
  const choice=(key,ic,title,sub)=>btn(key,`${icon(ic)}<div class="fill"><strong>${title}</strong><p>${sub}</p></div>${radio(key===mode)}`,'choice',`aria-pressed="${key===mode}"`);
  const v=h?.variants || [];
  const section=h?
    `<h2>${v.length?t('选择清晰度','Choose resolution'):t('合并为 MP4','Merge into MP4')}</h2>
    ${v.length?`<select id="variant" aria-label="${t('清晰度','Resolution')}">${v.map((x,i)=>`<option value="${i}" ${selection===i?'selected':''}>${escapeText(x.label)}</option>`).join('')}</select>`:''}
    <div class="panel detail column">
      <h3>${icon('list')} ${t('按顺序合并分片','Combine in playlist order')}</h3>
      <p>${source.sample?t('示例共 32 段。合并为一个 MP4，优先保留音视频原编码。','32 sample segments. Keep the original tracks where possible.'):h.kind==='master'?t('已读取主清单，未读取子清单。分片数和时长未知。','Master playlist read. Child playlists, segment count and duration are unverified.'):t('已解析清单，尚未检查分片内容。','Playlist parsed. Segment contents have not been verified.')}</p>
      ${source.sample?btn('missing',t('模拟缺少分片','Simulate missing segment'),'text'):`<p class="note">${h.remote?t('原型不会请求远程资源。','No remote requests in the prototype.'):t('本地相对路径可能需要补选文件夹。','Relative paths may require selecting a folder.')}</p>${!h.remote&&h.kind==='media'?btn('folder',icon('folder')+t('检查分片文件名','Check segment names'),'secondary'):''}`}
      ${source.folderStatus?`<p role="status" class="note ${playlistError?'danger':'brand'}">${source.folderStatus}</p>`:''}
    </div>`:
    `<h2>${t('转换方式','Conversion mode')}</h2>
    ${choice('copy','shield',t('无损重封装','Lossless remux'),t('不重新编码，保留原画质和声音。文件大小通常接近原片。','Keep the original video and audio streams. Size usually stays similar.'))}
    ${choice('compress','shrink',t('兼容压缩 · H.264','Compress · H.264'),t('保持原分辨率，提升播放兼容性。会重新编码，画质有损。','Keep the resolution and improve compatibility. Re-encoding reduces quality.'))}
    ${!m?`<div class="segments">${['high','small'].map((q,i)=>btn(q,i?t('体积优先','Smaller size'):t('画质优先','Higher quality'),'',`aria-pressed="${quality===q}"`)).join('')}</div>`:''}
    <div class="panel detail between"><span class="minor">${t('视频编码','Video codec')}</span><strong class="num">${source.codec||unknown()} → ${m?(source.codec||t('原编码','Original')):'H.264 High'}</strong></div>`;
  show('choose',`${header(t('转换设置','Conversion settings'))}<div class="wrap column">
    <div class="panel cover">
      <div class="flex">${thumb(source.art)}<div class="fill">${filename()}${tag(where)} ${tag(h?'M3U8':source.codec||'MP4')}</div>
      ${source.file&&!h?circle('play','play',t('播放原片','Play original')):''}</div>
      <div class="fact lined">${field(t('时长','Duration'),time(source.duration,true))}${h?field(t('分片数','Segments'),source.count||unknown()):field(t('文件大小','File size'),size(source.bytes))}
      ${field(t('分辨率','Resolution'),resolution(currentVariant()))}${h?field(t('清单类型','Playlist'),v.length?t('主清单','Master'):t('点播','VOD')):field(t('音频','Audio'),source.audio||unknown())}</div>
    </div>${section}</div><div class="grow"></div>
    <div class="cta"><p class="note">${note()}</p>${btn('start',t('演示','Demo · ')+(h?t('合并为 MP4','Merge into MP4'):m?t('无损重封装','Lossless remux'):t('转为 H.264','Convert to H.264')),'primary')}</div>`);
  if(v.length)$('variant').onchange=e=>{selection=Number(e.target.value);configure(true,'variant')};
  if(keep){
    page.scrollTop=prev;
    const active=focus==='variant'?$('variant'):page.querySelector(`[data-action="${focus}"]`);
    if(active)active.focus({preventScroll:true});
  }
}
function verifyNames(files){
  if(!files.length||view!=='choose'||!source.hls)return;
  const refs=[...source.hls.maps,...source.hls.segments];
  const listed=new Set(Array.from(files,x=>x.webkitRelativePath.split('/').slice(1).join('/')));
  const absent=refs.filter(uri=>{
    try{return !listed.has(decodeURIComponent(uri.split(/[?#]/)[0]).replace(/^(\.\/)+/,''))}
    catch{return true}
  }).length;
  playlistError=absent>0;
  source.folderStatus=absent?t(`有 ${absent} 项路径不匹配，请重选清单所在文件夹。`,`${absent} paths not found. Choose the playlist folder again.`):t(`${refs.length} 项路径均匹配，仅核对了文件名。`,`All ${refs.length} paths match. Only names were checked.`);
  configure(true,'folder');
}
function play(){
  dialog(t('原片预览','Original video'),`<video controls playsinline></video><p class="note" id="playNote">${t('播放本机选入的原片。','Playing the local input.')}</p>`);
  const video=sheet.querySelector('video');
  playURL=URL.createObjectURL(source.file);
  video.onerror=()=>{if($('playNote'))$('playNote').textContent=t('浏览器无法播放该编码，仍可查看参数。','This browser cannot play this codec. Metadata is still available.')};
  video.src=playURL;
}
function start(){
  if(playlistError){missing();return}
  show('working',`${header(t('转换演示','Conversion demo'),'cancel')}<div class="grow"></div>
  <div class="wrap center column"><div class="ring" role="progressbar" aria-label="${t('演示进度','Simulated progress')}" aria-valuemin="0" aria-valuemax="100" id="ring"><span id="percent"></span></div>
  <h2 id="phase"></h2><p>${escapeText(source.name)}</p><p class="note">${note()}</p></div>
  <div class="grow"></div><div class="cta">${btn('cancel',t('取消转换','Cancel conversion'),'secondary')}</div>`);
  progress=0;paused=false;
  const step=()=>{
    if(paused)return;
    $('ring').setAttribute('aria-valuenow',progress);
    $('ring').style.setProperty('--percent',progress+'%');
    $('percent').textContent=progress+'%';
    $('phase').textContent=progress>=92?t('正在检查成片','Checking output'):mode==='copy'?t('正在重封装','Remuxing'):mode==='compress'?t('正在转为 H.264','Encoding H.264'):source.count?t(`正在合并 ${Math.ceil(source.count*progress/92)} / ${source.count} 段`,`Merging ${Math.ceil(source.count*progress/92)} / ${source.count} segments`):t('正在合并分片','Merging segments');
    if(progress>=100){result();return}
    progress+=2;
  };
  step();timer=setInterval(step,70);
}
function askCancel(){
  dialog(t('取消本次转换？','Cancel conversion?'),`<p>${t('取消后返回设置，保留已选素材。','Return to settings and keep the selected input.')}</p>${btn('abandon',t('确认取消','Cancel conversion'),'danger')}${btn('dismiss',t('继续转换','Keep going'),'secondary')}`);
}
function missing(){
  dialog(t('分片不完整','Missing segments'),`<p>${source.sample?t('演示 · 第 12 段缺失。可以补选文件夹或重新获取分片。','Demo · Segment 12 is missing. Choose the folder or fetch the segment again.'):source.folderStatus}</p>${source.sample?btn('retry',t('模拟补齐并重试','Simulate recovery and retry'),'primary'):btn('folder',t('重新选择文件夹','Select folder again'),'primary')}${btn('dismiss',t('返回设置','Back to settings'),'text')}`);
}
function filename(){
  if(source.name.length<=26)return '<strong>'+escapeText(source.name)+'</strong>';
  const chars=Array.from(source.name);
  return '<details><summary>'+escapeText(chars.slice(0,12).join(''))+'…'+escapeText(chars.slice(-8).join(''))+'</summary><p class="note">'+escapeText(source.name)+'</p></details>';
}
function result(){
  const compressed=mode==='compress',merge=mode==='merge',example=source.sample;
  const actual=example?t('示例成片','Sample'):t('目标','Target');
  const heading=merge?t('已演示合并','Merge demo'):compressed?t('已演示兼容压缩','Compression demo'):t('已演示无损重封装','Remux demo');
  const n=unknown(), original=t('原片','Source');
  const expected=compressed?'H.264 High':source.codec||t('保留原编码','Keep codec');
  const res=resolution(currentVariant()),duration=time(source.duration,true);
  const outBytes=!example?null:merge?[100800000,50400000,23520000][selection]:compressed?(quality==='high'?81600000:57350000):source.bytes;
  const diff=source.bytes-outBytes;
  const rows=[
    [t('视频编码','Codec'),source.codec||n,expected],
    [t('像素格式','Pixels'),source.pixel||n,compressed?'yuv420p':source.pixel||n],
    [t('音频','Audio'),source.audio||n,source.audio||n],
    [t('分辨率','Resolution'),res,res],
    [t('时长','Duration'),duration,duration],
    [t('文件大小','File size'),merge?t('分片','Segments'):size(source.bytes),example?size(outBytes):t('未生成','Not created')]
  ];
  const sub=example&&diff>0?t(`示例节省 ${size(diff)}，约 ${Math.round(diff/source.bytes*100)}%`,`Sample savings: ${size(diff)} (${Math.round(diff/source.bytes*100)}%)`):merge?t('目标为一个独立 MP4 文件','Targeting a standalone MP4'):compressed?t('目标为 H.264 High，保留原分辨率','Targeting H.264 High at the original resolution'):t('目标为保留原编码，不压缩音画','Keep original tracks without re-encoding');
  show('result',`${header(t('转换对比','Comparison'),'edit')}
    <div class="wrap column"><div class="success center"><div class="circle flex" style="justify-content:center">${icon('check')}</div><h1>${heading}</h1><p class="brand bold">${sub}</p></div>
    <div class="panel result">
    <div class="flex result-source">${thumb(source.art)}<div class="fill">${filename()}<p class="note">${merge?t('合并为 MP4','Merge into MP4'):compressed?(quality==='high'?t('画质优先','Higher quality'):t('体积优先','Smaller size')):t('保留原编码','Keep streams')}</p></div>${source.file&&!merge?circle('play','play',t('播放原片','Play original')):''}</div>
    <table aria-label="${t('参数对比','Comparison')}"><tbody><tr><th>${t('项目','Property')}</th><th>${original}</th><th>${actual}</th></tr>
    ${rows.map(([label,src,out])=>`<tr><th scope="row">${label}</th><td>${escapeText(src)}</td><td class="${src!==out?'brand':''}">${escapeText(out)}</td></tr>`).join('')}</tbody></table></div>
    <p class="note center">${example?t('以上为示例数据，未生成视频文件。','Sample values only. No video was created.'):t('左栏为本机读取结果，右栏为预期目标。原型不执行转码或合并。','Local input and intended output only. No conversion or merge was run.')}</p></div>
    <div class="grow"></div><div class="cta">${btn('save',icon('save')+t('演示保存与分享','Simulate save or share'),'primary')}
    <div class="between">${btn('edit',t('更改设置','Edit settings'),'text')}${btn('home',t('返回首页','Back to home'),'text')}</div></div>`);
}
function save(){
  dialog(t('保存与分享 · 演示','Save and share · Demo'),`<p>${note()}</p><div class="panel">${row('sim-file',icon('folder'),t('保存到文件','Save to Files'))}${row('sim-photo',icon('film'),t('存入相册','Save to Photos'))}${row('sim-share',icon('share'),t('系统分享','Share'))}</div>${btn('dismiss',t('取消','Cancel'),'text')}`);
}
const actions={
  'home':home,'prefs':prefs,'dismiss':dismiss,'sample':()=>begin(sample()),'sample-hls':()=>begin(hlsSample()),
  'link':linkSheet,'check-link':linkCheck,'paste-example':()=>{$('linkInput').value='https://example.org/sunset.m3u8';$('linkError').hidden=true},
  'pick-video':()=>$('videoPick').click(),'pick-file':()=>$('filePick').click(),'folder':()=>{dismiss();$('folderPick').click()},
  'retry-file':()=>inspect(lastFile),'play':play,'receive':receive,'shared-video':()=>shared(false),'shared-hls':()=>shared(true),
  'accept':()=>begin(source),'discard':home,'start':start,'edit':()=>configure(),'missing':missing,'retry':start,
  'cancel':askCancel,'abandon':()=>configure(),'save':save,
};
document.addEventListener('click',e=>{
  const control=e.target.closest('[data-action]');
  if(!control)return;
  const key=control.dataset.action;
  if(key.startsWith('look-'))setPref('appearance',key.slice(5));
  else if(key.startsWith('lang-'))setPref('language',key.slice(5));
  else if(key==='copy'||key==='compress'){mode=key;configure(true,key)}
  else if(key==='small'||key==='high'){quality=key;configure(true,key)}
  else if(key.startsWith('sim-')){
    const choice=control.textContent;
    dialog(t('演示结束','End of demo'),`<p>${t(`已选择“${choice}”。此处仅展示操作流程，没有写入或发送文件。`,`Selected “${choice}”. No files were written or sent.`)}</p>${btn('home',t('返回首页','Back to home'),'primary')}${btn('dismiss',t('查看对比','View comparison'),'text')}`);
  }else actions[key]?.();
});
for(const id of ['videoPick','filePick','folderPick']){
  $(id).onchange=e=>{
    const files=Array.from(e.target.files);
    e.target.value='';
    if(id==='folderPick')verifyNames(files);
    else inspect(files[0]);
  };
}
home();
