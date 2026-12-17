// Run locally with Node 25 and Chrome. No packages or deployed site required.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdir, mkdtemp, readFile, realpath, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { extname, join, sep } from 'node:path';
import { setTimeout as wait } from 'node:timers/promises';

const root = await realpath(new URL('../../website/', import.meta.url));
const output = join(import.meta.dirname, '../../.codex-build/site-check');
const chrome = process.env.CHROME_BIN || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const report = ['XJDFX website | Local browser checks', new Date().toISOString()];
const failures = new Set();
const languages = ['en', 'zh'];
const pages = ['index', 'privacy'];
const types = {
  '.html': 'text/html; charset=utf-8', '.css': 'text/css', '.js': 'text/javascript',
  '.png': 'image/png', '.jpg': 'image/jpeg', '.svg': 'image/svg+xml', '.webp': 'image/webp',
  '.woff2': 'font/woff2', '.ico': 'image/x-icon'
};
const server = createServer(async (req, res) => {
  try {
    const pathname = decodeURIComponent(new URL(req.url, 'http://127.0.0.1').pathname);
    const file = await realpath(join(root, pathname === '/' ? 'index.html' : pathname));
    const mime = types[extname(file)];
    assert(file.startsWith(root + sep) && mime && req.method === 'GET');
    const data = await readFile(file);
    res.writeHead(200, {
      'Content-Type': mime, 'Cache-Control': 'no-store',
      'Content-Security-Policy': "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; connect-src 'none'"
    }).end(data);
  } catch {
    if (req.url === '/favicon.ico') return res.writeHead(204).end();
    failures.add('Missing or blocked resource ' + req.url);
    res.writeHead(404).end();
  }
});

async function until(probe, what, timeout = 7000) {
  const deadline = Date.now() + timeout;
  do {
    const value = await probe();
    if (value) return value;
    await wait(65);
  } while (Date.now() < deadline);
  throw new Error('Timed out waiting for ' + what);
}

// Use a new profile and connect only to the Chrome process launched below.
async function connect(profile) {
  const tab = await until(async () => {
    try {
      const [port] = (await readFile(join(profile, 'DevToolsActivePort'), 'utf8')).split('\n');
      if (!/^\d+$/.test(port)) return false;
      const res = await fetch('http://127.0.0.1:' + port + '/json/list', { signal: AbortSignal.timeout(1000) });
      const tabs = await res.json();
      return tabs.find(t => t.type === 'page' && t.url === 'about:blank');
    } catch { return false; }
  }, 'headless Chrome', 20000);
  assert.equal(new URL(tab.webSocketDebuggerUrl).hostname, '127.0.0.1');
  socket = new WebSocket(tab.webSocketDebuggerUrl);
  await once(socket, 'open');
  const pending = new Map();
  let id = 0;
  socket.onmessage = event => {
    const msg = JSON.parse(event.data);
    if (msg.method === 'Runtime.exceptionThrown') failures.add(msg.params.exceptionDetails.exception?.description || msg.params.exceptionDetails.text);
    if (msg.method === 'Runtime.consoleAPICalled' && msg.params.type === 'error') {
      failures.add('Console error ' + msg.params.args.map(arg => arg.value || arg.description).join(' '));
    }
    if (msg.method === 'Network.requestWillBeSent') {
      const url = msg.params.request.url;
      if (!url.startsWith(base) && !url.startsWith('data:')) failures.add('Unexpected request ' + url);
    }
    if (!pending.has(msg.id)) return;
    const { resolve, reject, timer } = pending.get(msg.id);
    pending.delete(msg.id);
    clearTimeout(timer);
    if (msg.error) reject(new Error(msg.error.message));
    else resolve(msg.result);
  };
  return (method, params = {}) => new Promise((resolve, reject) => {
    const next = ++id;
    const timer = setTimeout(() => {
      pending.delete(next);
      reject(new Error(method + ' timed out'));
    }, 12000);
    pending.set(next, { resolve, reject, timer });
    socket.send(JSON.stringify({ id: next, method, params }));
  });
}

