const assert = require('node:assert/strict');
const vm = require('node:vm');
const [, , script, wrapper] = process.argv;
const channel = 'CMSScriptMessageChannel';
const location = new URL(wrapper);
const target = new URLSearchParams(location.hash.split('?')[1]).get('url');

// WebKit can supply a fresh namespace once the previous JS wrapper dies.
function webkit() {
  let ref;
  return {
    get messageHandlers() {
      const handlers = ref?.deref() ?? { [channel]: {}, other: {} };
      ref = new WeakRef(handlers);
      return handlers;
    },
  };
}

const top = { location, webkit: webkit() };
function inject(window, history = { length: 2 }) {
  vm.runInNewContext(script, {
    window, top, parent: top, location: window.location, URL, URLSearchParams,
    history,
  });
}

// A fresh customer wrapper gets a single back target for the native child.
const navigation = [];
inject(top, {
  length: 1,
  replaceState: (_, __, url) => navigation.push(['replace', url]),
  pushState: (_, __, url) => navigation.push(['push', url]),
});
assert.deepEqual(navigation, [
  ['replace', '#/?__mini_route_child=1'],
  ['push', location.href],
]);

const child = { location: new URL(target), frameElement: {}, webkit: webkit() };
const unrelated = { ...child, location: new URL('#/other', target), webkit: webkit() };
const android = { location: child.location, frameElement: {}, [channel]: {} };
inject(top);
inject(child);
inject(unrelated);
inject(android);

function checkChannels() {
  assert.equal(child.webkit.messageHandlers[channel], undefined);
  assert.ok(child.webkit.messageHandlers.other);
  assert.ok(top.webkit.messageHandlers[channel]);
  assert.ok(unrelated.webkit.messageHandlers[channel]);
  assert.equal(android[channel], undefined);
}

checkChannels();
// WeakRef keeps its target alive until the end of the current JS job.
setImmediate(() => {
  global.gc();
  checkChannels();
});
