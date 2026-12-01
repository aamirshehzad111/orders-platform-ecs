// Notification service built on Node's built-in http module (zero runtime dependencies).
const http = require("node:http");

const SERVICE = "notify-svc";

function log(level, message, fields = {}) {
  // Structured JSON logs -> stdout -> ECS awslogs driver -> CloudWatch Logs.
  process.stdout.write(
    JSON.stringify({ timestamp: new Date().toISOString(), level, service: SERVICE, message, ...fields }) + "\n",
  );
}

function sendJson(res, status, body) {
  res.writeHead(status, { "Content-Type": "application/json" });
  res.end(JSON.stringify(body));
}

function readBody(req, limit = 10 * 1024) {
  return new Promise((resolve, reject) => {
    let data = "";
    req.on("data", (chunk) => {
      data += chunk;
      if (data.length > limit) {
        reject(new Error("payload too large"));
        req.pause();
      }
    });
    req.on("end", () => resolve(data));
    req.on("error", reject);
  });
}

function createApp() {
  return http.createServer(async (req, res) => {
    const start = Date.now();
    const path = new URL(req.url, "http://localhost").pathname;

    // Requirement: log a message for every incoming request.
    // Only method/path/status/duration are logged - never headers or bodies (may contain secrets/PII).
    res.on("finish", () => {
      log("info", "request received", {
        method: req.method,
        path,
        status: res.statusCode,
        duration_ms: Date.now() - start,
      });
    });

    if (req.method === "GET" && (path === "/health" || path === "/notify/health")) {
      return sendJson(res, 200, { status: "ok", service: SERVICE });
    }

    // The ALB forwards /notify and /notify/* to this service without rewriting the path.
    if (path === "/notify" || path.startsWith("/notify/")) {
      if (req.method === "GET") {
        return sendJson(res, 200, { service: SERVICE, message: "notification service is running" });
      }
      if (req.method === "POST") {
        try {
          const raw = await readBody(req);
          const payload = raw ? JSON.parse(raw) : {};
          log("info", "notification queued", { channel: payload.channel || "default" });
          return sendJson(res, 202, { status: "queued" });
        } catch (err) {
          if (err.message === "payload too large") return sendJson(res, 413, { error: "payload too large" });
          return sendJson(res, 400, { error: "invalid JSON body" });
        }
      }
      return sendJson(res, 405, { error: "method not allowed" });
    }

    return sendJson(res, 404, { error: "not found" });
  });
}

module.exports = { createApp, log };
