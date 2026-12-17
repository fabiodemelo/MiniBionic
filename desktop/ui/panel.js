// The tray panel: status, models, tokens, memory, pulse check, actions, update bar.
"use strict";

const root = document.getElementById("panel");
const MEMORY_EVERY_MS = 3000;
const CONFIRM_MS = 5000;
const MINUTES = { min: 1, max: 120 };
const LINKS = {
  site: "https://www.demelos.com",
  releases: "https://github.com/fabiodemelo/MiniBionic/releases",
};

let state = null;
let memory = null;
let launchAtLogin = false;
let confirmRestart = false;
let memoryTimer = null;
let lastHeight = 0;

// MARK: Sections

function statusText(s) {
  if (s.restarting) return "Restarting Bionic…";
  if (!s.hasRefreshed) return "Checking Bionic…";
  if (s.health === "running") {
    const working = s.loaded.filter((m) => m.busy).length;
    return working > 0 ? `Bionic is working · ${Format.plural(working, "model")} busy` : "Bionic is running";
  }
  return s.health === "appNotRunning" ? "Bionic isn't running" : "Bionic isn't answering";
}

function header(s) {
  const color = { running: "var(--green)", appNotRunning: "var(--red)", serverUnresponsive: "var(--orange)" }[s.health];
  return el("div", { class: "header" },
    el("span", { class: "dot", style: `background:${color}`, "aria-hidden": "true" }),
    el("div", { class: "grow" }, el("h1", {}, "Mini Bionic"), el("div", { class: "caption" }, statusText(s))),
    s.healthy && s.busy ? spinner(true) : null);
}

function banner(s) {
  if (!s.message) return null;
  return el("div", { class: "banner", role: "status" },
    el("div", { class: "grow" }, s.message),
    iconButton("close", "Dismiss", () => invoke("dismiss_message")));
}

const title = (text, count) => el("div", { class: "title" }, text, count === undefined ? null : el("span", { class: "count" }, count));

function loadedDetails(model) {
  const parts = [model.activityLabel];
  if (model.queued > 0) parts.push(`${model.queued} waiting`);
  if (model.contextLength) parts.push(`${Math.floor(model.contextLength / 1024)}K ctx`);
  if (model.sizeBytes) parts.push(Format.bytes(model.sizeBytes));
  return parts.join(" · ");
}

function loadedSection(s) {
  const rows = s.loaded.map((model) => {
    const busy = s.busyKeys.includes(model.modelKey);
    return el("div", { class: "row" },
      el("span", { class: "lead" }, model.busy ? spinner() : el("span", { class: "ring", "aria-hidden": "true" })),
      el("div", { class: "grow" },
        el("div", { class: "name", title: model.displayName }, model.displayName),
        el("div", { class: model.busy ? "details busy" : "details" }, loadedDetails(model))),
      busy ? spinner() : [
        iconButton("reload", "Reload: unload and load again", () => invoke("reload_model", { key: model.modelKey, identifier: model.identifier })),
        iconButton("eject", "Eject: unload from memory", () => invoke("eject_model", { key: model.modelKey, identifier: model.identifier })),
      ]);
  });
  const empty = s.loaded.length === 0 ? el("div", { class: "caption" }, s.healthy ? "No models loaded" : "—") : null;
  return el("section", { class: "card" }, title("Loaded models", s.loaded.length), empty, rows);
}

function diskSection(s) {
  const loadedKeys = new Set(s.loaded.map((m) => m.modelKey));
  const rows = s.onDisk.map((model) => {
    const pinned = s.keepLoaded.includes(model.modelKey);
    const details = [model.paramsString, model.quantizationName, model.sizeBytes ? Format.bytes(model.sizeBytes) : null]
      .filter(Boolean).join(" · ");
    let trailing;
    if (s.busyKeys.includes(model.modelKey)) trailing = spinner();
    else if (loadedKeys.has(model.modelKey)) trailing = el("span", { class: "loaded-tag" }, "Loaded");
    else trailing = iconButton("play", "Load with Bionic's saved settings", () => invoke("load_model", { key: model.modelKey }), { disabled: !s.healthy });
    return el("div", { class: "row" },
      iconButton(pinned ? "pinned" : "pin", pinned ? "Pinned: kept loaded by the pulse check. Click to unpin." : "Pin: keep this model loaded",
        () => invoke("toggle_pin", { key: model.modelKey }), { class: pinned ? "icon-button on" : "icon-button", "aria-pressed": String(pinned) }),
      el("div", { class: "grow" },
        el("div", { class: "name", title: model.displayName }, model.displayName),
        el("div", { class: "details" }, details)),
      trailing);
  });
  const hint = s.onDisk.length > 0 ? el("div", { class: "hint" }, "Pin a model to have the pulse check reload it if it drops.") : null;
  return el("section", { class: "card" }, title("My models", s.onDisk.length), rows, hint);
}

