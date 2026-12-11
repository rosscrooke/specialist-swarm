"use strict";

/* ------------------------------------------------------------------ *
 * Helpers
 * ------------------------------------------------------------------ */
const $ = (sel, root = document) => root.querySelector(sel);
const esc = (s) =>
  String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

function md(text) {
  if (!text) return "";
  if (window.marked && window.DOMPurify) {
    return window.DOMPurify.sanitize(window.marked.parse(text, { gfm: true }));
  }
  return `<pre class="plain">${esc(text)}</pre>`;
}

function fmtClock(ms) {
  if (ms == null || !isFinite(ms) || ms < 0) ms = 0;
  const s = Math.floor(ms / 1000);
  return `${String(Math.floor(s / 60)).padStart(2, "0")}:${String(s % 60).padStart(2, "0")}`;
}

function fmtNum(n) {
  if (n == null) return "—";
  if (n >= 1e6) return `${(n / 1e6).toFixed(1)}M`;
  if (n >= 1e3) return `${(n / 1e3).toFixed(1)}k`;
  return String(n);
}

function fmtBytes(n) {
  if (!n) return "";
  return n > 1024 * 1024 ? `${(n / 1024 / 1024).toFixed(1)} MB` : `${Math.round(n / 1024)} KB`;
}

function initials(name) {
  const words = name.split(/\s+/).filter((w) => /^[A-Z]/.test(w));
  return (words.length ? words.slice(0, 2).map((w) => w[0]).join("") : name.slice(0, 2)).toUpperCase();
}

