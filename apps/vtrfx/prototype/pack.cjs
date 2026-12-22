// Export the same assets in one self-contained file, with a scoped offline policy.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const load = name => fs.readFileSync(path.join(__dirname,name),'utf8');
const data = name => 'data:image/svg+xml;base64,'+Buffer.from(load(name+'.svg')).toString('base64');
const art = {coast:data('coast'),ridge:data('ridge')};
const css = load('style.css').replace('url(coast.svg)','url("'+art.coast+'")');
const js = ['mp4.js','hls.js','app.js'].map(load).join('\n')
  .replace('src="${type}.svg"','src="${art[type]}"');
const code = 'const art = '+JSON.stringify(art)+';\n'+js;
const hash = crypto.createHash('sha256').update(code).digest('base64');
const html = load('index.html')
  .replace(/<script src=.*?<\/script>\n/g,'')
  .replace('<link rel="stylesheet" href="style.css">',()=>'<style>'+css+'</style>')
  .replace('</body>',()=>'<script>'+code+'</script>\n</body>')
  .replace("script-src 'self' file:; style-src 'self' 'unsafe-inline' file:; img-src 'self' file: data:", "script-src 'sha256-"+hash+"'; style-src 'unsafe-inline'; img-src data:");
fs.writeFileSync(path.resolve(__dirname,'../VTRFX.html'),html);