async function evaluate(fn, ...args) {
  const expression = '(' + fn.toString() + ')(...' + JSON.stringify(args) + ')';
  const response = await call('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
  if (response.exceptionDetails) throw new Error(response.exceptionDetails.exception?.description || response.exceptionDetails.text);
  return response.result.value;
}

async function openPage(page, query = '') {
  const url = base + page + '.html' + query;
  const nav = await call('Page.navigate', { url });
  assert(!nav.errorText, nav.errorText);
  await until(async () => {
    try {
      return await evaluate(expected => location.href === expected && document.readyState === 'complete', url);
    } catch { return false; }
  }, url);
  await evaluate(async () => {
    await document.fonts.ready;
    for (const image of document.images) {
      if (!image.complete && image.loading === 'lazy') image.scrollIntoView({ behavior: 'instant' });
      await image.decode();
    }
    window.scrollTo({ top: 0, behavior: 'instant' });
  });
}

async function click(selector, index = 0) {
  const position = await evaluate((selector, index) => {
    const el = document.querySelectorAll(selector)[index];
    if (!el) return null;
    el.scrollIntoView({ block: 'center', behavior: 'instant' });
    const rect = el.getBoundingClientRect();
    const x = rect.x + rect.width / 2, y = rect.y + rect.height / 2;
    return el.contains(document.elementFromPoint(x, y)) ? { x, y } : null;
  }, selector, index);
  assert(position, 'Click target obscured ' + selector + ' #' + index);
  for (const type of ['mousePressed', 'mouseReleased']) {
    await call('Input.dispatchMouseEvent', { type, ...position, button: 'left', clickCount: 1 });
  }
  await wait(90);
}

async function check(page, lang) {
  const state = await evaluate((lang, other) => {
    const all = selector => [...document.querySelectorAll(selector)];
    const visible = el => !!el.getClientRects().length && getComputedStyle(el).visibility !== 'hidden';
    const localized = all('[data-lang]').filter(visible);
    const links = all('a[data-local-page]').map(a => new URL(a.href));
    const key = lang === 'zh' ? 'Zh' : 'En';
    return {
      lang: document.documentElement.lang, preference: localStorage.getItem('xjdfx-language'),
      title: document.title, description: document.querySelector('meta[name="description"]')?.content,
      expectedTitle: document.body.dataset['title' + key], expectedDescription: document.body.dataset['description' + key],
      content: localized.some(el => el.textContent.trim()) && localized.every(el => el.dataset.lang === lang),
      links: links.some(url => url.pathname === '/' + other + '.html') &&
        links.every(url => url.origin === location.origin && url.searchParams.get('lang') === lang),
      overflow: Math.max(document.documentElement.scrollWidth, document.body.scrollWidth) - document.documentElement.clientWidth,
      images: [...document.images].map(img => img.complete && img.naturalWidth > 0 && img.naturalHeight > 0)
    };
  }, lang, page === 'index' ? 'privacy' : 'index');
  const label = page + ' ' + lang;
  assert.equal(state.lang, lang === 'zh' ? 'zh-Hans' : 'en', label + ' document language');
  assert.equal(state.preference, lang, label + ' language preference');
  assert(state.title && state.title === state.expectedTitle, label + ' title');
  assert(state.description && state.description === state.expectedDescription, label + ' description');
  assert(state.content && state.links, label + ' visible content and local links ' + JSON.stringify(state));
  assert(state.overflow <= 1, label + ' horizontal overflow ' + state.overflow + 'px');
  assert(state.images.length && state.images.every(Boolean), label + ' image loading');
  return state;
}

async function checkScenes(lang) {
  const selector = 'button[data-scene]';
  assert.equal(await evaluate(s => document.querySelectorAll(s).length, selector), 3);
  const images = new Set();
  for (let index = 0; index < 3; index++) {
    await click(selector, index);
    const src = await until(async () => {
      const source = await evaluate((index, lang) => {
        const button = document.querySelectorAll('button[data-scene]')[index];
        const img = [...document.querySelectorAll('.walkthrough img')].find(el =>
          el.getClientRects().length && getComputedStyle(el).visibility === 'visible' && Number(getComputedStyle(el).opacity) > 0);
        if (button.getAttribute('aria-expanded') !== 'true' || img?.dataset.lang !== lang ||
            img?.closest('[data-screen]')?.dataset.screen !== button.dataset.scene) return '';
        return img.complete && img.naturalWidth ? img.currentSrc : '';
      }, index, lang);
      return source && !images.has(source) && source;
    }, 'scene ' + index);
    images.add(src);
    await check('index', lang);
  }
  report.push('  Scenes ' + [...images].map(src => src.split('/').pop()).join(', '));
}

let browser, socket, call, base;
try {
  await mkdir(output, { recursive: true });
  const profile = await mkdtemp(join(output, 'chrome-'));
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  base = 'http://127.0.0.1:' + server.address().port + '/';
  browser = spawn(chrome, [
    '--headless=new', '--user-data-dir=' + profile, '--remote-debugging-address=127.0.0.1',
    '--remote-debugging-port=0', '--no-first-run', '--no-default-browser-check', '--disable-sync',
    '--disable-background-networking', '--disable-component-update', '--disable-extensions',
    '--no-proxy-server', '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1', 'about:blank'
  ], { stdio: 'ignore', env: { ...process.env, TMPDIR: output } });
  await once(browser, 'spawn');
  call = await connect(profile);
  const version = await call('Browser.getVersion');
  report.push(version.product + ' | loopback HTTP | new isolated profile');
  for (const domain of ['Page', 'Runtime', 'Network']) await call(domain + '.enable');

  await openPage('index');
  for (const lang of languages) {
    await call('Emulation.setUserAgentOverride', {
      userAgent: version.userAgent, acceptLanguage: lang === 'zh' ? 'zh-CN,zh' : 'en-US,en'
    });
    for (const page of pages) {
      await evaluate(() => localStorage.clear());
      await openPage(page);
      assert.equal(await evaluate(() => navigator.language.split('-')[0]), lang);
      await check(page, lang);
      const other = lang === 'zh' ? 'en' : 'zh';
      await click('[data-language-option=' + other + ']');
      await check(page, other);
      await openPage(page === 'index' ? 'privacy' : 'index');
      await check(page === 'index' ? 'privacy' : 'index', other);
      await openPage(page, '?lang=' + lang);
      await check(page, lang);
      const next = page === 'index' ? 'privacy' : 'index';
      await click('a[data-local-page][href^="' + next + '.html"]');
      await until(async () => {
        try {
          return await evaluate((page, lang) => document.readyState === 'complete' &&
            location.pathname === '/' + page + '.html' && new URL(location.href).searchParams.get('lang') === lang, next, lang);
        } catch { return false; }
      }, 'local page navigation');
      await check(next, lang);
      report.push('PASS ' + page + ' | browser ' + lang + ' | click ' + other + ' | stored choice on other page | query override | click to ' + next);
    }
  }
  for (const [mode, width, height] of [['desktop', 1440, 900], ['phone', 390, 844], ['narrow', 320, 640]]) {
    await call('Emulation.setDeviceMetricsOverride', { width, height, mobile: mode !== 'desktop', deviceScaleFactor: 1 });
    for (const page of pages) {
      for (const lang of languages) {
        await openPage(page, '?lang=' + lang);
        await wait(250);
        const state = await check(page, lang);
        if (mode !== 'narrow') {
          const { data } = await call('Page.captureScreenshot', { format: 'png', fromSurface: true });
          await writeFile(join(output, [mode, page, lang].join('-') + '.png'), Buffer.from(data, 'base64'));
        }
        report.push(['PASS ' + width + 'x' + height, page, state.lang, state.title,
          'images loaded ' + state.images.length, state.overflow + 'px overflow'].join(' | '));
        if (page === 'index') await checkScenes(lang);
        const other = lang === 'zh' ? 'en' : 'zh';
        await click('[data-language-option=' + other + ']');
        const changed = await check(page, other);
        assert.notEqual(changed.title, state.title);
        assert.notEqual(changed.description, state.description);
      }
    }
  }
} catch (error) {
  failures.add(error.stack);
} finally {
  if (browser?.pid && browser.exitCode === null && !browser.signalCode) {
    const ended = once(browser, 'exit');
    if (socket?.readyState === WebSocket.OPEN) socket.send(JSON.stringify({ id: 999999, method: 'Browser.close' }));
    const stop = setTimeout(() => browser.kill('SIGTERM'), 2500);
    const force = setTimeout(() => browser.kill('SIGKILL'), 6000);
    await ended;
    clearTimeout(stop);
    clearTimeout(force);
  }
  socket?.close();
  server.closeAllConnections();
  await new Promise(resolve => server.close(resolve));
  for (const error of failures) report.push('FAIL ' + error);
  report.push(failures.size ? 'FAILED' : 'PASS | language, local links, metadata, images, scenes, viewport fit',
    'Local Chrome emulation only. Public hosting, email delivery and physical devices were not tested.');
  await writeFile(join(import.meta.dirname, 'WEB_QA.txt'), report.join('\n') + '\n');
  console.log(report.join('\n'));
  process.exitCode = failures.size ? 1 : 0;
}
