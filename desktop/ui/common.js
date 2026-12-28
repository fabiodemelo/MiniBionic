// Shared helpers for the panel and welcome window. Plain JS, no build step.
"use strict";

const tauri = window.__TAURI__;
const invoke = (command, args) => tauri.core.invoke(command, args);
const listen = (event, handler) => tauri.event.listen(event, (e) => handler(e.payload));

/** Builds an element; text always goes in as text, never as HTML. */
function el(tag, props = {}, ...children) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(props)) {
    if (value === undefined || value === null || value === false) continue;
    if (key === "class") node.className = value;
    else if (key.startsWith("on")) node.addEventListener(key.slice(2), value);
    else if (key in node && key !== "style") node[key] = value;
    else node.setAttribute(key, value);
  }
  for (const child of children.flat()) {
    if (child === null || child === undefined || child === false) continue;
    node.append(child instanceof Node ? child : document.createTextNode(String(child)));
  }
  return node;
}

const SVG_PATHS = {
  reload: "M13.5 8a5.5 5.5 0 1 1-1.6-3.9M13.5 2.5v3h-3",
  eject: "M8 3 3 9h10zM3 12h10",
  pin: "M6 2h4l-.5 4 2.5 2.5H4L6.5 6zM8 8.5V14",
  pinned: "M6 2h4l-.5 4 2.5 2.5H4L6.5 6zM8 8.5V14",
  play: "M8 1.8a6.2 6.2 0 1 0 0 12.4A6.2 6.2 0 0 0 8 1.8zM6.5 5.5v5l4-2.5z",
  power: "M8 2v6M4.6 4.2a5 5 0 1 0 6.8 0",
  close: "M4 4l8 8M12 4l-8 8",
};

function icon(name) {
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  svg.setAttribute("viewBox", "0 0 16 16");
  svg.setAttribute("aria-hidden", "true");
  const path = document.createElementNS("http://www.w3.org/2000/svg", "path");
  path.setAttribute("d", SVG_PATHS[name]);
  path.setAttribute("fill", name === "pinned" ? "currentColor" : "none");
  path.setAttribute("stroke", "currentColor");
  path.setAttribute("stroke-width", "1.5");
  path.setAttribute("stroke-linecap", "round");
  path.setAttribute("stroke-linejoin", "round");
  svg.append(path);
  return svg;
}

function iconButton(name, label, onclick, extra = {}) {
  return el("button", { class: "icon-button", title: label, "aria-label": label, onclick, ...extra }, icon(name));
}

const spinner = (big = false) => el("span", { class: big ? "spinner big" : "spinner", role: "img", "aria-label": "Working" });

const Format = {
  /** Like the Mac's file-size style: decimal units. */
  bytes(value) {
    if (value === null || value === undefined) return "—";
    const units = ["bytes", "KB", "MB", "GB", "TB"];
    let size = value;
    let unit = 0;
    while (size >= 1000 && unit < units.length - 1) {
      size /= 1000;
      unit += 1;
    }
    const digits = unit >= 3 ? (size >= 100 ? 0 : 1) : 0;
    return `${size.toFixed(digits)} ${units[unit]}`;
  },
  gigabytes(value) {
    return `${(value / 1073741824).toFixed(0)} GB`;
  },
  // Memory in the same GB as the computer's RAM size and the memory limit (1 GB = 1024³ bytes).
  memory(value) {
    return `${(value / 1073741824).toFixed(1)} GB`;
  },
  tokens(value) {
    return value >= 1000 ? `${(value / 1000).toFixed(1)}K` : String(value);
  },
  plural(count, word) {
    return `${count} ${word}${count === 1 ? "" : "s"}`;
  },
};

const STAGES = [
  ["downloading", "Downloading"],
  ["verifying", "Checking signature"],
  ["installing", "Installing"],
  ["reopening", "Reopening"],
];
