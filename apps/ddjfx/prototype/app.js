"use strict";

(() => {
  const data = window.DDJFXData;
  const copy = window.DDJFXCopy;
  const content = document.querySelector("#content");
  const nav = document.querySelector("#navigation");
  const sheet = document.querySelector("#sheet");
  const status = document.querySelector("#status");
  const prefix = "ddjfx-prototype-v1:";
  const day = 86400000;
  const examples = {
    auto: ["normalSample", "example.com"],
    timeout: ["timeoutSample", "slow.example.org"],
    long: ["longSample", "https://example.net/docs"],
    dns: ["dnsSample", "unreachable.invalid"]
  };
  const labels = {
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    '"': "&quot;",
    "'": "&#39;"
  };

  function read(key, fallback) {
    try {
      const value = localStorage.getItem(prefix + key);
      return value === null ? fallback : JSON.parse(value);
    } catch {
      return fallback;
    }
  }

  function write(key, value) {
    try {
      if (value === null) localStorage.removeItem(prefix + key);
      else localStorage.setItem(prefix + key, JSON.stringify(value));
      return true;
    } catch {
      return false;
    }
  }

  const storedSnapshots = read("snapshots", null);
  let snapshots = storedSnapshots ?? data.createInitialSnapshots();
  let savedSnapshotIds = new Set();
  if (storedSnapshots !== null || write("snapshots", snapshots)) {
    savedSnapshotIds = new Set(snapshots.map(({id}) => id));
  }
  let reminders = read("reminders", []);
  let language = read("language", null);
  let appearance = read("appearance", null);
  let locale = "en";
  let route = "check";
  let resultId = null;
  let resultBack = "check";
  let comparison = null;
  let selected = new Set();
  let draft = "";
  let scenario = "auto";
  let activeRun = null;
  let reminderDraft = null;
  let toastTimer = null;

  const escape = (value) => String(value ?? "").replace(/[&<>"']/g, (character) => labels[character]);
  const t = (key) => copy[key]?.[locale === "zh" ? 0 : 1] ?? key;
  const symbol = (value) => value ?? "—";
  const duration = (value) => value === null ? "—" : `${value} ms`;
  const byId = (id) => snapshots.find((snapshot) => snapshot.id === id);
  const checkedAt = (value) => new Intl.DateTimeFormat(locale === "zh" ? "zh-CN" : "en-US", {
    dateStyle: "medium",
    timeStyle: "medium"
  }).format(new Date(value));
  const daysLeft = (value) => Math.max(0, Math.ceil((Date.parse(value) - Date.now()) / day));

  function button(label, action, variant = "", attributes = "") {
    return `<button type="button" class="button ${variant}" data-action="${action}" ${attributes}>${escape(label)}</button>`;
  }

  function pageHeading(title, lead = "", actions = "") {
    return `<header class="page-head"><div><h1 tabindex="-1">${escape(title)}</h1>${lead ? `<p>${escape(lead)}</p>` : ""}</div>${actions}</header>`;
  }

  function backButton(action) {
    return `<button type="button" class="text-button back" data-action="${action}"><span aria-hidden="true">‹ </span>${escape(t("back"))}</button>`;
  }

  function tag(label, kind = "") {
    return `<span class="tag ${kind}">${escape(label)}</span>`;
  }

  function snapshotTag(snapshot) {
    if (snapshot.status === "failed") return tag(t("failed"), "failure");
    if (snapshot.status === "partial") return tag(t("partial"), "warning");
    return tag(symbol(snapshot.statusCode));
  }

  function showToast(message) {
    clearTimeout(toastTimer);
    status.textContent = message;
    toastTimer = setTimeout(() => {
      status.textContent = "";
    }, 4200);
  }

  function navigate(next, focus = true) {
    if (next !== "check" && activeRun) {
      clearTimeout(activeRun);
      activeRun = null;
    }
    if (next !== route) selected.clear();
    route = next;
    render();
    if (focus) {
      window.scrollTo(0, 0);
      content.querySelector("h1")?.focus({preventScroll: true});
    }
  }

  function openResult(id, origin) {
    if (!byId(id)) return;
    resultId = id;
    resultBack = origin;
    navigate("result");
  }

  function render() {
    const systemLocale = navigator.languages?.[0] ?? navigator.language;
    locale = language ?? (systemLocale?.toLowerCase().startsWith("zh") ? "zh" : "en");
    document.documentElement.lang = locale === "zh" ? "zh-CN" : "en";
    if (appearance) document.documentElement.dataset.appearance = appearance;
    else delete document.documentElement.dataset.appearance;
    document.querySelector("#demo-badge").textContent = t("prototype");
    nav.setAttribute("aria-label", t("navigation"));
    const origin = route === "comparison" ? comparison.origin : route;
    const currentTab = origin === "result" ? resultBack : origin;
    nav.innerHTML = ["check", "history", "settings"].map((item) => (
      `<button type="button" class="tab" data-route="${item}" ${currentTab === item ? 'aria-current="page"' : ""}>${escape(t(item))}</button>`
    )).join("");
    const views = {
      check: checkView,
      result: () => resultView(byId(resultId)),
      history: historyView,
      comparison: comparisonView,
      settings: settingsView
    };
    content.innerHTML = views[route]();
  }

  function snapshotRow(snapshot, grouped = false) {
    const timestamp = escape(checkedAt(snapshot.detectedAt));
    const primary = grouped ? timestamp : escape(snapshot.url);
    const secondary = [grouped ? "" : timestamp, snapshot.hasQuery ? escape(t("queryHidden")) : ""]
      .filter(Boolean).join(" · ");
    return `<button type="button" class="snapshot-row" data-action="open-result" data-id="${escape(snapshot.id)}">
      <span class="snapshot-identity"><span class="snapshot-host ${grouped ? "" : "mono"}">${primary}</span>
      ${secondary ? `<span class="snapshot-time">${secondary}</span>` : ""}</span>
      ${snapshotTag(snapshot)}
    </button>`;
  }

  function checkView() {
    const recent = snapshots.slice(0, 3).map((snapshot) => `<li>${snapshotRow(snapshot)}</li>`).join("");
    const exampleButtons = Object.entries(examples).map(([key, [label]]) => (
      `<button type="button" class="example" data-action="example" data-example="${key}"${activeRun ? " disabled" : ""}>${escape(t(label))}</button>`
    )).join("");
    return `${pageHeading(t("checkTitle"), t("checkLead"))}
      <div class="work-grid">
        <section class="card">
          <form id="check-form" novalidate>
            <label class="field-label" for="endpoint-input">${t("urlLabel")}</label>
            <div class="input-row">
              <div class="endpoint">
                <input id="endpoint-input" required type="text" inputmode="url" autocapitalize="none" autocomplete="off" spellcheck="false" placeholder="example.com" aria-describedby="input-feedback" value="${escape(draft)}"${activeRun ? " disabled" : ""}>
                <button class="text-button" type="button" data-action="paste"${activeRun ? " disabled" : ""}>${t("paste")}</button>
              </div>
              <button type="${activeRun ? "button" : "submit"}" class="button primary" ${activeRun ? 'data-action="cancel-check"' : ""}>${t(activeRun ? "cancel" : "start")}</button>
            </div>
            <p id="input-feedback" class="input-feedback muted" aria-live="polite"${activeRun ? "" : " hidden"}>${t(activeRun ? "working" : "")}</p>
          </form>
          <div class="examples"><strong>${t("examples")}</strong><div class="actions">${exampleButtons}</div></div>
        </section>
        <section class="card"><header class="card-heading"><h2>${t("latest")}</h2>
          <button type="button" class="text-button" data-route="history">${t("all")}</button>
        </header>${recent ? `<ul class="snapshot-list">${recent}</ul>` : `<p class="empty">${t("emptyHistory")}</p>`}</section>
      </div>`;
  }

  function property(name, values, mono = false) {
    const list = Array.isArray(values) ? values : [values];
    const entries = list.length ? list : [t("absent")];
    return `<div class="property"><dt>${escape(name)}</dt><dd class="${mono ? "mono" : ""}">${entries.map((value) => `<span>${escape(value)}</span>`).join("")}</dd></div>`;
  }

  function details(name, body, open = false) {
    return `<details class="card details"${open ? " open" : ""}><summary>${escape(name)}</summary><div class="detail-content">${body}</div></details>`;
  }

  function headersView(headers) {
    const entries = Object.entries(headers);
    return entries.length
      ? `<dl class="key-values">${entries.map(([name, value]) => property(name, value, true)).join("")}</dl>`
      : `<p class="empty">${t("emptyHeaders")}</p>`;
  }

  function hopsView(hops) {
    if (!hops.length) return `<p class="empty">${t("unknown")}</p>`;
    return `<ol class="hops">${hops.map((hop, index) => `
      <li class="hop"><div class="hop-meta"><strong>${index + 1}.</strong>${tag(hop.statusCode, hop.location ? "neutral" : "")}
        <span class="hint">${escape(duration(hop.duration))}</span></div>
        <p class="mono">${escape(hop.url)}</p>
        ${hop.location ? `<p class="hint">${t("redirectTarget")} <span class="mono">${escape(hop.location)}</span></p>` : ""}
        <details><summary>${t("observedHeaders")}</summary>${headersView(hop.headers)}</details>
      </li>`).join("")}</ol>`;
  }

  function previousOf(snapshot) {
    const sameEndpoint = snapshots.filter((item) => item.key === snapshot.key);
    return sameEndpoint[sameEndpoint.findIndex((item) => item.id === snapshot.id) + 1];
  }

  function resultView(snapshot) {
    if (!snapshot) return checkView();
    const {certificate, dns} = snapshot;
    const needsSave = !savedSnapshotIds.has(snapshot.id);
    const previous = previousOf(snapshot);
    const addressGroup = (family) => property(t(family), dns.state === "observed" ? dns[family] : t("unknown"), true);
    const stat = (label, value) => `<div class="stat"><dt>${escape(t(label))}</dt><dd class="stat-value">${escape(value)}</dd></div>`;
    const reminderExists = reminders.some((item) => item.host === certificate?.host);
    return `${backButton("result-back")}${pageHeading(t("snapshotTitle"), t("snapshotDemo") + checkedAt(snapshot.detectedAt))}
      <div class="work-grid">
        <div class="stack">
          <section class="card result-overview">
            <header class="card-heading">${snapshotTag(snapshot)}
              <span class="${needsSave ? "danger-text" : "save-state"}">${t(needsSave ? "saveFailed" : "saved")}</span>
            </header>
            <div class="result-address">
              <p><span class="muted">${t("initial")}</span> <span class="mono">${escape(snapshot.url)}</span></p>
              <p><span class="muted">${t("finalUrl")}</span> <span class="mono">${escape(symbol(snapshot.finalUrl))}</span></p>
              ${snapshot.hasQuery ? `<p class="hint">${t("queryHidden")}</p>` : ""}
            </div>
            <dl class="stats">
              ${stat("statusCode", symbol(snapshot.statusCode))}
              ${stat("duration", duration(snapshot.duration))}
              ${stat("certificateDays", certificate ? `${daysLeft(certificate.expiresAt)} ${t("daySuffix")}` : "—")}
            </dl>
            <p class="hint" style="margin-top:9px">${t("durationNote")}</p>
            ${snapshot.outcome ? `<p class="notice">${t(snapshot.outcome === "dns" ? "dnsFailed" : snapshot.outcome)}</p>` : ""}
            <div class="actions">
              ${previous ? button(t("comparePrevious"), "compare-previous", "primary") : ""}
              ${button(t("export"), "export")}
              ${button(t(snapshot.status === "completed" ? "rerun" : "retry"), "rerun")}
              ${needsSave ? button(t("saveRetry"), "save-snapshot") : ""}
            </div>
          </section>
          ${details(t("redirects"), hopsView(snapshot.hops), true)}
          ${details(t("headers"), headersView(snapshot.headers))}
        </div>
        <div class="stack">
          ${details(t("dns"), `<dl class="key-values">${addressGroup("ipv4")}${addressGroup("ipv6")}</dl>`, true)}
          ${details(t("tls"), certificate ? `<dl class="key-values">
            ${property(t("host"), certificate.host, true)}
            ${property(t("issuer"), certificate.issuer)}
            ${property(t("expiresAt"), checkedAt(certificate.expiresAt))}
          </dl><div class="actions">${button(t(reminderExists ? "editReminder" : "setReminder"), "remind-result")}</div>` : `<p class="empty">${t("noCertificate")}</p>`, true)}
        </div>
      </div>`;
  }

  function historyView() {
    const groups = new Map();
    for (const snapshot of snapshots) {
      const list = groups.get(snapshot.key) ?? [];
      list.push(snapshot);
      groups.set(snapshot.key, list);
    }
    const body = Array.from(groups, ([key, records]) => `
      <section class="card" data-history-group="${escape(key)}">
        <header class="card-heading"><h2 class="group-title mono">${escape(key)}</h2>
          ${button(t("compare"), "compare-selected", "primary", `data-key="${escape(key)}" ${records.filter(({id}) => selected.has(id)).length === 2 ? "" : "disabled"}`)}
        </header>
        <ul class="snapshot-list">
          ${records.map((snapshot) => `<li class="history-pick">
            <label title="${escape(t("pickTwo"))}"><input type="checkbox" aria-label="${escape(checkedAt(snapshot.detectedAt))}" data-pick="${escape(snapshot.id)}" ${selected.has(snapshot.id) ? "checked" : ""} ${records.length < 2 ? "disabled" : ""}></label>
            ${snapshotRow(snapshot, true)}
            ${button(t("delete"), "delete-snapshot", "danger", `data-id="${escape(snapshot.id)}"`)}
          </li>`).join("")}
        </ul>
      </section>`).join("");
    return `${pageHeading(t("history"), t("pickTwo"))}<div class="stack single">${body || `<section class="card empty">${t("emptyHistory")}</section>`}</div>`;
  }

  function openComparison(earlier, later, origin) {
    const [older, newer] = [earlier, later].sort((left, right) => left.detectedAt.localeCompare(right.detectedAt));
    comparison = {older, newer, origin, differences: data.compareSnapshots(older, newer)};
    navigate("comparison");
  }

  function comparisonView() {
    const {older, newer, differences} = comparison;
    function compareValue(diff, value) {
      if (value === null) return t(diff.kind === "unavailable" ? "unknown" : "absent");
      if (diff.field === "duration") return duration(value);
      if (diff.field === "expiresAt") return checkedAt(value);
      return value;
    }
    const diffRow = (diff) => {
      let delta = "";
      if (diff.field === "duration" && diff.kind === "changed") {
        const amount = diff.after - diff.before;
        delta = tag(`${amount > 0 ? "+" : ""}${amount} ms`, "neutral");
      }
      return `<div class="diff-line"><h3 class="diff-title">${escape(t(diff.field))} ${tag(t(diff.kind), diff.kind === "unavailable" ? "warning" : "neutral")} ${delta}</h3>
        <div class="compare-values">
          <div class="comparison-value"><small>${t("previous")}</small>${escape(compareValue(diff, diff.before))}</div>
          <div class="comparison-value"><small>${t("current")}</small>${escape(compareValue(diff, diff.after))}</div>
        </div>
      </div>`;
    };
    const changes = differences.filter((diff) => diff.kind !== "same");
    const groups = ["http", "dns", "tls", "redirects", "headers"];
    const sections = groups.map((group) => {
      const rows = changes.filter((diff) => diff.group === group);
      return rows.length ? `<section class="card"><h2>${t(group)}</h2>${rows.map(diffRow).join("")}</section>` : "";
    }).join("");
    const same = differences.filter((diff) => diff.kind === "same");
    return `${backButton("comparison-back")}${pageHeading(t("compare"), t("compareLead"), button(t("export"), "export", "primary"))}
      <div class="stack single">
        <section class="card">
          <p class="mono" style="margin-bottom:10px">${escape(newer.url)}</p>
          <div class="compare-head">
            <div><small>${t("previous")}</small>${escape(checkedAt(older.detectedAt))}</div>
            <div><small>${t("current")}</small>${escape(checkedAt(newer.detectedAt))}</div>
          </div>
        </section>
        ${sections || `<section class="card empty">${t("noChanges")}</section>`}
        ${same.length ? details(t("sameFields"), same.map(diffRow).join("")) : ""}
      </div>`;
  }

  function settingsView() {
    function option(value, label, current) {
      return `<option value="${value}"${value === (current ?? "") ? " selected" : ""}>${escape(label)}</option>`;
    }
    const reminderRows = reminders.map((reminder) => `
      <div class="reminder">
        <p class="reminder-host mono">${escape(reminder.host)}</p>
        <p class="hint">${t("expected")} ${escape(checkedAt(reminder.scheduledAt))}</p>
        <div class="actions">
          ${button(t("editReminder"), "remind-settings", "", `data-host="${escape(reminder.host)}"`)}
          ${button(t("removeReminder"), "remove-reminder", "danger", `data-host="${escape(reminder.host)}"`)}
        </div>
      </div>`).join("");
    return `${pageHeading(t("settings"))}<div class="work-grid">
      <section class="card">
        <header class="card-heading"><h2>${t("preferenceTitle")}</h2></header>
        <div class="settings-row"><label for="language">${t("language")}</label>
          <select id="language">${option("", t("system"), language)}${option("zh", "简体中文", language)}${option("en", "English", language)}</select>
        </div>
        <div class="settings-row"><label for="appearance">${t("appearance")}</label>
          <select id="appearance">${option("", t("system"), appearance)}${option("light", t("light"), appearance)}${option("dark", t("dark"), appearance)}</select>
        </div>
      </section>
      <section class="card">
        <header class="card-heading"><h2>${t("reminders")}</h2></header>
        ${reminderRows || `<p class="empty">${t("noReminders")}</p>`}
      </section>
    </div>`;
  }

  function feedback(message, invalid = false) {
    const line = document.querySelector("#input-feedback");
    const input = document.querySelector("#endpoint-input");
    if (!line || !input) return;
    line.hidden = !message;
    line.textContent = message;
    line.classList.toggle("danger-text", invalid);
    input.setAttribute("aria-invalid", String(invalid));
  }

  function startCheck() {
    if (activeRun) return;
    let endpoint;
    try {
      endpoint = data.normalizeInput(draft);
    } catch {
      feedback(t("invalid"), true);
      document.querySelector("#endpoint-input").focus();
      return;
    }
    activeRun = setTimeout(() => {
      activeRun = null;
      const snapshot = data.createSnapshot(endpoint, snapshots, scenario);
      snapshots = [snapshot, ...snapshots];
      persistSnapshots(snapshots);
      openResult(snapshot.id, "check");
    }, 490);
    draft = endpoint.url;
    render();
    content.querySelector('[data-action="cancel-check"]')?.focus();
  }

  function persistSnapshots(items) {
    if (!write("snapshots", items)) return false;
    savedSnapshotIds = new Set(items.map(({id}) => id));
    return true;
  }

  function showSheet(title, body) {
    sheet.innerHTML = `<div class="sheet-body"><h2 id="sheet-title">${escape(title)}</h2>${body}</div>`;
    sheet.showModal();
  }

  function openReminder(certificate) {
    if (!certificate) return;
    const previous = reminders.find((item) => item.host === certificate.host);
    const lead = previous?.lead ?? 7;
    reminderDraft = certificate;
    showSheet(t(previous ? "editReminder" : "setReminder"), `
      <p class="mono">${escape(certificate.host)}</p>
      <p class="hint">${t("reminderLead")}</p>
      <form class="stack" id="reminder-form">
        <label for="reminder-lead">${t("reminderTiming")}</label>
        <select id="reminder-lead">${[1, 7, 14, 30].map((value) => `<option value="${value}"${value === lead ? " selected" : ""}>${value} ${t("daySuffix")}</option>`).join("")}</select>
        <p id="reminder-preview" aria-live="polite"></p>
        <div class="actions">${button(t("cancel"), "close-sheet")}<button class="button primary" id="save-reminder" type="submit">${t("saveReminder")}</button></div>
      </form>`);
    updateReminderTime();
  }

  function updateReminderTime() {
    const lead = Number(document.querySelector("#reminder-lead").value);
    const scheduled = Date.parse(reminderDraft.expiresAt) - lead * day;
    const invalid = scheduled <= Date.now();
    document.querySelector("#reminder-preview").textContent = invalid
      ? t("passedDate")
      : `${t("expected")} ${checkedAt(scheduled)}`;
    document.querySelector("#save-reminder").disabled = invalid;
    return {lead, scheduled, invalid};
  }

  function saveReminder() {
    const {lead, scheduled, invalid} = updateReminderTime();
    if (invalid) return;
    const item = {...reminderDraft, lead, scheduledAt: new Date(scheduled).toISOString()};
    const updated = [...reminders.filter((reminder) => reminder.host !== item.host), item];
    if (!write("reminders", updated)) {
      showToast(t("saveFailed"));
      return;
    }
    reminders = updated;
    finishSheet(t("reminderSaved"), route === "settings" ? '[data-action="remind-settings"]' : '[data-action="remind-result"]');
  }

  function finishSheet(message, focusSelector) {
    sheet.close();
    render();
    content.querySelector(focusSelector)?.focus();
    showToast(message);
  }

  function reportBundle() {
    if (route === "comparison") {
      const {older, newer, differences} = comparison;
      return {title: t("differenceReport"), snapshots: [older, newer], differences, locale};
    }
    return {title: t("snapshotReport"), snapshots: [byId(resultId)], differences: [], locale};
  }

  function openExport() {
    showSheet(t("export"), `<p>${t("exportLead")}</p><p class="hint">${t("pdfNote")}</p>
      <div class="actions">
        ${button(t("json"), "export-json", "primary")}
        ${button(t("pdf"), "export-pdf")}
        ${button(t("close"), "close-sheet")}
      </div>`);
  }

  document.addEventListener("submit", (event) => {
    if (event.target.id === "check-form") {
      event.preventDefault();
      startCheck();
    }
    if (event.target.id === "reminder-form") {
      event.preventDefault();
      saveReminder();
    }
  });

  document.addEventListener("input", (event) => {
    if (event.target.id === "endpoint-input") {
      draft = event.target.value;
      scenario = "auto";
      feedback("");
    }
  });

  document.addEventListener("change", (event) => {
    const target = event.target;
    if (target.id === "reminder-lead") updateReminderTime();
    if (target.id === "language" || target.id === "appearance") {
      const value = target.value || null;
      if (target.id === "language") language = value;
      else appearance = value;
      if (!write(target.id, value)) showToast(t("saveFailed"));
      render();
      document.getElementById(target.id)?.focus();
    }
    if (target.dataset.pick) {
      const snapshot = byId(target.dataset.pick);
      if (target.checked) {
        selected = new Set([...selected].filter((id) => byId(id)?.key === snapshot.key));
        if (selected.size === 2) selected.delete(selected.values().next().value);
        selected.add(snapshot.id);
      } else selected.delete(snapshot.id);
      for (const checkbox of content.querySelectorAll("[data-pick]")) {
        checkbox.checked = selected.has(checkbox.dataset.pick);
      }
      for (const compare of content.querySelectorAll('[data-action="compare-selected"]')) {
        compare.disabled = compare.dataset.key !== snapshot.key || selected.size !== 2;
      }
    }
  });

  document.addEventListener("click", async (event) => {
    const control = event.target.closest("button");
    if (!control || control.disabled) return;
    if (control.dataset.route) {
      navigate(control.dataset.route);
      return;
    }
    const {action, id, host} = control.dataset;
    switch (action) {
      case "example":
        scenario = control.dataset.example;
        draft = examples[scenario][1];
        document.querySelector("#endpoint-input").value = draft;
        document.querySelector("#endpoint-input").focus();
        feedback("");
        break;
      case "paste":
        try {
          const text = await navigator.clipboard.readText();
          const input = document.querySelector("#endpoint-input");
          if (input && !activeRun) {
            draft = text.trim();
            scenario = "auto";
            input.value = draft;
            input.focus();
            feedback("");
          }
        } catch {
          feedback(t("pasteFailed"));
          document.querySelector("#endpoint-input")?.focus();
        }
        break;
      case "cancel-check":
        clearTimeout(activeRun);
        activeRun = null;
        render();
        feedback(t("canceled"));
        document.querySelector("#endpoint-input").focus();
        break;
      case "open-result":
        openResult(id, route);
        break;
      case "result-back":
        navigate(resultBack);
        break;
      case "rerun":
        draft = byId(resultId).url;
        scenario = "auto";
        navigate("check", false);
        startCheck();
        break;
      case "save-snapshot":
        if (persistSnapshots(snapshots)) {
          render();
          showToast(t("saved"));
        } else showToast(t("saveFailed"));
        break;
      case "compare-previous": {
        const current = byId(resultId);
        const previous = previousOf(current);
        if (previous) openComparison(previous, current, "result");
        break;
      }
      case "compare-selected": {
        const [first, second] = [...selected].map(byId);
        if (first && second && first.key === second.key) openComparison(first, second, "history");
        break;
      }
      case "comparison-back":
        navigate(comparison.origin);
        break;
      case "delete-snapshot":
        showSheet(t("deleteSnapshot"), `<p>${t("deleteDescription")}</p><div class="actions">
          ${button(t("cancel"), "close-sheet")}${button(t("delete"), "confirm-delete", "danger", `data-id="${escape(id)}"`)}
        </div>`);
        break;
      case "confirm-delete": {
        const updated = snapshots.filter((snapshot) => snapshot.id !== id);
        if (persistSnapshots(updated)) {
          snapshots = updated;
          selected.delete(id);
          finishSheet(t("deleted"), "h1");
        } else showToast(t("saveFailed"));
        break;
      }
      case "remind-result":
        openReminder(byId(resultId).certificate);
        break;
      case "remind-settings":
        openReminder(reminders.find((item) => item.host === host));
        break;
      case "remove-reminder":
        showSheet(t("removeReminderTitle"), `<p>${t("removeReminderLead")}</p><div class="actions">
          ${button(t("cancel"), "close-sheet")}${button(t("removeReminder"), "confirm-remove", "danger", `data-host="${escape(host)}"`)}
        </div>`);
        break;
      case "confirm-remove": {
        const updated = reminders.filter((reminder) => reminder.host !== host);
        if (write("reminders", updated)) {
          reminders = updated;
          finishSheet(t("reminderRemoved"), "h1");
        } else showToast(t("saveFailed"));
        break;
      }
      case "export":
        openExport();
        break;
      case "export-json":
        window.DDJFXReport.downloadJson(reportBundle());
        sheet.close();
        showToast(t("downloaded"));
        break;
      case "export-pdf":
        window.DDJFXReport.preparePrint(reportBundle(), document.querySelector("#print-report"));
        sheet.close();
        window.print();
        break;
      case "close-sheet":
        sheet.close();
        break;
    }
  });

  sheet.addEventListener("click", (event) => {
    if (event.target !== sheet) return;
    const bounds = sheet.getBoundingClientRect();
    if (event.clientX < bounds.left || event.clientX > bounds.right
      || event.clientY < bounds.top || event.clientY > bounds.bottom) sheet.close();
  });

  new ResizeObserver(() => {
    document.documentElement.style.setProperty("--nav-height", `${nav.getBoundingClientRect().height}px`);
  }).observe(nav);
  render();
})();
