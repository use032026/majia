// Read only the movie metadata. No decoding, network calls or copies of mdat.
(() => {
  'use strict';

  const invalid = '文件结构不完整，请选择可正常播放的 MP4 视频。';
  const tooLarge = '视频索引过大，超出原型的读取范围，请换一段较短的视频。';
  const fail = message => { throw new Error(message); };
  const tag = (data, p) => String.fromCharCode(data.getUint8(p), data.getUint8(p + 1),
    data.getUint8(p + 2), data.getUint8(p + 3));
  const part = (data, p, size) => new DataView(data.buffer, data.byteOffset + p, size);

  function header(data, remaining) {
    const type = tag(data, 4);
    const size = data.getUint32(0);
    const start = size === 1 ? 16 : 8;
    const end = size === 1 ? Number(data.getBigUint64(8)) : size || remaining;
    if (end < start || end > remaining) fail(invalid);
    return { type, start, end };
  }

  async function movie(file) {
    const read = async (offset, size) => {
      const bytes = await file.slice(offset, offset + size).arrayBuffer();
      if (bytes.byteLength !== size) fail(invalid);
      return new DataView(bytes);
    };
    let index, media = false, offset = 0;
    for (let i = 0; offset < file.size; i++) {
      if (i >= 1024) fail(tooLarge);
      const remaining = file.size - offset;
      const { type, start, end } = header(await read(offset, Math.min(16, remaining)), remaining);
      if (type === 'moov') {
        if (index) fail(invalid);
        if (end - start > 16 * 1024 * 1024) fail(tooLarge);
        index = await read(offset + start, end - start);
      }
      if (type === 'mdat' && end > start) media = true;
      if (index && media) return index;
      offset += end;
    }
    fail(invalid);
  }

  function* children(data, offset = 0) {
    if (!data) return;
    for (let i = 0; offset < data.byteLength; i++) {
      if (i >= 2048) fail(tooLarge);
      const left = data.byteLength - offset;
      const { type, start, end } = header(part(data, offset, left), left);
      yield [type, part(data, offset + start, end - start)];
      offset += end;
    }
  }

  function child(data, name, offset = 0) {
    for (const [type, payload] of children(data, offset)) {
      if (type === name) return payload;
    }
  }

  function seconds(data) {
    if (!data || data.getUint8(0) > 1) return null;
    const wide = data.getUint8(0) === 1;
    const scale = data.getUint32(wide ? 20 : 12);
    const ticks = wide ? Number(data.getBigUint64(24)) : data.getUint32(16);
    if (!scale || !ticks || !Number.isSafeInteger(ticks) || (!wide && ticks === 0xffffffff)) return null;
    return ticks / scale;
  }

  function dimensions(tkhd, entry) {
    let width = entry.getUint16(24), height = entry.getUint16(26);
    if (tkhd && tkhd.getUint8(0) <= 1) {
      // tkhd contains the presentation size and 3x3 transform, including iPhone rotation.
      const p = tkhd.getUint8(0) === 1 ? 52 : 40;
      width = Math.round(tkhd.getUint32(p + 36) / 65536) || width;
      height = Math.round(tkhd.getUint32(p + 40) / 65536) || height;
      if (!tkhd.getInt32(p) && !tkhd.getInt32(p + 16) &&
          tkhd.getInt32(p + 4) && tkhd.getInt32(p + 12)) [width, height] = [height, width];
    }
    return { width: width || null, height: height || null };
  }

  function pixelFormat(chroma, depth, color) {
    const sampling = [null, '420', '422', '444'][chroma];
    if (!sampling || depth > 16) return null;
    const full = color?.byteLength >= 11 && tag(color, 0) === 'nclx' && (color.getUint8(10) & 128);
    return 'yuv' + (full && depth === 8 ? 'j' : '') + sampling + 'p' + (depth === 8 ? '' : depth + 'le');
  }

  function videoInfo(type, entry) {
    const color = child(entry, 'colr', 78);
    let codec = null, pixel = null;
    if (type === 'hvc1' || type === 'hev1') {
      codec = 'HEVC';
      const config = child(entry, 'hvcC', 78);
      if (config?.byteLength >= 23 && config.getUint8(0) === 1 &&
          (config.getUint8(17) & 7) === (config.getUint8(18) & 7)) {
        pixel = pixelFormat(config.getUint8(16) & 3, 8 + (config.getUint8(17) & 7), color);
      }
    } else if (type === 'avc1' || type === 'avc3') {
      codec = 'H.264';
      const config = child(entry, 'avcC', 78);
      if (config?.byteLength >= 7 && config.getUint8(0) === 1) {
        const profile = config.getUint8(1);
        const name = { 66: 'Baseline', 77: 'Main', 88: 'Extended', 100: 'High', 110: 'High 10' }[profile];
        if (name) codec += ' ' + name;
        if ([66, 77, 88].includes(profile)) pixel = pixelFormat(1, 8, color);
        // High profiles can carry explicit chroma/depth fields after the SPS and PPS arrays.
        if ([100, 110, 122, 144].includes(profile)) {
          let p = 5;
          for (const mask of [31, 255]) {
            for (let n = config.getUint8(p++) & mask; n; n--) p += 2 + config.getUint16(p);
          }
          if (p + 4 <= config.byteLength && (config.getUint8(p + 1) & 7) === (config.getUint8(p + 2) & 7)) {
            pixel = pixelFormat(config.getUint8(p) & 3, 8 + (config.getUint8(p + 1) & 7), color);
          }
        }
      }
    } else {
      codec = { av01: 'AV1', vp09: 'VP9', mp4v: 'MPEG-4 Visual' }[type] || null;
    }
    return { codec, pixel };
  }

  function audioInfo(type, entry) {
    if (type !== 'mp4a') return { alac: 'ALAC', Opus: 'Opus', 'ac-3': 'AC-3', 'ec-3': 'E-AC-3' }[type] || null;
    const extra = [0, 16, 36][entry.getUint16(8)];
    if (extra === undefined) return null;
    const esds = child(entry, 'esds', 28 + extra);
    if (!esds) return null;
    // mp4a may contain other MPEG audio. Read the codec and AAC channel configuration
    // instead of relying on the legacy sample entry channelcount, often hardcoded to 2.
    let p = 4, end = esds.byteLength;
    function descriptor(expected) {
      if (p >= end || esds.getUint8(p++) !== expected) return false;
      let size = 0;
      for (let i = 0; i < 4 && p < end; i++) {
        const byte = esds.getUint8(p++);
        size = size * 128 + (byte & 127);
        if (!(byte & 128)) {
          if (p + size > end) return false;
          end = p + size;
          return true;
        }
      }
      return false;
    }
    if (!descriptor(3) || p + 3 > end) return null;
    p += 2;
    const flags = esds.getUint8(p++);
    if (flags & 128) p += 2;
    if (flags & 64) p += 1 + esds.getUint8(p);
    if (flags & 32) p += 2;
    if (!descriptor(4) || p + 13 > end || ![0x40, 0x66, 0x67, 0x68].includes(esds.getUint8(p))) return null;
    p += 13;
    if (!descriptor(5) || p + 2 > end) return null;
    const config = esds.getUint16(p);
    if (![1, 2, 3, 4, 5, 29].includes(config >> 11)) return null;
    if (((config >> 7) & 15) === 15 || (config >> 11) === 29) return 'AAC';
    const channels = (config >> 3) & 15;
    return channels === 2 ? 'AAC 双声道' : channels === 1 ? 'AAC 单声道' : 'AAC';
  }

  globalThis.readMP4 = async file => {
    try {
      const moov = await movie(file);
      let video, audio = null, hasAudio = false;
      for (const [type, track] of children(moov)) {
        if (type !== 'trak') continue;
        const media = child(track, 'mdia');
        const handler = child(media, 'hdlr');
        if (!handler) continue;
        const role = tag(handler, 8);
        if (role !== 'vide' && role !== 'soun') continue;
        const stsd = child(child(child(media, 'minf'), 'stbl'), 'stsd');
        if (!stsd || !stsd.getUint32(4)) fail(invalid);
        if (stsd.getUint32(4) !== 1) fail('暂不支持包含多种编码配置的视频，请换一段视频。');
        const first = children(stsd, 8).next().value;
        if (!first) fail(invalid);
        const [format, entry] = first;
        if (format === 'encv' || format === 'enca') fail('暂不支持加密视频，请选择未加密的 MP4。');
        if (role === 'vide') {
          if (video) fail('暂不支持多条视频轨道，请选择只有一条视频轨道的 MP4。');
          if (entry.byteLength < 78) fail(invalid);
          const duration = seconds(child(moov, 'mvhd')) ?? seconds(child(media, 'mdhd'));
          video = { ...dimensions(child(track, 'tkhd'), entry), ...videoInfo(format, entry), duration };
        } else {
          if (hasAudio) fail('暂不支持多条音轨，请选择至多一条音轨的 MP4。');
          hasAudio = true;
          audio = audioInfo(format, entry);
        }
      }
      if (!video) fail('没有找到视频轨道，请选择包含画面的 MP4 文件。');
      return { ...video, audio, hasAudio };
    } catch (error) {
      if (error instanceof RangeError || error instanceof TypeError) fail(invalid);
      if (error.name !== 'Error') fail('无法读取该文件，请确认已下载到本机后重新选择。');
      throw error;
    }
  };
})();
