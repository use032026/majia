const { test } = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
require('../mp4.js');

const bytes = Buffer.from;
const blank = Buffer.alloc;
function u32(value) {
  const data = blank(4);
  data.writeUInt32BE(value);
  return data;
}
function box(type, ...parts) {
  const data = Buffer.concat(parts);
  return Buffer.concat([u32(8 + data.length), bytes(type), data]);
}
function track(role, sample, tkhd = blank(0)) {
  const hdlr = box('hdlr', blank(8), bytes(role));
  const stsd = box('stsd', u32(0), u32(1), sample);
  return box('trak', tkhd, box('mdia', hdlr, box('minf', box('stbl', stsd))));
}
function hevc(depth = 8) {
  const config = blank(23);
  config[0] = 1;
  config[16] = 0xfd;
  config[17] = config[18] = 0xf8 | (depth - 8);
  const color = box('colr', bytes('nclx'), blank(6), bytes([0x80]));
  const entry = blank(78);
  entry.writeUInt16BE(2532, 24);
  entry.writeUInt16BE(1170, 26);
  const tkhd = blank(96);
  tkhd[0] = 1;
  tkhd.writeInt32BE(65536, 56);
  tkhd.writeInt32BE(-65536, 64);
  tkhd.writeUInt32BE(2532 * 65536, 88);
  tkhd.writeUInt32BE(1170 * 65536, 92);
  return track('vide', box('hvc1', entry, box('hvcC', config), color), box('tkhd', tkhd));
}
function aac(channels) {
  const asc = bytes([0x05, 0x02, 0x12, channels << 3]);
  const decoder = Buffer.concat([bytes([0x04, 17, 0x40]), blank(12), asc]);
  const esds = box('esds', u32(0), bytes([3, 0x80, 0x80, 0x80, 22, 0, 1, 0]), decoder);
  const entry = blank(28);
  entry.writeUInt16BE(2, 16);
  return track('soun', box('mp4a', entry, esds));
}
const mvhd = box('mvhd', bytes([1]), blank(19), u32(1000), u32(0), u32(168530));
const mdat = box('mdat', bytes([1, 2, 3, 4]));
const synthetic = (...tracks) => new Blob([mdat, box('moov', mvhd, ...tracks)]);

test('real video, local file, no audio', async () => {
  const raw = readFileSync(join(__dirname, 'samples', 'shore.mp4'));
  const file = new Blob([raw], { type: 'video/mp4' });
  assert.deepEqual(await readMP4(file), {
    width: 640, height: 360, codec: 'H.264 High', pixel: 'yuv420p', duration: 3, audio: null, hasAudio: false,
  });
});

test('portrait display size from rotation, full range HEVC, AAC and 64-bit movie duration', async () => {
  assert.deepEqual(await readMP4(synthetic(aac(2), hevc())), {
    width: 1170, height: 2532, codec: 'HEVC', pixel: 'yuvj420p', duration: 168.53, audio: 'AAC 双声道', hasAudio: true,
  });
});

test('10-bit chroma depth and mono AAC despite the legacy two-channel field', async () => {
  const info = await readMP4(synthetic(hevc(10), aac(1)));
  assert.equal(info.pixel, 'yuv420p10le');
  assert.equal(info.audio, 'AAC 单声道');
});

test('unidentified sample entry carries no invented dimensions, timing, codec or pixel format', async () => {
  const video = track('vide', box('abcd', blank(78)));
  assert.deepEqual(await readMP4(new Blob([box('moov', video), mdat])), {
    width: null, height: null, duration: null, codec: null, pixel: null, audio: null, hasAudio: false,
  });
});

test('skips a large extended-size media body and reads only the index', async () => {
  const end = 2 ** 32 + 32;
  const header = Buffer.concat([u32(1), bytes('mdat'), u32(1), u32(32)]);
  const index = box('moov', mvhd, hevc());
  const reads = [];
  const sparseFile = {
    size: end + index.length,
    slice(a, b) {
      reads.push([a, b]);
      if (a === 0) return new Blob([header]);
      return new Blob([index.subarray(a - end, b - end)]);
    },
  };
  assert.equal((await readMP4(sparseFile)).codec, 'HEVC');
  assert.deepEqual(reads, [[0, 16], [end, end + 16], [end + 8, sparseFile.size]]);
});

test('rejects oversized movie index before trying to read the body', async () => {
  const size = 32 * 1024 * 1024;
  const file = { size, slice(a, b) {
    assert.equal(b, 16);
    return new Blob([u32(size), bytes('moov'), blank(8)]);
  } };
  await assert.rejects(readMP4(file), /索引过大/);
});

test('rejects missing, invalid, truncated or audio-only inputs', async () => {
  for (const data of [blank(0), bytes('not an mp4'), box('moov', hevc()), mdat,
                      Buffer.concat([mdat, box('moov', u32(30), bytes('trak'))])]) {
    await assert.rejects(readMP4(new Blob([data])), /文件结构不完整/);
  }
  await assert.rejects(readMP4(synthetic(aac(2))), /没有找到视频轨道/);
});

test('rejects encrypted and multiple tracks instead of silently dropping them', async () => {
  await assert.rejects(readMP4(synthetic(track('vide', box('encv', blank(78))))), /加密视频/);
  await assert.rejects(readMP4(synthetic(hevc(), hevc())), /多条视频轨道/);
  await assert.rejects(readMP4(synthetic(hevc(), aac(1), aac(2))), /多条音轨/);
});
