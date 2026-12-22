// ephedrine-opencode-plugin v1
// Tells Ephedrine (the menu bar app that keeps a Mac awake while coding agents
// work) when an OpenCode session is busy, the same way its Claude Code and
// Codex hooks do: a marker file per session in ~/.claude/ephedrine/sessions
// holding the time it runs out. Busy writes or renews it, idle removes it.
// Installed by `ephedrine setup` / `ephedrine agents`, which overwrite it.
//
//   opencode-<session>               the session is working (short lease, renewed)
//   opencode-<session>~tool-<call>   one running tool call (long lease)
//   opencode-<parent>~agent-<child>  a subagent's session, under its parent's
//                                    name so its end isn't "a session finished"
//   opencode-<session>~wait          "<since> question <folder>": it asked for
//                                    an answer or a permission and has none yet
//   opencode-<session>~stopped       stopped with Esc at this time, not finished
//
// Beside them, places/opencode-<session> says where the session runs, one
// fact per line, for the menu's Sessions list (see hook.sh, which does the same).

import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

const DIR = path.join(os.homedir(), ".claude", "ephedrine", "sessions");
const PLACES = path.join(os.homedir(), ".claude", "ephedrine", "places");
const SHORT = 600;    // a turn generating; renewed while its events keep coming
const TOOL = 7200;    // one tool call, which can run a long build without events
const written = new Map();   // marker name -> expiry we last wrote
const parents = new Map();   // child session -> parent session
const busy = new Set();      // marker names (sessions) we hold busy
const asks = new Map();      // open question or permission -> { sid, tool }
const dirs = new Map();      // session -> the folder it works in
const placed = new Set();    // sessions whose place we wrote

const clean = (s) => String(s).replace(/[^A-Za-z0-9._-]/g, "");
const now = () => Math.floor(Date.now() / 1000);

function props(event) {
  if (!event || typeof event !== "object") return {};
  return event.properties || event.data || {};   // V1 delivered `properties`, V2 `data`
}

function first(...values) {
  for (const v of values) if (typeof v === "string" && v.trim()) return v.trim();
  return null;
}

function sessionOf(event) {
  const p = props(event);
  return first(p.sessionID, p.sessionId, p.session_id, p.info && p.info.sessionID,
               p.part && p.part.sessionID, p.session && p.session.id, p.form && p.form.sessionID,
               event && event.sessionID, event && event.sessionId);
}

// The marker for a session: its own, or under its parent for a subagent's.
function base(sid) {
  const parent = parents.get(sid);
  return parent ? `opencode-${clean(parent)}~agent-${clean(sid)}` : `opencode-${clean(sid)}`;
}

function write(name, lease) {
  const expiry = now() + lease;
  const prev = written.get(name);
  if (prev && prev >= expiry - 30) return;   // renewed in the last 30 s: no need to write again
  try {
    fs.mkdirSync(DIR, { recursive: true });
    fs.writeFileSync(path.join(DIR, name), `${expiry}\n`);
    written.set(name, expiry);
  } catch (_) {}
}

function put(name, text) {
  try {
    fs.mkdirSync(DIR, { recursive: true });
    fs.writeFileSync(path.join(DIR, name), `${text}\n`);
  } catch (_) {}
}

// Where this session runs. Its date is when the turn began, or ended (touched).
function notePlace(sid, folder) {
  if (!sid || parents.has(sid)) return;
  const e = process.env;
  const facts = { cwd: folder || dirs.get(sid) || process.cwd(), pid: process.pid, app: e.__CFBundleIdentifier, tmux: e.TMUX_PANE,
                  tmux_socket: e.TMUX_PANE && (e.TMUX || "").split(",")[0], cmux: e.CMUX_SURFACE_ID, cmux_workspace: e.CMUX_WORKSPACE_ID };
  const text = Object.entries(facts).filter(([, v]) => v && !/[\x00-\x1f]/.test(v)).map(([k, v]) => `${k}=${v}\n`).join("");
  try {
    fs.mkdirSync(PLACES, { recursive: true, mode: 0o700 });
    fs.writeFileSync(path.join(PLACES, `opencode-${clean(sid)}`), text, { mode: 0o600 });
    placed.add(sid);
  } catch (_) {}
}

function touchPlace(sid) {
  try { fs.utimesSync(path.join(PLACES, `opencode-${clean(sid)}`), new Date(), new Date()); } catch (_) {}
}