async function api(path, body) {
  const res = await fetch(path, body === undefined ? {} : {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw Object.assign(new Error(data.error || res.statusText), { data });
  return data;
}

/* ------------------------------------------------------------------ *
 * State
 * ------------------------------------------------------------------ */
let CONFIG = null;
let rfpOverride = null;
let state = null;
let source = null;
let ticker = null;
let renderQueued = false;

function freshState() {
  const agents = new Map();
  const coord = {
    name: CONFIG.coordinator.name, key: "coordinator", role: "coordinator",
    model: CONFIG.coordinator.model, skill: CONFIG.coordinator.skill,
    intervals: [], running: false,
  };
  agents.set(coord.name, coord);
  for (const s of CONFIG.specialists) agents.set(s.name, newSpecialist(s));
  return {
    agents, coord,
    t0: null, lastTs: null, offset: null,
    live: false, replay: false, speed: 1,
    sessionId: null, consoleUrl: null, title: null,
    toolCalls: 0, usage: null, files: [],
    finished: false, done: false, collecting: false, error: null,
    activity: "Waiting for an RFP.", speech: "",
    allRepliedAnnounced: false,
  };
}

function newSpecialist(s) {
  return {
    ...s, role: "specialist", status: "standby",
    intervals: [], running: false,
    briefs: [], replies: [], delegatedAt: null, repliedAt: null,
  };
}

function specialists() {
  return [...state.agents.values()].filter((a) => a.role === "specialist");
}

function agentFor(name) {
  if (!name) return null;
  let a = state.agents.get(name);
  if (!a) {
    // An agent we didn't know about (e.g. the Critic stretch goal) — add a card for it.
    a = newSpecialist({ key: "other", name, model: "", skill: "" });
    state.agents.set(name, a);
    buildCards();
  }
  return a;
}

function nowMs() {
  if (state.live && !state.done) return Date.now() - (state.offset ?? 0);
  return state.lastTs ?? Date.now();
}

/* ------------------------------------------------------------------ *
 * Event handling
 * ------------------------------------------------------------------ */
function handle(ev) {
  const isApp = ev.type.startsWith("app.");
  const t = Date.parse(ev.ts);

  if (!isApp && isFinite(t)) {
    if (state.t0 == null) state.t0 = t;
    state.lastTs = Math.max(state.lastTs ?? t, t);
    if (state.live) {
      const off = Date.now() - t;
      state.offset = state.offset == null ? off : Math.min(state.offset, off);
    }
  }
  const at = !isApp && isFinite(t) ? t : (state.lastTs ?? state.t0);

  switch (ev.type) {
    case "app.session":
      state.sessionId = ev.session_id;
      state.consoleUrl = ev.console_url;
      state.title = ev.title;
      state.replay = !!ev.replay;
      state.live = !ev.replay;
      state.speed = ev.speed || 1;
      $("#dealTitle").textContent = ev.title || "Deal";
      setStatus(state.replay ? "replay" : "live", state.replay ? `Replay ×${state.speed}` : "Live");
      feed({ cls: "system", at, html: `${state.replay ? "Replaying" : "Started"} session <code>${esc(ev.session_id)}</code>` });
      state.activity = "Reading the RFP…";
      break;

    case "session.thread_status_running": {
      const a = agentFor(ev.agent_name);
      if (!a) break;
      a.running = true;
      a.intervals.push([at, null]);
      if (a.role === "specialist" && a.status !== "replied") a.status = "working";
      break;
    }

    case "session.thread_status_idle": {
      const a = agentFor(ev.agent_name);
      if (!a) break;
      a.running = false;
      const open = a.intervals.findLast((iv) => iv[1] == null);
      if (open) open[1] = at;
      if (a.role === "coordinator" && !state.finished) {
        const waiting = specialists().filter((s) => s.status === "working" || s.status === "briefed");
        if (waiting.length) state.activity = `Waiting on ${waiting.map(shortName).join(", ")}…`;
      }
      break;
    }

    case "session.thread_created": {
      const a = agentFor(ev.agent_name);
      if (!a) break;
      if (a.status === "standby") a.status = "briefed";
      feed({ cls: "talk", at, html: `${tag(state.coord)} <span class="arrow">spawned a thread for</span> ${tag(a)}` });
      break;
    }

    case "agent.thread_message_sent": {
      const a = agentFor(ev.to_agent_name);
      if (!a) break;
      a.briefs.push(ev.text || "");
      a.delegatedAt ??= at;
      if (a.status !== "working") a.status = "briefed";
      if (a.replies.length) a.status = "working"; // follow-up after a reply
      feed({
        cls: "talk clickable", at,
        html: `${tag(state.coord)}<span class="arrow">→</span>${tag(a)} <span class="arrow">brief sent</span>${quote(ev.text, a)}`,
        onClick: () => openDrawer(a, "brief"),
      });
      state.activity = `Briefing ${a.name}…`;
      break;
    }

    case "agent.thread_message_received": {
      const a = agentFor(ev.from_agent_name);
      if (!a) break;
      a.replies.push(ev.text || "");
      a.repliedAt = at;
      a.status = "replied";
      feed({
        cls: "talk clickable", at,
        html: `${tag(a)}<span class="arrow">→</span>${tag(state.coord)} <span class="arrow">reported back</span>${quote(ev.text, a)}`,
        onClick: () => openDrawer(a, "reply"),
      });
      const specs = specialists();
      if (!state.allRepliedAnnounced && specs.length && specs.every((s) => s.replies.length)) {
        state.allRepliedAnnounced = true;
        feed({ cls: "milestone talk", at, html: `All ${specs.length} specialists reported back — synthesising.` });
      }
      break;
    }

    case "agent.message":
      if (ev.text) {
        state.speech = ev.text;
        feed({ cls: "talk", at, html: `${tag(state.coord)}${quote(ev.text, state.coord)}` });
      }
      break;

    case "agent.thinking":
      state.activity = "Thinking…";
      break;

    case "agent.tool_use":
      state.toolCalls += 1;
      state.activity = `${ev.name || "tool"} · ${ev.summary || ""}`;
      feed({
        cls: "tool", at,
        html: `<span class="tool-name">${esc(ev.name || "tool")}</span><span class="code" title="${esc(ev.summary)}">${esc(ev.summary || "")}</span>`,
      });
      break;

    case "session.usage":
      state.usage = ev.usage;
      break;

    case "session.status_idle":
    case "session.status_terminated":
      state.finished = true;
      state.activity = "Session finished.";
      feed({ cls: "milestone", at, html: "Swarm finished." });
      break;

    case "app.collecting":
      state.collecting = true;
      state.activity = "Collecting deliverables from the session…";
      break;

    case "app.files":
      state.files = ev.files || [];
      state.activity = state.files.length ? "Deliverable ready." : "No files were produced.";
      feed({
        cls: state.files.length ? "milestone" : "system", at,
        html: state.files.length ? `Delivered ${state.files.map((f) => esc(f.name)).join(", ")}` : "No files found in /mnt/session/outputs/.",
      });
      renderDeliverable();
      break;

    case "app.error":
      state.error = ev.message;
      feed({ cls: "system error", at, html: esc(ev.message) });
      showBanner(ev.message, true);
      break;

    case "app.done":
      state.done = true;
      stopStream();
      setStatus(state.error ? "error" : "done", state.error ? "Failed" : state.replay ? "Replay complete" : "Complete");
      setBusy(false);
      break;
  }
  queueRender();
}

/* ------------------------------------------------------------------ *
 * Rendering
 * ------------------------------------------------------------------ */
function tag(a) {
  return `<span class="tag" data-agent="${esc(a.key)}">${esc(shortName(a))}</span>`;
}

function shortName(a) {
  return a.role === "coordinator" ? "Senior Partner" : a.name.replace(/ (Specialist|Analyst|Reviewer)$/, "");
}

function quote(text, a) {
  if (!text) return "";
  return `<div class="quote md" style="--c: var(--c-${esc(a.key)}, var(--c-other))">${md(text)}</div>`;
}

// Follow new events unless the user has scrolled up to read something.
let followFeed = true;

function scrollFeed() {
  if (!followFeed) return;
  const list = $("#feed");
  list.scrollTop = list.scrollHeight;
}

function feed({ cls = "", at, html, onClick }) {
  const list = $("#feed");
  const empty = list.querySelector(".empty");
  if (empty) empty.remove();

  const li = document.createElement("li");
  li.className = `ev ${cls}`;
  const rel = state.t0 != null && at != null ? fmtClock(at - state.t0) : "··:··";
  li.innerHTML = `<span class="t">${rel}</span><div class="body">${html}</div>`;
  if (onClick) li.querySelector(".body").addEventListener("click", (e) => {
    if (!e.target.closest(".more")) onClick();
  });
  list.appendChild(li);

  const q = li.querySelector(".quote");
  if (q) requestAnimationFrame(() => {
    if (q.scrollHeight > q.clientHeight + 4) {
      const more = document.createElement("button");
      more.className = "more";
      more.type = "button";
      more.textContent = "Show more";
      more.addEventListener("click", () => {
        q.classList.toggle("expanded");
        more.textContent = q.classList.contains("expanded") ? "Show less" : "Show more";
      });
      q.after(more);
    }
    scrollFeed();
  });
  scrollFeed();
}

function buildCards() {
  const row = $("#specRow");
  row.innerHTML = "";
  for (const a of specialists()) {
    const card = document.createElement("article");
    card.className = "node spec";
    card.tabIndex = 0;
    card.dataset.name = a.name;
    card.style.setProperty("--c", `var(--c-${a.key}, var(--c-other))`);
    card.innerHTML = `
      <header>
        <div class="avatar" data-agent="${esc(a.key)}">${esc(initials(a.name))}</div>
        <div class="who"><h3>${esc(shortName(a))}</h3><p class="meta">${esc(a.model || "agent")}</p></div>
      </header>
      ${a.skill ? `<span class="skill" title="Skill">⚙ ${esc(a.skill)}</span>` : ""}
      <div class="row"><span class="chip">Standby</span><span class="timer"></span></div>
      <div class="snippet"></div>
      <div class="bar"></div>`;
    card.addEventListener("click", () => openDrawer(a));
    card.addEventListener("keydown", (e) => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); openDrawer(a); } });
    row.appendChild(card);
  }
  $("#coordName").textContent = state.coord.name;
  $("#coordMeta").textContent = `Coordinator · ${state.coord.model} · ⚙ ${state.coord.skill}`;
  queueRender();
}

