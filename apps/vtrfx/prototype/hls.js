// Offline playlist inspection only. Never fetch a URI or include it in a diagnostic.
(() => {
  'use strict';

  function fail(code, message) {
    throw Object.assign(new Error(message), { code });
  }

  function invalid() {
    fail('INVALID', 'M3U8 清单格式有误，请选择完整的原始清单。');
  }

  // Quoted values such as CODECS and signed URIs may themselves contain commas.
  function attributes(value) {
    const fields = Object.create(null);
    const pair = /([A-Z0-9-]+)=(?:"([^"]*)"|([^",\s]+))(?:,\s*|$)/y;
    if (!value || value.endsWith(',')) invalid();
    while (pair.lastIndex < value.length) {
      const match = pair.exec(value);
      if (!match || match[1] in fields) invalid();
      fields[match[1]] = match[2] ?? match[3];
    }
    return fields;
  }

  function variant(fields, uri) {
    const bandwidth = Number(fields.BANDWIDTH);
    if (!/^\d+$/.test(fields.BANDWIDTH) || !Number.isSafeInteger(bandwidth) || bandwidth <= 0) invalid();
    let width = 0, height = 0;
    if ('RESOLUTION' in fields) {
      if (!/^[1-9]\d*x[1-9]\d*$/.test(fields.RESOLUTION)) invalid();
      [width, height] = fields.RESOLUTION.split('x').map(Number);
      if (!Number.isSafeInteger(width) || !Number.isSafeInteger(height)) invalid();
    }
    const rate = bandwidth >= 1000000
      ? Number((bandwidth / 1000000).toFixed(2)) + ' Mbps'
      : Math.ceil(bandwidth / 1000) + ' kbps';
    const label = height ? Math.min(width, height) + 'p · ' + rate : rate;
    return { label, uri, width, height, bandwidth };
  }

  globalThis.parseHLS = function parseHLS(text) {
    if (typeof text !== 'string') invalid();
    if (text.length > 4 * 1024 * 1024) fail('LIMIT', '清单过大，请选用较短的点播清单。');
    const lines = text.trim().split(/\r?\n/);
    if (lines[0].trim() !== '#EXTM3U') invalid();
    const segments = [], variants = [], maps = [];
    let kind, pendingVariant, pendingDuration, duration = 0, ended = false, remote = false;

    function expectKind(expected) {
      if (kind && kind !== expected) invalid();
      kind = expected;
    }

    function reference(uri) {
      if (!uri || !uri.trim() || uri.trim() !== uri || /[\x00-\x1f\\]/.test(uri)) invalid();
      if (uri.includes('{$')) fail('UNSUPPORTED', '暂不支持含变量的地址。');
      if (/^https:\/\//i.test(uri)) {
        let url;
        try { url = new URL(uri); } catch { invalid(); }
        if (url.username || url.password) fail('UNSUPPORTED', '不支持需要登录的地址。');
        remote = true;
      } else if (/^(?:[a-z][a-z0-9+.-]*:|\/|\?|#)/i.test(uri)) {
        fail('UNSUPPORTED', '请使用相对路径或完整的 HTTPS 地址。');
      }
      return uri;
    }

    function missingURI() {
      if (pendingVariant) fail('MISSING', '缺少第 ' + (variants.length + 1) + ' 个子清单的地址。');
      if (pendingDuration != null) fail('MISSING', '缺少第 ' + (segments.length + 1) + ' 段的地址。');
    }

    for (let i = 1; i < lines.length; i++) {
      const line = lines[i].trim();
      if (!line) continue;
      if (!line.startsWith('#')) {
        if (pendingVariant) {
          variants.push(variant(pendingVariant, reference(line)));
          pendingVariant = null;
        } else {
          if (pendingDuration == null) invalid();
          if (!maps.length && /\.m4s(?:[?#]|$)/i.test(line)) {
            fail('MISSING', '第 ' + (segments.length + 1) + ' 段缺少初始化段信息，请检查清单。');
          }
          segments.push(reference(line));
          duration += pendingDuration;
          pendingDuration = null;
        }
        continue;
      }
      const sep = line.indexOf(':');
      const tag = sep < 0 ? line : line.slice(0, sep);
      const value = sep < 0 ? '' : line.slice(sep + 1).trim();
      if (/^#ext/i.test(tag) && !/^#EXT[A-Z0-9-]+$/.test(tag)) invalid();
      switch (tag) {
        case '#EXTM3U':
          invalid();
          break;
        case '#EXT-X-SESSION-KEY':
        case '#EXT-X-KEY':
          if (tag === '#EXT-X-SESSION-KEY' || value !== 'METHOD=NONE') {
            fail('ENCRYPTED', '不支持加密或受保护的内容，请选择有权处理的未加密点播。');
          }
          expectKind('media');
          break;
        case '#EXT-X-MEDIA':
          expectKind('master');
          if (attributes(value).URI) fail('UNSUPPORTED', '暂不支持独立音轨、视频轨或字幕，请选择音画合一的清单。');
          break;
        case '#EXT-X-STREAM-INF':
          expectKind('master');
          missingURI();
          pendingVariant = attributes(value);
          break;
        case '#EXTINF':
          expectKind('media');
          missingURI();
          if (!/^\d+(?:\.\d+)?(?:,|$)/.test(value)) invalid();
          pendingDuration = Number(value.split(',', 1)[0]);
          if (!(pendingDuration > 0) || pendingDuration > Number.MAX_SAFE_INTEGER - duration) invalid();
          break;
        case '#EXT-X-MAP':
          expectKind('media');
          {
            const fields = attributes(value);
            if (fields.BYTERANGE) fail('UNSUPPORTED', '暂不支持按字节分段的初始化段。');
            maps.push(reference(fields.URI));
          }
          break;
        case '#EXT-X-GAP':
          fail('MISSING', '清单标记第 ' + (segments.length + 1) + ' 段缺失，请重新获取完整清单。');
          break;
        case '#EXT-X-SKIP':
        case '#EXT-X-PART':
        case '#EXT-X-PRELOAD-HINT':
          fail('LIVE', '暂不支持增量或低延迟直播清单，请选择完整点播。');
          break;
        case '#EXT-X-I-FRAMES-ONLY':
          fail('UNSUPPORTED', '清单仅含关键帧，请选择完整视频清单。');
          break;
        case '#EXT-X-BYTERANGE':
          fail('UNSUPPORTED', '暂不支持按字节范围分段的清单。');
          break;
        case '#EXT-X-DISCONTINUITY':
          fail('UNSUPPORTED', '暂不支持时间轴不连续的清单。');
          break;
        case '#EXT-X-TARGETDURATION':
        case '#EXT-X-MEDIA-SEQUENCE':
          expectKind('media');
          if (!/^\d+$/.test(value)) invalid();
          break;
        case '#EXT-X-ENDLIST':
          expectKind('media');
          if (sep !== -1 || ended) invalid();
          ended = true;
          break;
      }
    }
    missingURI();
    if (!variants.length && !segments.length) fail('MISSING', '清单中没有可用的子清单或视频分片。');
    if (kind === 'media' && !ended) fail('LIVE', '清单未结束，可能是直播。请选择已结束的点播清单。');
    return { kind, variants, count: segments.length, duration, segments, maps, remote };
  };
})();
