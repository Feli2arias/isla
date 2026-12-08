import Foundation

/// The OpenCode plugin Isla drops into `~/.config/opencode/plugins/isla.js`.
/// Works with the 1.x API (`server` + `event` hook, permission replies over the SDK client) and
/// the 2.x API (`setup` + `ctx.event.subscribe`, `ctx.permission.reply`). Fails open: if Isla
/// isn't running, OpenCode's own prompt is untouched.
public enum OpenCodePlugin {
    public static let fileName = "isla.js"
    public static let version = 1

    public static let source = #"""
// Managed by Isla (https://github.com/Feli2arias/isla). Isla rewrites or removes this file.
// isla-plugin-version: 1
import net from "node:net";
import os from "node:os";
import path from "node:path";
import crypto from "node:crypto";

const SOCK = path.join(os.homedir(), "Library/Application Support/Isla/run/isla.sock");
const ENV_KEYS = ["TERM_PROGRAM", "TERM_PROGRAM_VERSION", "__CFBundleIdentifier", "ITERM_SESSION_ID",
  "GHOSTTY_RESOURCES_DIR", "KITTY_WINDOW_ID", "KITTY_LISTEN_ON", "WEZTERM_PANE", "TMUX", "TMUX_PANE",
  "ZELLIJ", "ZELLIJ_SESSION_NAME", "ZELLIJ_PANE_ID", "VSCODE_PID", "CURSOR_TRACE_ID", "LC_TERMINAL", "TERM_SESSION_ID"];
const skip = ["1", "true", "yes", "on"].includes(String(process.env.ISLA_SKIP_HOOKS || "").toLowerCase());

function environment() {
  const out = {};
  for (const key of ENV_KEYS) if (process.env[key]) out[key] = process.env[key];
  return out;
}

function envelope(event, payload, blocking, cwd) {
  return { v: 1, id: crypto.randomUUID(), agent: "opencode", event, blocking, payload,
    context: { parentPID: process.ppid, ancestors: [process.pid, process.ppid], cwd: cwd || process.cwd(), environment: environment() } };
}

// One JSON line out; for blocking calls, one JSON line back. Resolves null on any failure.
function send(message, wait) {
  if (skip) return Promise.resolve(null);
  return new Promise((resolve) => {
    let done = false, buffer = "";
    const finish = (value) => { if (!done) { done = true; try { socket.destroy(); } catch {} resolve(value); } };
    const socket = net.connect(SOCK);
    socket.setTimeout(wait ? 0 : 2000);
    socket.on("connect", () => {
      socket.write(JSON.stringify(message) + "\n");
      if (!wait) { socket.end(); finish(null); }
    });
    socket.on("data", (chunk) => {
      buffer += chunk.toString("utf8");
      const end = buffer.indexOf("\n");
      if (end >= 0) { try { finish(JSON.parse(buffer.slice(0, end))); } catch { finish(null); } }
    });
    socket.on("timeout", () => finish(null));
    socket.on("error", () => finish(null));
    socket.on("close", () => finish(null));
  });
}

function decisionOf(reply) {
  try { return JSON.parse(reply && reply.stdout || "null")?.decision || null; } catch { return null; }
}

// Normalizes 1.x `Permission` and 2.x `permission.asked` into what Isla reads.
function permissionPayload(p) {
  const meta = p.metadata || {};
  const patterns = [].concat(p.patterns || p.pattern || p.resources || []).filter(Boolean);
  return { id: p.id, requestID: p.id, sessionID: p.sessionID, session_id: p.sessionID,
    tool_name: p.type || p.permission || p.action || "tool",
    tool_input: { command: meta.command || patterns.join(" "), description: p.title || p.message || undefined, file_path: meta.filePath || meta.filepath },
    patterns };
}

function forward(type, p, cwd) {
  const props = p || {};
  const sessionID = props.sessionID || props.info?.id;
  if (type === "permission.replied") {
    return send(envelope("permission.replied", { sessionID, session_id: sessionID, requestID: props.requestID || props.permissionID,
      reply: props.reply || props.response }, false, cwd), false);
  }
  if (type === "session.status") return send(envelope(type, { sessionID, session_id: sessionID, status: props.status }, false, cwd), false);
  if (["session.idle", "session.error", "session.compacted", "form.created", "form.replied", "form.cancelled", "session.created", "session.deleted"].includes(type)) {
    return send(envelope(type, { sessionID, session_id: sessionID, error: props.error?.name }, false, cwd), false);
  }
  return null;
}

async function ask(p, cwd, reply) {
  const payload = permissionPayload(p);
  const decision = decisionOf(await send(envelope("permission.asked", payload, true, cwd), true));
  if (decision === "once" || decision === "always" || decision === "reject") await reply(payload, decision).catch(() => {});
}

const plugin = {
  id: "isla",
  // OpenCode 1.x
  async server({ client, directory }) {
    return {
      event: async ({ event }) => {
        try {
          if (event.type === "permission.updated" || event.type === "permission.asked") {
            ask(event.properties, directory, (payload, decision) =>
              client.postSessionIdPermissionsPermissionId({ path: { id: payload.sessionID, permissionID: payload.id }, body: { response: decision } }));
          } else {
            forward(event.type, event.properties, directory);
          }
        } catch {}
      },
    };
  },
  // OpenCode 2.x
  async setup(ctx) {
    const controller = new AbortController();
    (async () => {
      const types = ["permission.asked", "permission.replied", "form.created", "form.replied", "form.cancelled", "session.status", "session.idle", "session.error"];
      for await (const event of ctx.event.subscribe({ types, signal: controller.signal })) {
        const props = event.properties || event;
        if (event.type === "permission.asked") {
          ask(props, ctx.directory, (payload, decision) => ctx.permission.reply({ sessionID: payload.sessionID, requestID: payload.id, decision }));
        } else {
          forward(event.type, props, ctx.directory);
        }
      }
    })().catch(() => {});
    return () => controller.abort();
  },
};

export default plugin;
"""#
}