const STATUS_LABEL = { standby: "Standby", briefed: "Briefed", working: "Working", replied: "Replied" };

function updateCards() {
  const now = nowMs();
  for (const card of document.querySelectorAll(".spec")) {
    const a = state.agents.get(card.dataset.name);
    if (!a) continue;
    card.classList.toggle("working", a.status === "working" || a.status === "briefed");
    card.classList.toggle("replied", a.status === "replied");
    const chip = card.querySelector(".chip");
    chip.className = `chip ${a.status}`;
    chip.textContent = STATUS_LABEL[a.status] || a.status;
    const end = a.status === "replied" ? a.repliedAt : now;
    card.querySelector(".timer").textContent = a.delegatedAt ? fmtClock(end - a.delegatedAt) : "";
    const last = a.replies.at(-1);
    card.querySelector(".snippet").textContent = last ? last.replace(/[#*_`>|-]+/g, " ").replace(/\s+/g, " ").trim().slice(0, 220) : "";
  }

  const c = state.coord;
  const anyWorking = specialists().some((a) => a.status === "working" || a.status === "briefed");
  const chip = $("#coordChip");
  let label = "Standby", cls = "";
  if (state.done && state.files.length) { label = "Delivered"; cls = "done"; }
  else if (state.finished) { label = "Finished"; cls = "done"; }
  else if (c.running) { label = "Working"; cls = "working"; }
  else if (anyWorking) { label = "Waiting on team"; cls = "waiting"; }
  else if (state.t0 != null) { label = "Idle"; }
  chip.className = `chip ${cls}`;
  chip.textContent = label;
  $("#coordCard").classList.toggle("busy", c.running && !state.finished);
  $("#coordActivity").textContent = state.activity;
  const speech = $("#coordSpeech");
  if (speech.dataset.src !== state.speech) {
    speech.dataset.src = state.speech;
    speech.innerHTML = md(state.speech);
  }
}

function drawWires() {
  const svg = $("#wires");
  const board = $("#board").getBoundingClientRect();
  const coord = $("#coordCard").getBoundingClientRect();
  const x0 = coord.left + coord.width / 2 - board.left;
  const y0 = coord.bottom - board.top;
  let paths = "";
  for (const card of document.querySelectorAll(".spec")) {
    const a = state.agents.get(card.dataset.name);
    const r = card.getBoundingClientRect();
    const x1 = r.left + r.width / 2 - board.left;
    const y1 = r.top - board.top;
    const my = (y0 + y1) / 2;
    let cls = "";
    if (a?.status === "briefed" || a?.status === "working") cls = "active";
    else if (a?.status === "replied") cls = nowMs() - a.repliedAt < 4000 && !state.done ? "reply" : "done";
    paths += `<path class="${cls}" style="--wire: var(--c-${a?.key || "other"}, var(--c-other))" d="M${x0},${y0} C${x0},${my} ${x1},${my} ${x1},${y1}"/>`;
  }
  svg.innerHTML = paths;
}

function renderPhases() {
  const order = ["read", "delegate", "work", "synth", "deliver"];
  let current = -1;
  if (state.t0 != null) {
    const specs = specialists();
    const delegated = specs.filter((a) => a.delegatedAt).length;
    const replied = specs.filter((a) => a.replies.length).length;
    if (state.finished || state.collecting || state.files.length) current = 4;
    else if (delegated === 0) current = 0;
    else if (delegated < specs.length && replied === 0) current = 1;
    else if (replied < delegated) current = 2;
    else current = 3;
  }
  const allDone = state.done && state.files.length > 0;
  document.querySelectorAll("#phases li").forEach((li) => {
    const i = order.indexOf(li.dataset.phase);
    li.classList.toggle("complete", allDone || i < current);
    li.classList.toggle("active", !allDone && i === current);
  });
}

function renderGantt() {
  const box = $("#gantt");
  if (state.t0 == null) {
    box.innerHTML = `<p class="empty">Thread activity appears here once the deal starts.</p>`;
    return;
  }
  const now = nowMs();
  const span = Math.max(now - state.t0, 60_000);
  const pct = (t) => `${(((t - state.t0) / span) * 100).toFixed(3)}%`;
  const width = (a, b) => `${(((b - a) / span) * 100).toFixed(3)}%`;

  let html = "";
  for (const a of state.agents.values()) {
    const segs = a.intervals.map(([s, e]) =>
      `<div class="seg ${e == null ? "open" : ""}" style="left:${pct(s)};width:${width(s, e ?? now)}"></div>`).join("");
    const marks = (a.role === "specialist" && a.repliedAt) ? `<div class="mark" style="left:${pct(a.repliedAt)}" title="Reply received"></div>` : "";
    html += `<div class="label" style="--c: var(--c-${esc(a.key)}, var(--c-other))"><span class="swatch"></span>${esc(shortName(a))}</div>
             <div class="track" style="--c: var(--c-${esc(a.key)}, var(--c-other))">${segs}${marks}</div>`;
  }
  const step = [15, 30, 60, 120, 300, 600].map((s) => s * 1000).find((s) => span / s <= 8) || 600_000;
  let ticks = "";
  for (let t = 0; t <= span; t += step) ticks += `<span style="left:${((t / span) * 100).toFixed(2)}%">${fmtClock(t)}</span>`;
  html += `<div class="axis">${ticks}</div>`;
  box.innerHTML = html;
}

function renderClock() {
  $("#clock").textContent = state.t0 != null ? fmtClock(nowMs() - state.t0) : "00:00";
}

function render() {
  renderQueued = false;
  if (!state) return;
  updateCards();
  renderPhases();
  renderGantt();
  renderClock();
  drawWires();
}

function queueRender() {
  if (!renderQueued) {
    renderQueued = true;
    requestAnimationFrame(render);
  }
}

function renderDeliverable() {
  const panel = $("#deliverable");
  panel.classList.remove("hidden");
  const link = $("#consoleLink");
  link.href = state.consoleUrl || "#";

  const specs = specialists();
  const stats = [
    ["Elapsed", state.t0 != null ? fmtClock((state.lastTs ?? state.t0) - state.t0) : "—"],
    ["Specialists", `${specs.filter((a) => a.replies.length).length} / ${specs.length}`],
    ["Coordinator tool calls", state.toolCalls],
    ["Tokens in / out", state.usage ? `${fmtNum(state.usage.input_tokens)} / ${fmtNum(state.usage.output_tokens)}` : "—"],
  ];
  $("#stats").innerHTML = stats.map(([k, v]) => `<div class="stat"><div class="v">${esc(v)}</div><div class="k">${esc(k)}</div></div>`).join("");

  const list = $("#files");
  list.innerHTML = "";
  if (!state.files.length) {
    list.innerHTML = `<li><span class="fname">No files were produced. Check the session in the Console.</span></li>`;
    return;
  }
  for (const f of state.files) {
    const ext = (f.name.split(".").pop() || "").toLowerCase();
    const li = document.createElement("li");
    li.innerHTML = `
      <span class="ficon ${ext === "docx" ? "" : "txt"}">${esc(ext.toUpperCase().slice(0, 4))}</span>
      <span class="fname" title="${esc(f.name)}">${esc(f.name)}</span>
      <span class="fsize">${esc(fmtBytes(f.size))}</span>
      ${ext === "docx" ? "" : `<a class="btn ghost" href="${esc(f.url)}" target="_blank" rel="noopener">Open</a>`}
      <a class="btn ${ext === "docx" ? "primary" : "ghost"}" href="${esc(f.url)}?download=1">Download</a>`;
    list.appendChild(li);
  }
  const docxFile = state.files.find((f) => f.name.toLowerCase().endsWith(".docx"));
  if (docxFile) previewDocx(docxFile.url);
}

async function previewDocx(url) {
  const box = $("#docPreview");
  if (!window.docx || !window.JSZip) return; // preview libs unavailable (offline) — download still works
  try {
    const blob = await (await fetch(url)).blob();
    box.innerHTML = "";
    box.classList.remove("hidden");
    await window.docx.renderAsync(blob, box, null, { inWrapper: true, className: "docx", ignoreLastRenderedPageBreak: true });
  } catch (err) {
    box.classList.add("hidden");
    console.warn("docx preview failed", err);
  }
}

/* ------------------------------------------------------------------ *
 * Drawer
 * ------------------------------------------------------------------ */
let drawerAgent = null;

function openDrawer(a, tab) {
  drawerAgent = a;
  $("#drawerAvatar").textContent = initials(a.name);
  $("#drawerAvatar").dataset.agent = a.key;
  $("#drawerAvatar").className = "avatar";
  $("#drawerTitle").textContent = a.name;
  $("#drawerMeta").textContent = [a.model, a.skill && `skill: ${a.skill}`, STATUS_LABEL[a.status]].filter(Boolean).join(" · ");
  setTab(tab || (a.replies.length ? "reply" : "brief"));
  $("#drawer").classList.add("open");
  $("#drawer").setAttribute("aria-hidden", "false");
  $("#scrim").classList.remove("hidden");
}

function setTab(tab) {
  document.querySelectorAll(".tab").forEach((b) => b.classList.toggle("active", b.dataset.tab === tab));
  const a = drawerAgent;
  const items = tab === "brief" ? a.briefs : a.replies;
  $("#drawerBody").innerHTML = items.length
    ? items.map((t) => md(t)).join("<hr>")
    : `<p class="empty">${tab === "brief" ? "No brief sent yet." : "No reply yet."}</p>`;
}

function closeDrawer() {
  $("#drawer").classList.remove("open");
  $("#drawer").setAttribute("aria-hidden", "true");
  $("#scrim").classList.add("hidden");
}

/* ------------------------------------------------------------------ *
 * Run control
 * ------------------------------------------------------------------ */
function setStatus(kind, text) {
  const el = $("#runStatus");
  el.className = `run-status ${kind}`;
  $("#runStatusText").textContent = text;
}

function setBusy(busy) {
  $("#runBtn").disabled = busy || !CONFIG?.ready;
  $("#replaySelect").disabled = busy;
  $("#rfpBtn").disabled = busy;
}

function showBanner(text, isError = false) {
  const b = $("#banner");
  b.textContent = text;
  b.classList.toggle("error", isError);
  b.classList.remove("hidden");
}

function resetView() {
  state = freshState();
  followFeed = true;
  $("#feed").innerHTML = "";
  $("#deliverable").classList.add("hidden");
  $("#docPreview").classList.add("hidden");
  $("#docPreview").innerHTML = "";
  $("#banner").classList.add("hidden");
  buildCards();
}

function stopStream() {
  if (source) { source.close(); source = null; }
}

function connect(runId) {
  stopStream();
  resetView();
  setBusy(true);
  setStatus("live", "Connecting…");
  source = new EventSource(`/api/runs/${runId}/stream`);
  source.onmessage = (e) => {
    try { handle(JSON.parse(e.data)); } catch (err) { console.error(err, e.data); }
  };
  source.onerror = () => {
    if (state.done) stopStream(); // otherwise the browser reconnects and resumes via Last-Event-ID
  };
}

async function startLive() {
  if (!confirm("Start a live deal? This runs the coordinator and four specialists and uses API credits.")) return;
  try {
    const { run_id } = await api("/api/run", { rfp: rfpOverride });
    connect(run_id);
  } catch (err) {
    if (err.data?.run_id) connect(err.data.run_id);
    else showBanner(err.message, true);
  }
}

async function startReplay(sessionId, speed = 8) {
  try {
    const { run_id } = await api("/api/replay", { session_id: sessionId, speed });
    connect(run_id);
  } catch (err) {
    showBanner(err.message, true);
  }
}

async function loadSessions() {
  const select = $("#replaySelect");
  const sessions = await api("/api/sessions").catch(() => []);
  select.innerHTML = `<option value="">Replay a past deal…</option>`;
  for (const s of sessions) {
    const when = s.started_at ? new Date(s.started_at).toLocaleString([], { dateStyle: "short", timeStyle: "short" }) : "";
    const opt = document.createElement("option");
    opt.value = s.session_id;
    opt.textContent = [s.title, when].filter(Boolean).join(" · ");
    select.appendChild(opt);
  }
  const custom = document.createElement("option");
  custom.value = "__custom";
  custom.textContent = "Enter a session ID…";
  select.appendChild(custom);
}

/* ------------------------------------------------------------------ *
 * Boot
 * ------------------------------------------------------------------ */
async function boot() {
  try {
    CONFIG = await api("/api/config");
  } catch (err) {
    showBanner(`Could not reach the server: ${err.message}`, true);
    return;
  }
  resetView();
  setBusy(false);

  if (!CONFIG.ready) {
    showBanner(`Setup incomplete — missing ${CONFIG.missing.join(", ")}. Run the setup scripts (see README), then reload.`);
  } else if (CONFIG.base_url) {
    showBanner(`ANTHROPIC_BASE_URL is set to ${CONFIG.base_url}. Managed Agents calls go there instead of the Anthropic API.`);
  }

  $("#runBtn").addEventListener("click", startLive);
  $("#replaySelect").addEventListener("change", (e) => {
    let id = e.target.value;
    e.target.value = "";
    if (id === "__custom") id = (prompt("Session ID (sesn_…)") || "").trim();
    if (id) startReplay(id);
  });

  document.querySelectorAll(".filter").forEach((btn) => btn.addEventListener("click", () => {
    document.querySelectorAll(".filter").forEach((b) => b.classList.toggle("active", b === btn));
    $("#feed").dataset.filter = btn.dataset.filter;
  }));

  document.querySelectorAll(".tab").forEach((b) => b.addEventListener("click", () => setTab(b.dataset.tab)));
  $("#drawerClose").addEventListener("click", closeDrawer);
  $("#scrim").addEventListener("click", closeDrawer);
  document.addEventListener("keydown", (e) => { if (e.key === "Escape") closeDrawer(); });

  // RFP editor
  const dialog = $("#rfpDialog");
  $("#rfpBtn").addEventListener("click", () => {
    $("#rfpText").value = rfpOverride ?? CONFIG.rfp.text;
    dialog.showModal();
  });
  $("#rfpReset").addEventListener("click", () => { $("#rfpText").value = CONFIG.rfp.text; });
  $("#rfpFile").addEventListener("change", async (e) => {
    const file = e.target.files[0];
    if (file) $("#rfpText").value = await file.text();
    e.target.value = "";
  });
  dialog.addEventListener("close", () => {
    if (dialog.returnValue !== "save") return;
    const text = $("#rfpText").value;
    rfpOverride = text.trim() && text !== CONFIG.rfp.text ? text : null;
    const heading = (rfpOverride ?? CONFIG.rfp.text).split("\n").find((l) => l.trim().startsWith("#"));
    $("#dealTitle").textContent = (heading ? heading.replace(/^#+\s*/, "") : "Custom RFP") + (rfpOverride ? " (custom)" : "");
    $("#rfpBtn").textContent = rfpOverride ? "Edit RFP •" : "Edit RFP";
  });
  $("#dealTitle").textContent = CONFIG.rfp.title;

  const feedList = $("#feed");
  feedList.addEventListener("wheel", () => requestAnimationFrame(() => {
    followFeed = feedList.scrollHeight - feedList.scrollTop - feedList.clientHeight < 40;
  }), { passive: true });
  feedList.addEventListener("scroll", () => {
    if (feedList.scrollHeight - feedList.scrollTop - feedList.clientHeight < 40) followFeed = true;
  }, { passive: true });

  window.addEventListener("resize", queueRender);
  ticker = setInterval(() => { if (state && state.live && !state.done) queueRender(); }, 1000);

  await loadSessions();

  // Re-attach to a live run if the page was reloaded mid-deal.
  const active = await api("/api/active").catch(() => ({}));
  if (active.run_id) return connect(active.run_id);

  // Bookmarkable demo link: /?replay=sesn_...&speed=8
  const params = new URLSearchParams(location.search);
  if (params.get("replay")) startReplay(params.get("replay"), Number(params.get("speed")) || 8);
}

document.addEventListener("DOMContentLoaded", boot);