function dropPlace(sid) {
  placed.delete(sid);
  try { fs.unlinkSync(path.join(PLACES, `opencode-${clean(sid)}`)); } catch (_) {}
}

// It waits for its human. After 6 s without an answer Ephedrine says so.
const waitOf = (sid) => `opencode-${clean(parents.get(sid) || sid)}~wait`;

// OpenCode going away in the middle of a turn: nothing is working any more.
// One listener for the process, however many projects load this file.
const EXIT = Symbol.for("ephedrine.opencode.exit");
if (!globalThis[EXIT]) {
  globalThis[EXIT] = new Set();
  process.once("exit", () => { for (const clear of globalThis[EXIT]) clear(); });
}
globalThis[EXIT].add(() => {
  for (const name of [...written.keys()]) remove(name);
  for (const sid of [...placed]) dropPlace(sid);
});

function asked(id, sid, dir, call) {
  if (!id || !sid || asks.has(id)) return;
  // The call that asks stands still until it's answered. 2.x says which it is; else, with one open, it's that one.
  const open = [...written.keys()].filter((n) => n.startsWith(`${base(sid)}~tool-`));
  const named = call && open.find((n) => n === `${base(sid)}~tool-${clean(call)}`);
  const tool = named || (open.length === 1 ? open[0] : null);
  if (tool) remove(tool);
  asks.set(id, { sid, tool });
  const name = path.basename(dir || "").replace(/[\x00-\x1f]/g, "").slice(0, 60);
  put(waitOf(sid), `${now() + 6} question ${name}`.trim());
}

function answered(id) {
  const ask = asks.get(id);
  if (!ask) return;
  forget(id);
  markBusy(ask.sid);
  if (ask.tool) write(ask.tool, TOOL);
}

function forget(id) {
  const name = waitOf(asks.get(id).sid);
  asks.delete(id);
  if (![...asks.values()].some((a) => waitOf(a.sid) === name)) remove(name);
}

function remove(name) {
  written.delete(name);
  try { fs.unlinkSync(path.join(DIR, name)); } catch (_) {}
}

function markBusy(sid) {
  if (!sid) return;
  const name = base(sid);
  if (!busy.has(name)) { remove(`${name}~stopped`); notePlace(sid); }
  busy.add(name);
  write(name, SHORT);
}

// `over`: the turn was stopped or the session is gone. Otherwise it finished,
// and a subagent it left working in the background goes on.
function markIdle(sid, { stopped = false, over = stopped } = {}) {
  if (!sid) return;
  const name = base(sid);
  if (stopped && !parents.has(sid)) put(`${name}~stopped`, now());   // first, so it never just looks finished
  for (const [id, ask] of [...asks]) if (ask.sid === sid) forget(id);
  if (busy.has(name)) touchPlace(sid);
  busy.delete(name);
  remove(name);
  // Its tool calls end with it, and a session's own end takes its subagents along.
  let files = [];
  try { files = fs.readdirSync(DIR); } catch (_) {}
  for (const f of files) {
    if (f.startsWith(`${name}~tool-`)) remove(f);
    if (parents.has(sid) || !f.startsWith(`opencode-${clean(sid)}~`) || f.endsWith("~stopped")) continue;
    if (!over && [...busy].some((kid) => f === kid || f.startsWith(`${kid}~`))) continue;
    remove(f);
  }
}

function toolStart(sid, call) {
  if (!sid) return;
  markBusy(sid);
  const name = `${base(sid)}~tool-${clean(call || "call")}`;
  if ([...asks.values()].some((a) => a.tool === name)) return;   // it's the one waiting for an answer
  write(name, TOOL);
}

function toolEnd(sid, call) {
  if (!sid) return;
  remove(`${base(sid)}~tool-${clean(call || "call")}`);
  if (busy.has(base(sid))) write(base(sid), SHORT);
}

function statusType(status) {
  if (typeof status === "string") return status.trim().toLowerCase();
  if (!status || typeof status !== "object") return null;
  return (first(status.type, status.status, status.state) || "").toLowerCase() || null;
}

// OpenCode reports Esc and a context overflow through session.error without
// ending the turn; the idle that follows ends it.
const NOT_THE_END = new Set(["MessageAbortedError", "ContextOverflowError"]);

