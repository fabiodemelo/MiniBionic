// The window shown on first launch, after an update, and while an update installs:
// the animated logo plus a live checklist, so the app never opens an empty window.
"use strict";

const root = document.getElementById("welcome");
/** Each welcome step is shown ticking for at least this long, so the list reads as progress. */
const STEP_MS = 550;
const STEP_COUNT = 4;

let mode = new URLSearchParams(location.search).get("mode") === "updating" ? "updating" : "welcome";
let state = null;
let info = { isUpdate: false, version: "" };
let revealed = 0;

function welcomeItems(s) {
  const found = s.hasRefreshed;
  const bionic = !found ? "Finding Bionic"
    : s.healthy ? "Bionic is running" : "Bionic isn't running yet: the pulse check will start it";
  let models = "Reading your models";
  if (s.onDisk.length > 0) models = `Found ${Format.plural(s.onDisk.length, "model")} on this computer`;
  else if (found && s.healthy) models = "No chat models yet: download one in Bionic";
  const pulse = s.pulseEnabled ? `Pulse check on, every ${s.pulseMinutes} min` : "Pulse check off";
  const steps = [
    [info.isUpdate ? `Installed version ${info.version}` : "Installed", true],
    [bionic, found],
    [models, found],
    [pulse, true],
  ];
  return steps.map(([text, ready], index) => {
    const status = index < revealed ? (ready ? "done" : "working") : index === revealed ? "working" : "waiting";
    return { text, status };
  });
}

function updateItems(s) {
  const u = s.update;
  const current = STAGES.findIndex(([key]) => key === u.stage);
  return STAGES.map(([, label], index) => {
    let status = "waiting";
    if (u.phase === "failed") status = "failed";
    else if (u.phase === "working") status = index < current ? "done" : index === current ? "working" : "waiting";
    return { text: label, status };
  });
}

const isFinished = () => mode === "welcome" && state && state.hasRefreshed && revealed >= STEP_COUNT;

function mark(status) {
  if (status === "done") return el("span", { class: "done" }, "✓");
  if (status === "failed") return el("span", { class: "failed" }, "✕");
  if (status === "working") return spinner(true);
  return el("span", { class: "empty" });
}

function footer(s) {
  if (mode === "updating") {
    if (s.update.phase === "failed") {
      return el("div", { class: "welcome-footer" },
        el("div", { class: "error" }, s.update.reason),
        el("button", { class: "btn large", onclick: async () => { await invoke("dismiss_update_failure"); invoke("close_welcome"); } }, "Close"));
    }
    return el("div", { class: "welcome-footer" }, el("div", { class: "where" }, "Mini Bionic reopens by itself when it's done."));
  }
  const where = navigator.userAgent.includes("Windows")
    ? "Mini Bionic lives in the system tray, by the clock"
    : "Mini Bionic lives in the tray, in the top bar";
  return el("div", { class: "welcome-footer" },
    el("div", { class: "where", style: `opacity:${isFinished() ? 1 : 0}` }, where),
    el("div", { class: "buttons" },
      el("button", { class: "btn large", onclick: () => invoke("close_welcome") }, "Close"),
      el("button", { class: "btn large prominent", disabled: !isFinished(), onclick: () => invoke("open_panel") }, "Open the panel")));
}

function render() {
  if (!state) return;
  const s = state;
  const updating = mode === "updating";
  const heading = updating ? "Updating Mini Bionic" : info.isUpdate ? "Mini Bionic is up to date" : "Welcome to Mini Bionic";
  const target = s.update.version || "new version";
  const sub = updating ? `${s.version} → ${target}` : `Version ${s.version}`;
  const items = updating ? updateItems(s) : welcomeItems(s);
  root.replaceChildren(
    el("div", { class: !isFinished() ? "logo working" : "logo", role: "img", "aria-label": "Mini Bionic" },
      el("span"), el("span"), el("span")),
    el("div", {}, el("h2", {}, heading), el("div", { class: "sub" }, sub)),
    el("div", { class: "checklist" }, items.map((item) =>
      el("div", { class: `item ${item.status}`, "aria-label": `${item.text}: ${item.status}` },
        el("span", { class: "mark", "aria-hidden": "true" }, mark(item.status)), item.text))),
    el("div", { class: "spacer" }),
    footer(s));
}

async function revealSteps() {
  while (revealed < STEP_COUNT) {
    await new Promise((resolve) => setTimeout(resolve, STEP_MS));
    // Wait on the Bionic and model steps until the first refresh has answered.
    if ((revealed === 1 || revealed === 2) && !(state && state.hasRefreshed)) continue;
    revealed += 1;
    render();
  }
}

async function start() {
  listen("state", (next) => { state = next; render(); });
  listen("welcome-mode", (next) => { mode = next; render(); });
  document.addEventListener("keydown", (e) => { if (e.key === "Escape" && mode === "welcome") invoke("close_welcome"); });
  info = await invoke("welcome_info");
  state = await invoke("get_state");
  render();
  if (mode === "welcome") revealSteps();
}

start().catch((error) => console.error("Mini Bionic welcome:", error));
