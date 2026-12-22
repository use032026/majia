// Our sail and film-strip image, built from the artwork in the approved prototype.
const fs=require('node:fs'),{chromium}=require('playwright');
const dest='ios/Runner/Assets.xcassets/';
const icon='<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 40"><rect x="-2" y="-2" width="44" height="44" fill="#00695f"/><path fill="#f7fff6" d="M6 26h28l-6 6H12zM8 23l13-17v17z"/><path fill="#ffbf76" d="M24 12l8 11h-8z"/></svg>';
(async()=>{
 const b=await chromium.launch({channel:'chrome'});
 try{
 const p=await b.newPage();
 const render=async(svg,w,h,to,radius=0)=>{
   const data=await p.evaluate(async({svg,w,h,radius})=>{
    const img=new Image();
    img.src='data:image/svg+xml;charset=utf-8,'+encodeURIComponent(svg);
    await img.decode();
    const canvas=document.createElement('canvas');
    canvas.width=w;canvas.height=h;
    const ctx=canvas.getContext('2d',{alpha:radius>0});
    if(radius){ctx.beginPath();ctx.roundRect(0,0,w,h,radius);ctx.clip()}
    ctx.drawImage(img,0,0,w,h);
    return canvas.toDataURL('image/png').split(',')[1];
   },{svg,w,h,radius});
   if(to.includes('AppIcon'))await require('sharp')(Buffer.from(data,'base64')).removeAlpha().png().toFile(to);
   else fs.writeFileSync(to,Buffer.from(data,'base64'));
 };
 for(const item of JSON.parse(fs.readFileSync(dest+'AppIcon.appiconset/Contents.json')).images){
   const n=parseFloat(item.size)*parseFloat(item.scale);
   await render(icon,n,n,dest+'AppIcon.appiconset/'+item.filename);
 }
 for(const scale of [1,2,3])await render(icon,72*scale,72*scale,dest+'LaunchImage.imageset/LaunchImage'+(scale===1?'':'@'+scale+'x')+'.png',20*scale);
 await render(icon,180,180,'assets/mark.png',50);
 await render(fs.readFileSync('prototype/coast.svg','utf8'),1200,900,'assets/coast.png');
 }finally{await b.close()}
})();
