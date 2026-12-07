"use strict";

(() => {
  const day = 24 * 60 * 60 * 1000;
  const successHeaders = {
    "cache-control": "public, max-age=300",
    "etag": '"demo-release-1"',
    "strict-transport-security": "max-age=31536000; includeSubDomains",
    "content-security-policy": "default-src 'self'; frame-ancestors 'none'",
    "x-content-type-options": "nosniff",
  };

  function normalizeInput(raw) {
    const input = typeof raw === "string" ? raw.trim() : "";
    if (!input || /[\s\\\u0000-\u001f\u007f]/u.test(input)) {
      throw new Error("invalid");
    }

    const absolute = /^[a-z][a-z\d+.-]*:\/\//i.test(input) ? input : `https://${input}`;
    const authority = /^https?:\/\/([^/?#]+)/i.exec(absolute)?.[1];
    if (!authority || authority.includes("@")) {
      throw new Error("invalid");
    }

    let parsed;
    try {
      parsed = new URL(absolute);
    } catch {
      throw new Error("invalid");
    }

    const host = parsed.hostname;
    if (!host.startsWith("[") && !host.replace(/\.$/, "").split(".").every(isHostLabel)) {
      throw new Error("invalid");
    }

    const url = parsed.origin + parsed.pathname;
    return { key: url, url, host, hasQuery: parsed.search.length > 0 };
  }

  function isHostLabel(label) {
    return /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/i.test(label);
  }

  function snapshotId() {
    const bytes = globalThis.crypto.getRandomValues(new Uint8Array(12));
    return Array.from(bytes, (byte) => byte.toString(16).padStart(2, "0")).join("");
  }

  function redirectHop(url, location, statusCode = 301, duration = 43) {
    return {
      url,
      statusCode,
      duration,
      location,
      headers: { "cache-control": "no-cache" },
    };
  }

  function responseHeaders(revised, secure) {
    const headers = { ...successHeaders };
    if (revised) {
      headers["cache-control"] = "public, max-age=600";
      headers.etag = '"demo-release-2"';
      headers["referrer-policy"] = "strict-origin-when-cross-origin";
    }
    if (!secure) {
      delete headers["strict-transport-security"];
    }
    return headers;
  }

  function longChain(endpoint, limited) {
    const source = new URL(endpoint.url);
    const targets = [
      new URL("/routing/v1/start?field=[hidden]#anchor", source),
      new URL("/docs/documentation/getting-started/architecture", source),
      new URL("/service/region/asia/edge/troubleshooting", source),
      new URL("/enterprise/account/consistency/session/status", source),
      new URL("/compatibility/version/2026-12/request/summary", source),
      new URL(`${source.protocol}//edge.example.net/reports/diagnostic-history/week/01/overview`),
    ];
    if (limited) {
      for (let index = 7; index <= 10; index += 1) {
        targets.push(new URL(`/repeat/redirect/${index}`, source));
      }
    }
    for (const target of targets) {
      target.search = "";
      target.hash = "";
    }
    let url = source.href;
    return targets.map((target, index) => {
      const hop = redirectHop(url, target.href, index % 2 ? 308 : 302, 39 + index * 9);
      url = target.href;
      return hop;
    });
  }

  function buildSnapshot(endpoint, revised, scenario, date) {
    const source = new URL(endpoint.url);
    const secure = source.protocol === "https:";
    const result = {
      id: snapshotId(),
      ...endpoint,
      detectedAt: date.toISOString(),
      status: "completed",
      outcome: null,
      statusCode: null,
      duration: null,
      finalUrl: null,
      dns: {
        ipv4: revised ? ["203.0.113.42", "203.0.113.43"] : ["203.0.113.42"],
        ipv6: ["2001:db8::42"],
        state: "observed",
      },
      hops: [],
      certificate: null,
      headers: {},
    };

    if (scenario === "dns" || (scenario === "auto" && /(^|\.)invalid\.?$/i.test(endpoint.host))) {
      result.status = "failed";
      result.outcome = "dns";
      result.dns = { ipv4: [], ipv6: [], state: "unavailable" };
      return result;
    }

    const destination = new URL(revised ? "/status" : "/service", source);
    if (scenario === "timeout") {
      result.status = "partial";
      result.outcome = "timeout";
      result.hops = [redirectHop(source.href, destination.href)];
      return result;
    }

    if (scenario === "long" || scenario === "redirect_limit") {
      result.hops = longChain(endpoint, scenario === "redirect_limit");
      if (scenario === "redirect_limit") {
        result.status = "partial";
        result.outcome = "redirect_limit";
        return result;
      }
      result.finalUrl = result.hops.at(-1).location;
    } else {
      if (source.href !== destination.href) {
        result.hops.push(redirectHop(source.href, destination.href));
      }
      result.finalUrl = destination.href;
    }

    const final = new URL(result.finalUrl);
    const duration = revised ? 126 : 184;
    result.statusCode = 200;
    result.duration = duration;
    result.headers = responseHeaders(revised, secure);
    result.hops.push({
      url: final.href,
      statusCode: result.statusCode,
      duration,
      location: null,
      headers: { ...result.headers },
    });
    if (secure) {
      result.certificate = {
        host: final.hostname,
        issuer: revised ? "DDJFX Example Issuing CA 02" : "DDJFX Example Issuing CA 01",
        expiresAt: new Date(date.getTime() + (revised ? 70 : 12) * day).toISOString(),
      };
    }
    return result;
  }

  function createSnapshot(endpoint, existingSnapshots, scenario = "auto") {
    const successfulRuns = existingSnapshots.filter((snapshot) => (
      snapshot.key === endpoint.key && snapshot.status === "completed"
    )).length;
    return buildSnapshot(endpoint, successfulRuns % 2 === 1, scenario, new Date());
  }

  function createInitialSnapshots() {
    const today = new Date();
    const endpoint = normalizeInput("example.com");
    return [
      buildSnapshot(endpoint, true, "auto", new Date(today.getTime() - 35 * 60 * 1000)),
      buildSnapshot(normalizeInput("unreachable.invalid"), false, "dns", new Date(today.getTime() - 60 * 60 * 1000)),
      buildSnapshot(endpoint, false, "auto", new Date(today.getTime() - 2 * day)),
    ];
  }

  function compareSnapshots(older, newer) {
    const fields = [];
    function add(group, field, before, after, observed = true) {
      let kind = "changed";
      if (!observed) {
        kind = "unavailable";
      } else if (before === after) {
        kind = "same";
      } else if (before === null) {
        kind = "added";
      } else if (after === null) {
        kind = "removed";
      }
      fields.push({ group, field, before, after, kind });
    }

    const responsesAvailable = older.statusCode !== null && newer.statusCode !== null;
    add("http", "statusCode", older.statusCode, newer.statusCode, responsesAvailable);
    add("http", "duration", older.duration, newer.duration, responsesAvailable);
    add("http", "finalUrl", older.finalUrl, newer.finalUrl, responsesAvailable);

    const dnsAvailable = older.dns.state === "observed" && newer.dns.state === "observed";
    for (const family of ["ipv4", "ipv6"]) {
      const before = printableAddresses(older.dns[family]);
      const after = printableAddresses(newer.dns[family]);
      add("dns", family, before, after, dnsAvailable);
    }

    for (const name of ["host", "issuer", "expiresAt"]) {
      const before = older.certificate?.[name] ?? null;
      const after = newer.certificate?.[name] ?? null;
      const certificateAvailable = responsesAvailable
        || (older.certificate !== null && newer.certificate !== null);
      add("tls", name, before, after, certificateAvailable);
    }

    add("redirects", "chain", printableHops(older.hops), printableHops(newer.hops), responsesAvailable);
    const headerNames = new Set([...Object.keys(older.headers), ...Object.keys(newer.headers)]);
    for (const name of headerNames) {
      add("headers", name, older.headers[name] ?? null, newer.headers[name] ?? null, responsesAvailable);
    }
    return fields;
  }

  function printableAddresses(addresses) {
    return [...new Set(addresses)].sort().join("\n") || null;
  }

  function printableHops(hops) {
    return hops.map(({ url, statusCode, location }) => (
      `${statusCode} ${url}${location ? ` → ${location}` : ""}`
    )).join("\n") || null;
  }

  window.DDJFXData = { normalizeInput, createSnapshot, createInitialSnapshots, compareSnapshots };
})();