const stat = (label, value) => el("div", { class: "stat" }, el("div", { class: "value" }, value), el("div", { class: "label" }, label));

function tokenSection(s) {
  const last = s.stats.last;
  return el("section", { class: "card" },
    title("Tokens today", s.stats.replies),
    el("div", { class: "stats" },
      stat("Written", Format.tokens(s.stats.totalCompletionTokens)),
      stat("Last reply", last ? Format.tokens(last.completionTokens) : "—"),
      stat("Speed", last ? `${last.tokensPerSecond.toFixed(0)} tok/s` : "—"),
      stat("Last prompt", last && last.promptTokens !== null ? Format.tokens(last.promptTokens) : "—")));
}

function setLimit(gb, s) {
  invoke("set_memory_limit", { gb: Math.min(s.memoryLimitMaxGb, Math.max(2, gb)) });
}

function memorySection(s) {
  const m = memory;
  const fraction = m ? m.usedFraction : 0;
  return el("section", { class: "card" },
    title("Memory"),
    el("div", { class: "stats" },
      stat("Bionic + models", m ? Format.memory(m.bionicBytes) : "—"),
      stat("Computer in use", m ? `${Format.gigabytes(m.usedBytes)} / ${Format.gigabytes(m.totalBytes)}` : "—"),
      stat("Mini Bionic", m ? Format.bytes(m.ownBytes) : "—")),
    el("div", { class: fraction > 0.85 ? "meter high" : "meter", role: "meter", "aria-label": "Memory in use",
      "aria-valuemin": "0", "aria-valuemax": "100", "aria-valuenow": String(Math.round(fraction * 100)) },
      el("div", { style: `width:${(fraction * 100).toFixed(1)}%` })),
    el("div", { class: "switch-row" },
      el("span", {}, `Keep Bionic under ${s.memoryLimitGb} GB`),
      el("span", { class: "stepper" },
        el("button", { "aria-label": "Lower memory limit", disabled: s.memoryLimitGb <= 2, onclick: () => setLimit(s.memoryLimitGb - 1, s) }, "−"),
        el("button", { "aria-label": "Raise memory limit", disabled: s.memoryLimitGb >= s.memoryLimitMaxGb, onclick: () => setLimit(s.memoryLimitGb + 1, s) }, "+"))),
    el("div", { class: "caption" }, "Loads that would go over are refused. If Bionic goes over, extra copies and idle models are unloaded, never pinned or working ones."));
}

function pulseSummary(s) {
  const parts = ["Restarts Bionic if it's closed or stops answering, and reloads pinned models."];
  if (s.lastPulse) parts.push(`Last check ${s.lastPulse}.`);
  if (s.restartCount > 0 && s.lastRestart) parts.push(`Restarted ${s.restartCount}×, last at ${s.lastRestart}.`);
  return parts.join(" ");
}

function setPulse(enabled, minutes) {
  invoke("set_pulse", { enabled, minutes: Math.min(MINUTES.max, Math.max(MINUTES.min, minutes)) });
}

function pulseSection(s) {
  const toggle = el("input", { type: "checkbox", class: "switch", id: "pulse", checked: s.pulseEnabled,
    onchange: (e) => setPulse(e.target.checked, s.pulseMinutes) });
  const login = el("input", { type: "checkbox", id: "login", checked: launchAtLogin, onchange: async (e) => {
    try {
      launchAtLogin = await invoke("set_launch_at_login", { enabled: e.target.checked });
    } catch (error) {
      launchAtLogin = !e.target.checked;
      console.error(error);
    }
    render();
  } });
  return el("section", { class: "card" },
    el("div", { class: "switch-row" }, el("label", { class: "title", for: "pulse" }, "Pulse check"), toggle),
    el("div", { class: "switch-row" },
      el("span", { class: s.pulseEnabled ? "" : "caption" }, `Every ${s.pulseMinutes} min`),
      el("span", { class: "stepper" },
        el("button", { "aria-label": "Less often", disabled: !s.pulseEnabled || s.pulseMinutes <= MINUTES.min, onclick: () => setPulse(true, s.pulseMinutes - 1) }, "−"),
        el("button", { "aria-label": "More often", disabled: !s.pulseEnabled || s.pulseMinutes >= MINUTES.max, onclick: () => setPulse(true, s.pulseMinutes + 1) }, "+"))),
    el("div", { class: "caption" }, pulseSummary(s)),
    el("label", { class: "check" }, login, "Open Mini Bionic at login"));
}