function handle(event, folder) {   // folder: 1.x's project; 2.x events carry theirs
  if (!event || typeof event !== "object") return;
  const p = props(event);
  const sid = sessionOf(event);
  const dir = (event.location && event.location.directory) || (p.info && p.info.directory) || folder;
  if (sid && dir) dirs.set(sid, dir);
  switch (event.type) {
    case "session.created":
    case "session.updated": {
      const info = p.info || {};
      if (info.id && info.parentID) parents.set(info.id, info.parentID);    // 1.x
      if (p.sessionID && p.parentID) parents.set(p.sessionID, p.parentID);  // 2.x
      if (event.type === "session.updated" && info.time && info.time.archived) markIdle(info.id);
      return;
    }
    case "session.status": {
      const t = statusType(p.status);
      if (t === "busy" || t === "retry") markBusy(sid);
      else if (t === "idle") markIdle(sid);
      return;
    }
    case "session.execution.started":
    case "session.next.prompted":
    case "session.step.started":
      markBusy(sid);
      return;
    case "session.idle":
    case "session.execution.succeeded":
    case "session.execution.failed":
      markIdle(sid);
      return;
    case "session.deleted":
      markIdle(sid || (p.info && p.info.id), { over: true });
      dropPlace(sid || (p.info && p.info.id));
      parents.delete(sid);
      dirs.delete(sid);
      return;
    case "session.execution.interrupted":
      markIdle(sid, { stopped: p.reason === "user", over: true });
      return;
    case "session.error":
      if (!NOT_THE_END.has(p.error && p.error.name)) markIdle(sid);
      else if (p.error.name === "MessageAbortedError") put(`${base(sid)}~stopped`, now());   // Esc in 1.x: idle comes next
      return;
    case "permission.asked":
    case "permission.updated":   // before 1.4
    case "question.asked":
      asked(p.id, sid, (event.location && event.location.directory) || folder, p.source && p.source.id);
      return;
    case "form.created":         // 2.x: its question tool, among others
      asked(p.form && p.form.id, sid, (event.location && event.location.directory) || folder);
      return;
    case "permission.replied":
    case "question.replied":
    case "question.rejected":
      answered(first(p.requestID, p.permissionID, p.id));
      return;
    case "form.replied":
    case "form.cancelled":
      answered(p.id);
      return;
    case "session.tool.called":
    case "session.tool.input.started":
      toolStart(sid, first(p.callID, p.callId, p.toolCallID, p.id));
      return;
    case "session.tool.success":
    case "session.tool.failed":
      toolEnd(sid, first(p.callID, p.callId, p.toolCallID, p.id));
      return;
    case "message.part.updated": {
      // V1: a tool part's state says when the call runs and ends.
      const part = p.part || {};
      if (part.type === "tool" && part.state) {
        const s = part.sessionID || sid;
        if (part.state.status === "running") toolStart(s, part.callID);
        else if (part.state.status === "completed" || part.state.status === "error") toolEnd(s, part.callID);
      }
      if (sid && busy.has(base(sid))) write(base(sid), SHORT);   // still going: renew
      return;
    }
    default:
      if (sid && busy.has(base(sid))) write(base(sid), SHORT);
  }
}

const hooks = (folder) => ({
  event: async ({ event }) => { try { handle(event?.event || event, folder); } catch (_) {} },
  "tool.execute.before": async (input) => { try { toolStart(input?.sessionID, input?.callID); } catch (_) {} },
  "tool.execute.after": async (input) => { try { toolEnd(input?.sessionID, input?.callID); } catch (_) {} },
});

// Three loaders, one file (OpenCode 1.4 and later: 1.0 to 1.3 call every export
// as a function, 2.x refuses a function default, so setup skips those):
// - OpenCode 2.x loads `export default {id, setup}` and calls setup(api) once
//   per scope; events come from api.event.subscribe() (checked against 2.6.5,
//   which never calls server()).
// - OpenCode 1.x (1.19) reads a default export with an id as {id, server} and
//   throws "must default export an object with server()" without one, so
//   server(input) stays and returns the 1.x hooks.
// - Older ones call every export: the named one, and default's server().
// Markers written twice are harmless.
const LOADED = Symbol.for("ephedrine.opencode.loaded");

export const Ephedrine = async () => {
  if (globalThis[LOADED]) return {};
  globalThis[LOADED] = true;
  return hooks();
};

export default {
  id: "ephedrine",
  async server(input) { return hooks(input && input.directory); },
  setup(api) {
    const controller = new AbortController();
    const task = (async () => {
      try {
        for await (const event of api.event.subscribe({ signal: controller.signal })) {
          try { handle(event); } catch (_) {}
        }
      } catch (_) {}
    })();
    return async () => {
      controller.abort();
      await task;
    };
  },
};
