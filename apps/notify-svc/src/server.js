const { createApp, log } = require("./app");

const port = Number(process.env.PORT || 3000);
const server = createApp();

server.listen(port, () => log("info", "notify-svc listening", { port }));

// Graceful shutdown: stop accepting new connections, let in-flight requests finish.
function shutdown(signal) {
  log("info", "shutting down", { signal });
  server.close(() => process.exit(0));
  server.closeIdleConnections();
  setTimeout(() => process.exit(1), 10000).unref();
}

process.on("SIGTERM", () => shutdown("SIGTERM"));
process.on("SIGINT", () => shutdown("SIGINT"));
