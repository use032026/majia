(function () {
  'use strict';

  const translations = {
    zh: {
      demo: '演示报告', generated: '生成时间', tested: '检测时间', originalUrl: '输入端点',
      finalUrl: '最终 URL', status: '检测结果', statusCode: 'HTTP 状态码', duration: '响应时间',
      missing: '未取得', noAddresses: '未返回地址', completed: '已完成', partial: '部分完成',
      failed: '失败', dns: 'DNS 解析失败', timeout: '请求超时', redirect_limit: '重定向次数达到上限',
      previous: '较早快照', current: '较新快照', details: '检测详情',
      addressLookup: 'DNS 解析', certificate: 'HTTPS 证书', certificateHost: '证书主机',
      issuer: '签发者', expiresAt: '到期时间', redirects: '重定向链', responseHeaders: '响应头',
      location: '跳转目标', differences: '两次检测的差异', noChanges: '已采集的字段无变化',
      before: '原值', after: '新值', changed: '变更', added: '新增', removed: '移除',
      unavailable: '不可比', queryRedacted: 'URL 查询参数值已隐藏。',
      groups: {http: 'HTTP', dns: 'DNS', tls: 'HTTPS 证书', redirects: '重定向', headers: '响应头'},
    },
    en: {
      demo: 'Demo report', generated: 'Generated', tested: 'Checked', originalUrl: 'Input endpoint',
      finalUrl: 'Final URL', status: 'Check result', statusCode: 'HTTP status', duration: 'Response time',
      missing: 'Unavailable', noAddresses: 'No addresses returned', completed: 'Completed',
      partial: 'Partial', failed: 'Failed', dns: 'DNS lookup failed', timeout: 'Request timed out',
      redirect_limit: 'Redirect limit reached', previous: 'Earlier snapshot', current: 'Later snapshot',
      details: 'Check details', addressLookup: 'DNS lookup', certificate: 'HTTPS certificate',
      certificateHost: 'Certificate host', issuer: 'Issuer', expiresAt: 'Expiry', redirects: 'Redirect chain',
      responseHeaders: 'Response headers', location: 'Location', differences: 'Changes between snapshots',
      noChanges: 'The collected fields are unchanged', before: 'Before', after: 'After', changed: 'Changed',
      added: 'Added', removed: 'Removed', unavailable: 'Cannot compare',
      queryRedacted: 'URL query values are hidden.',
      groups: {http: 'HTTP', dns: 'DNS', tls: 'HTTPS certificate', redirects: 'Redirects', headers: 'Headers'},
    },
  };

  function downloadJson({title, snapshots, differences = [], locale}) {
    const generatedAt = new Date().toISOString();
    const kind = snapshots.length > 1 ? 'comparison' : 'snapshot';
    const report = {schemaVersion: 1, product: 'DDJFX', mode: 'demo', kind, title, locale, generatedAt,
      snapshots, differences};
    const content = JSON.stringify(report, null, 2) + '\n';
    const link = document.createElement('a');
    const url = URL.createObjectURL(new Blob([content], {type: 'application/json;charset=utf-8'}));
    const host = snapshots.at(-1)?.host ?? 'endpoint';
    const fileHost = host.replace(/[^a-z0-9.-]+/gi, '-').slice(0, 70);
    link.href = url;
    link.download = `DDJFX-${fileHost}-${kind}.json`;
    document.body.append(link);
    try {
      link.click();
    } finally {
      link.remove();
      setTimeout(() => URL.revokeObjectURL(url), 3000);
    }
  }

  function element(tag, text, className) {
    const node = document.createElement(tag);
    if (text != null) node.textContent = text;
    if (className) node.className = className;
    return node;
  }

  function section(root, heading) {
    const node = element('section', null, 'report-section');
    node.append(element('h2', heading));
    root.append(node);
    return node;
  }

  function values(root, entries, labels) {
    const list = element('dl', null, 'report-values');
    for (const [key, value] of entries) {
      const text = Array.isArray(value) ? value.join('\n') : value;
      const row = element('div', null, 'report-detail');
      row.append(element('dt', key), element('dd', text ?? labels.missing));
      list.append(row);
    }
    root.append(list);
  }

  function duration(value) {
    return value == null ? null : `${value} ms`;
  }

  function addSummary(root, snapshot, labels, formatDate) {
    const result = labels[snapshot.status] ?? snapshot.status;
    const detail = labels[snapshot.outcome];
    values(root, [
      [labels.originalUrl, snapshot.url],
      [labels.finalUrl, snapshot.finalUrl],
      [labels.tested, formatDate(snapshot.detectedAt)],
      [labels.status, detail ? `${result} · ${detail}` : result],
      [labels.statusCode, snapshot.statusCode],
      [labels.duration, duration(snapshot.duration)],
    ], labels);
  }

  function addDiagnostics(root, snapshot, labels, formatDate) {
    const dns = section(root, labels.addressLookup);
    const addresses = list => {
      if (list.length) return list;
      return snapshot.dns.state === 'observed' ? labels.noAddresses : labels.missing;
    };
    values(dns, [['IPv4', addresses(snapshot.dns.ipv4)], ['IPv6', addresses(snapshot.dns.ipv6)]], labels);

    const tls = section(root, labels.certificate);
    const cert = snapshot.certificate;
    if (cert) {
      values(tls, [[labels.certificateHost, cert.host], [labels.issuer, cert.issuer],
        [labels.expiresAt, formatDate(cert.expiresAt)]], labels);
    } else {
      tls.append(element('p', labels.missing));
    }

    const redirects = section(root, labels.redirects);
    const hops = element('ol');
    const finalHeaders = Object.entries(snapshot.headers);
    snapshot.hops.forEach((hop, index) => {
      const item = element('li');
      item.append(element('h3', hop.url));
      const hopValues = [[labels.statusCode, hop.statusCode], [labels.duration, duration(hop.duration)]];
      if (hop.location) hopValues.push([labels.location, hop.location]);
      if (index < snapshot.hops.length - 1 || !finalHeaders.length) {
        hopValues.push(...Object.entries(hop.headers));
      }
      values(item, hopValues, labels);
      hops.append(item);
    });
    redirects.append(snapshot.hops.length ? hops : element('p', labels.missing));

    const headers = section(root, labels.responseHeaders);
    if (finalHeaders.length) {
      values(headers, finalHeaders, labels);
    } else {
      headers.append(element('p', labels.missing));
    }
  }

  function addDifferences(root, differences, labels) {
    const list = section(root, labels.differences);
    const changes = differences.filter(difference => difference.kind !== 'same');
    if (!changes.length) {
      list.append(element('p', labels.noChanges));
      return;
    }
    for (const {group, field, kind, before, after} of changes) {
      const item = element('div', null, 'report-detail');
      const fieldLabel = labels[field] ?? field;
      const groupLabel = labels.groups[group] ?? group;
      const changeLabel = labels[kind] ?? kind;
      item.append(element('h3', `${groupLabel} · ${fieldLabel} · ${changeLabel}`));
      const display = field === 'duration' ? duration : value => value;
      values(item, [[labels.before, display(before)], [labels.after, display(after)]], labels);
      list.append(item);
    }
  }

  function preparePrint({title, snapshots, differences = [], locale}, root) {
    const labels = translations[locale] ?? translations.en;
    const localeName = locale === 'zh' ? 'zh-CN' : 'en-US';
    const formatter = new Intl.DateTimeFormat(localeName, {dateStyle: 'medium', timeStyle: 'medium'});
    const formatDate = value => {
      const date = new Date(value);
      return value && !Number.isNaN(date.getTime()) ? formatter.format(date) : null;
    };
    const fragment = document.createDocumentFragment();
    const header = element('header', null, 'report-header');
    header.append(element('p', `DDJFX · ${labels.demo}`), element('h1', title));
    const metadata = [[labels.generated, formatDate(new Date())]];
    values(header, metadata, labels);
    if (snapshots.some(snapshot => snapshot.hasQuery)) header.append(element('p', labels.queryRedacted));
    fragment.append(header);

    const previous = snapshots.length > 1 ? snapshots[0] : null;
    const current = snapshots.at(-1);
    if (previous) addSummary(section(fragment, labels.previous), previous, labels, formatDate);
    if (current) addSummary(section(fragment, previous ? labels.current : labels.details), current, labels, formatDate);
    if (previous) addDifferences(fragment, differences, labels);
    if (current) addDiagnostics(fragment, current, labels, formatDate);

    root.lang = localeName;
    root.replaceChildren(fragment);
  }

  window.DDJFXReport = {downloadJson, preparePrint};
})();