function restartTapped(s) {
  // A restart stops any reply in progress, so a busy Bionic needs a second click.
  if (s.busy && !confirmRestart) {
    confirmRestart = true;
    render();
    setTimeout(() => { confirmRestart = false; render(); }, CONFIRM_MS);
    return;
  }
  confirmRestart = false;
  invoke("restart_bionic");
}

function actions(s) {
  return el("div", { class: "actions" },
    el("button", { class: "btn", title: "Checks Bionic now, and looks for a newer Mini Bionic", onclick: () => invoke("check_now") }, "Check now"),
    el("button", { class: confirmRestart ? "btn danger" : "btn", disabled: s.restarting, onclick: () => restartTapped(s) },
      confirmRestart ? "Confirm restart" : "Restart Bionic"),
    el("span", { class: "grow" }),
    el("button", { class: "btn", onclick: () => invoke("open_bionic") }, "Open Bionic"),
    iconButton("power", "Quit Mini Bionic (Bionic keeps running)", () => invoke("quit")));
}

function updateBar(s) {
  const u = s.update;
  if (u.phase === "available") {
    return el("div", { class: "update" },
      el("div", { class: "grow" }, el("strong", {}, `Update available: ${u.version}`), el("div", { class: "caption" }, `You have ${s.version}`)),
      el("button", { class: "btn primary", onclick: () => invoke("install_update") }, "Update now"));
  }
  if (u.phase === "working") {
    const label = (STAGES.find(([key]) => key === u.stage) || [null, "Updating"])[1];
    return el("div", { class: "update" }, spinner(), `${label}…`);
  }
  if (u.phase === "failed") {
    return el("div", { class: "update" }, el("div", { class: "grow" }, u.reason),
      el("button", { class: "btn", onclick: () => invoke("dismiss_update_failure") }, "OK"));
  }
  return null;
}

function footer(s) {
  return el("footer", { class: "footer" },
    el("button", { class: "link", onclick: () => invoke("open_link", { url: LINKS.site }) }, "Powered by ", el("strong", {}, "demelos LLC")),
    el("button", { class: "link", title: "See all releases", onclick: () => invoke("open_link", { url: LINKS.releases }) }, `Version ${s.version}`));
}

// MARK: Render

function render() {
  if (!state) return;
  const s = state;
  root.replaceChildren(
    header(s), banner(s) || "",
    loadedSection(s), diskSection(s), tokenSection(s), memorySection(s), pulseSection(s),
    actions(s), updateBar(s) || "", footer(s));
  fit();
}

/** The window follows the content's height. */
function fit() {
  const height = Math.ceil(root.getBoundingClientRect().height);
  if (height !== lastHeight) {
    lastHeight = height;
    invoke("fit_panel", { height });
  }
}

async function sampleMemory() {
  memory = await invoke("get_memory");
  render();
}

// Memory updates only while the panel is showing.
function startMemory() {
  if (memoryTimer) return;
  sampleMemory();
  memoryTimer = setInterval(sampleMemory, MEMORY_EVERY_MS);
}

function stopMemory() {
  clearInterval(memoryTimer);
  memoryTimer = null;
}

async function start() {
  listen("state", (next) => { state = next; render(); });
  listen("panel-shown", async () => {
    launchAtLogin = await invoke("get_launch_at_login");
    startMemory();
  });
  window.addEventListener("blur", stopMemory);
  window.addEventListener("focus", startMemory);
  document.addEventListener("keydown", (e) => { if (e.key === "Escape") tauri.window.getCurrentWindow().hide(); });
  state = await invoke("get_state");
  launchAtLogin = await invoke("get_launch_at_login");
  render();
  if (document.hasFocus()) startMemory();
}

start().catch((error) => console.error("Mini Bionic panel:", error));
