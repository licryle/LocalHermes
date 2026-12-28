import http from "node:http";
import { spawn } from "node:child_process";
import readline from "node:readline";
import { randomUUID } from "node:crypto";

const PORT = Number(process.env.PORT || 8000);
const MODEL = process.env.OPENCODE_MODEL || "opencode/deepseek-v4.1-flash-free";
const API_KEY = process.env.ADAPTER_API_KEY || "";
const ACP_BIN = process.env.OPENCODE_BIN || "opencode";
const ACP_CWD = "/tmp";
const DENY_POLICY = {
  policies: [{ action: "tool.use", resource: "*", effect: "deny" }]
};

class ACP {
  constructor() {
    this.nextId = 0;
    this.pending = new Map();
    this.sessions = new Map();
    this.child = spawn(ACP_BIN, ["acp"], {
      cwd: ACP_CWD,
      env: {
        ...process.env,
        OPENCODE_CONFIG_CONTENT: JSON.stringify(DENY_POLICY),
        OPENCODE_DISABLE_DEFAULT_PLUGINS: "true"
      },
      stdio: ["pipe", "pipe", "inherit"]
    });
    this.rl = readline.createInterface({ input: this.child.stdout });
    this.rl.on("line", line => this.onLine(line));
    this.child.on("exit", (code, signal) => {
      const err = new Error(`OpenCode ACP exited (${code ?? signal})`);
      for (const p of this.pending.values()) p.reject(err);
      this.pending.clear();
    });
    this.ready = this.request("initialize", {
      protocolVersion: 1,
      clientInfo: { name: "hermes-acp-sidecar", version: "1.0.0" },
      clientCapabilities: {}
    });
  }

  onLine(line) {
    let msg;
    try { msg = JSON.parse(line); } catch { return; }
    if (msg.id !== undefined && this.pending.has(msg.id)) {
      const p = this.pending.get(msg.id);
      this.pending.delete(msg.id);
      if (msg.error) p.reject(new Error(msg.error.message || "ACP error"));
      else p.resolve(msg.result);
      return;
    }
    if (msg.method === "session/update") {
      const sid = msg.params?.sessionId;
      const update = msg.params?.update;
      const session = this.sessions.get(sid);
      if (session && update?.sessionUpdate === "agent_message_chunk") {
        const chunk = update.content?.text || "";
        session.text += chunk;
        session.onChunk?.(chunk);
      }
    }
  }

  request(method, params) {
    const id = ++this.nextId;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error(`ACP timeout: ${method}`));
      }, 180000);
      this.pending.set(id, {
        resolve: value => { clearTimeout(timer); resolve(value); },
        reject: error => { clearTimeout(timer); reject(error); }
      });
      this.child.stdin.write(JSON.stringify({ jsonrpc: "2.0", id, method, params }) + "\n");
    });
  }

  async complete(messages, onChunk) {
    await this.ready;
    const created = await this.request("session/new", {
      cwd: ACP_CWD,
      mcpServers: [],
      additionalDirectories: []
    });
    const sid = created.sessionId;
    const state = { text: "", onChunk };
    this.sessions.set(sid, state);
    try {
      await this.request("session/set_config_option", {
        sessionId: sid, configId: "model", value: MODEL
      });
      await this.request("session/set_config_option", {
        sessionId: sid, configId: "mode", value: "plan"
      });
      const prompt = messages.map(m => {
        const role = String(m.role || "user").toUpperCase();
        const content = typeof m.content === "string"
          ? m.content
          : Array.isArray(m.content)
            ? m.content.map(x => x.text || "").join("\n")
            : JSON.stringify(m.content ?? "");
        return `${role}:\n${content}`;
      }).join("\n\n");
      const result = await this.request("session/prompt", {
        sessionId: sid,
        prompt: [{ type: "text", text: prompt }]
      });
      return { text: state.text, usage: result.usage || {}, stopReason: result.stopReason };
    } finally {
      this.sessions.delete(sid);
      this.request("session/delete", { sessionId: sid }).catch(() => {});
    }
  }
}

const acp = new ACP();

function json(res, status, body) {
  res.writeHead(status, { "content-type": "application/json" });
  res.end(JSON.stringify(body));
}
function authorized(req) {
  if (!API_KEY) return true;
  return req.headers.authorization === `Bearer ${API_KEY}`;
}

const server = http.createServer(async (req, res) => {
  if (req.url === "/health" && req.method === "GET") {
    return json(res, 200, { status: "ok", backend: "opencode-acp", model: MODEL });
  }
  if (!authorized(req)) return json(res, 401, { error: { message: "Unauthorized" } });
  if (req.url === "/v1/models" && req.method === "GET") {
    return json(res, 200, { object: "list", data: [{ id: MODEL, object: "model", owned_by: "opencode" }] });
  }
  if (req.url !== "/v1/chat/completions" || req.method !== "POST") {
    return json(res, 404, { error: { message: "Not found" } });
  }

  let body = "";
  for await (const chunk of req) body += chunk;
  let input;
  try { input = JSON.parse(body); }
  catch { return json(res, 400, { error: { message: "Invalid JSON" } }); }
  if (!Array.isArray(input.messages)) {
    return json(res, 400, { error: { message: "messages must be an array" } });
  }

  const id = `chatcmpl-${randomUUID()}`;
  const created = Math.floor(Date.now() / 1000);
  const streaming = input.stream === true;

  if (streaming) {
    res.writeHead(200, {
      "content-type": "text/event-stream",
      "cache-control": "no-cache",
      "connection": "keep-alive"
    });
    const emit = (delta, finish = null) => {
      const packet = {
        id, object: "chat.completion.chunk", created, model: MODEL,
        choices: [{ index: 0, delta, finish_reason: finish }]
      };
      res.write(`data: ${JSON.stringify(packet)}\n\n`);
    };
    try {
      await acp.complete(input.messages, chunk => emit({ content: chunk }));
      emit({}, "stop");
      res.write("data: [DONE]\n\n");
      res.end();
    } catch (e) {
      emit({ content: `\n[ACP error: ${e.message}]` }, "stop");
      res.write("data: [DONE]\n\n");
      res.end();
    }
    return;
  }

  try {
    const result = await acp.complete(input.messages);
    return json(res, 200, {
      id, object: "chat.completion", created, model: MODEL,
      choices: [{
        index: 0,
        message: { role: "assistant", content: result.text },
        finish_reason: "stop"
      }],
      usage: {
        prompt_tokens: result.usage.inputTokens || 0,
        completion_tokens: result.usage.outputTokens || 0,
        total_tokens: result.usage.totalTokens || 0
      }
    });
  } catch (e) {
    return json(res, 502, { error: { message: e.message, type: "acp_error" } });
  }
});

server.listen(PORT, "0.0.0.0", () => {
  console.log(`OpenCode ACP sidecar listening on :${PORT}; model=${MODEL}`);
});
