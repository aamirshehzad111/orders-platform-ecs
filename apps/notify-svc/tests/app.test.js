const { test, before, after } = require("node:test");
const assert = require("node:assert");
const { createApp } = require("../src/app");

let server;
let baseUrl;
const logs = [];
const originalWrite = process.stdout.write.bind(process.stdout);

before(async () => {
  process.stdout.write = (chunk, ...args) => {
    if (String(chunk).includes('"service":"notify-svc"')) logs.push(JSON.parse(chunk));
    return originalWrite(chunk, ...args);
  };
  server = createApp();
  await new Promise((resolve) => server.listen(0, resolve));
  baseUrl = `http://127.0.0.1:${server.address().port}`;
});

after(() => {
  process.stdout.write = originalWrite;
  server.close();
});

test("GET /health returns ok", async () => {
  const res = await fetch(`${baseUrl}/health`);
  assert.strictEqual(res.status, 200);
  assert.deepStrictEqual(await res.json(), { status: "ok", service: "notify-svc" });
});

test("GET /notify is served (ALB route)", async () => {
  const res = await fetch(`${baseUrl}/notify`);
  assert.strictEqual(res.status, 200);
  assert.strictEqual((await res.json()).service, "notify-svc");
});

test("POST /notify accepts JSON", async () => {
  const res = await fetch(`${baseUrl}/notify`, { method: "POST", body: JSON.stringify({ channel: "email" }) });
  assert.strictEqual(res.status, 202);
});

test("POST /notify rejects invalid JSON", async () => {
  const res = await fetch(`${baseUrl}/notify`, { method: "POST", body: "not-json" });
  assert.strictEqual(res.status, 400);
});

test("unknown path returns 404", async () => {
  const res = await fetch(`${baseUrl}/unknown`);
  assert.strictEqual(res.status, 404);
});

test("every request is logged", async () => {
  logs.length = 0;
  await fetch(`${baseUrl}/notify?x=1`);
  await new Promise((r) => setTimeout(r, 20));
  const entry = logs.find((l) => l.message === "request received");
  assert.ok(entry, "expected a request log entry");
  assert.strictEqual(entry.method, "GET");
  assert.strictEqual(entry.path, "/notify");
  assert.strictEqual(entry.status, 200);
});

test("POST /notify rejects bodies over 10 KB", async () => {
  const res = await fetch(`${baseUrl}/notify`, { method: "POST", body: "x".repeat(11 * 1024) });
  assert.strictEqual(res.status, 413);
});
