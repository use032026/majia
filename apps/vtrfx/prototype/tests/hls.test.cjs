'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
require('../hls.js');
const { parseHLS } = globalThis;

function rejects(text, code, message = /[\u4e00-\u9fff]/) {
  assert.throws(() => parseHLS(text), error => {
    assert.ok(error instanceof Error);
    assert.equal(error.code, code);
    assert.match(error.message, message);
    assert.doesNotMatch(error.message, /https?:|secret|token|\.invalid/i);
    return true;
  });
}

const header = '#EXTM3U\n';
const end = '\n#EXT-X-ENDLIST';
const ts = '#EXTINF:3.5,\n1.ts';

test('TS point-in-time duration and file order survive BOM, comments, CRLF and sequence numbers', () => {
  const text = ['\ufeff#EXTM3U', '#EXT-X-TARGETDURATION:5', '#EXT-X-MEDIA-SEQUENCE:354',
    '#EXT-X-KEY:METHOD=NONE', '#EXTINF:4.125,片段', '录制/001.ts', '# a comment',
    '#EXTINF:3.5,', '录制/002.ts', '', '#EXT-X-ENDLIST'].join('\r\n');
  assert.deepEqual(parseHLS(text), {
    kind: 'media', variants: [], count: 2, duration: 7.625, maps: [],
    segments: ['录制/001.ts', '录制/002.ts'], remote: false,
  });
});

test('fMP4 retains init map and HTTPS references without network access', () => {
  const map = 'https://video.invalid/init.mp4?sign=aa,bb';
  const manifest = header + '#EXT-X-MAP:URI="' + map + '"\n#EXTINF:2,\nv1.m4s?part=1' + end;
  const result = parseHLS(manifest);
  assert.deepEqual(result.maps, [map]);
  assert.deepEqual(result.segments, ['v1.m4s?part=1']);
  assert.equal(result.remote, true);
  assert.equal(parseHLS(header + '#EXTINF:1,\nhttps://video.invalid/a.ts' + end).remote, true);
});

test('master playlist presents variants in source order with no guessed duration', () => {
  const text = [
    '#EXTM3U', '#EXT-X-VERSION:6',
    '#EXT-X-STREAM-INF:CODECS="avc1.640028,mp4a.40.2",BANDWIDTH=4200000,RESOLUTION=1920x1080',
    'hi/playlist.m3u8', '#EXT-X-STREAM-INF:BANDWIDTH=800000', 'https://video.invalid/lo.m3u8?token=secret',
  ].join('\n');
  assert.deepEqual(parseHLS(text), {
    kind: 'master', count: 0, duration: 0, segments: [], maps: [], remote: true,
    variants: [
      { label: '1080p · 4.2 Mbps', width: 1920, height: 1080, bandwidth: 4200000, uri: 'hi/playlist.m3u8' },
      { label: '800 kbps', width: 0, height: 0, bandwidth: 800000, uri: 'https://video.invalid/lo.m3u8?token=secret' },
    ],
  });
});

test('rejects encrypted masters and media without including a key URI', () => {
  for (const tag of ['#EXT-X-SESSION-KEY', '#EXT-X-KEY']) {
    rejects(header + tag + ':METHOD=SAMPLE-AES,URI="https://secret.invalid/"\n' + ts + end, 'ENCRYPTED');
  }
});

test('rejects open-ended and partial live playlists', () => {
  rejects(header + ts, 'LIVE');
  rejects(header + '#EXT-X-PART:DURATION=1,URI="sample.ts"', 'LIVE');
});

test('missing URIs and EXT-X-GAP identify the missing entry without guessing from filenames', () => {
  rejects(header + ts + '\n#EXTINF:1,' + end, 'MISSING', /第 2 段/);
  rejects(header + ts + '\n#EXTINF:1,\n' + ts + end, 'MISSING', /第 2 段/);
  rejects(header + ts + '\n#EXT-X-GAP\n' + ts + end, 'MISSING', /第 2 段/);
  rejects(header + '#EXT-X-STREAM-INF:BANDWIDTH=1000', 'MISSING', /第 1 个子清单/);
  rejects(header + '#EXTINF:1,\nfoo.m4s' + end, 'MISSING', /初始化段/);
  rejects(header + end, 'MISSING');
});

test('rejects malformed tags, invalid durations, missing headers and mixed playlist types', () => {
  for (const value of ['0', '-1', '3s', '12.3.4', 'Infinity', 'NaN', '1e300', '']) {
    rejects(header + '#EXTINF:' + value + ',\n1.ts' + end, 'INVALID');
  }
  for (const body of [
    'a.ts', '#EXT-X-MAP:URI="bad', '#EXT-X-MAP:URI="a",URI="b"', '#EXT-X-MAP:BYTES=1',
    '#EXT-X-STREAM-INF:BANDWIDTH=0\nv.m3u8', '#EXT-X-STREAM-INF:BANDWIDTH=1\nv.m3u8\n' + ts,
    '#EXT-X-KEY :METHOD=AES-128\n' + ts, '#EXTINF:1,\nhttps://?secret',
  ]) rejects(header + body + end, 'INVALID');
  rejects(null, 'INVALID');
  rejects('<html>secret</html>', 'INVALID');
  rejects('x'.repeat(4 * 1024 * 1024 + 1), 'LIMIT');
});

test('unsupported tracks, time discontinuity, byte ranges and URL schemes fail closed', () => {
  for (const tag of [
    '#EXT-X-MEDIA:TYPE=AUDIO,URI="audio.m3u8"', '#EXT-X-DISCONTINUITY',
    '#EXT-X-I-FRAMES-ONLY', '#EXT-X-BYTERANGE:100@0', '#EXT-X-MAP:URI="m",BYTERANGE="1@0"',
  ]) rejects(header + tag + '\n' + ts + end, 'UNSUPPORTED');
  for (const uri of ['http://secret.invalid/', 'file:///foo', 'data:text/html,secret',
    'https://user:secret@video.invalid/', 'https://video.invalid/{$token}/part.ts']) {
    rejects(header + '#EXTINF:1,\n' + uri + end, 'UNSUPPORTED');
  }
});
