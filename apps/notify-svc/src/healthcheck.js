// Used by the Docker HEALTHCHECK so the image needs no curl/wget.
const http = require("node:http");

const req = http.get(`http://127.0.0.1:${process.env.PORT || 3000}/health`, { timeout: 2000 }, (res) => {
  process.exit(res.statusCode === 200 ? 0 : 1);
});
req.on("error", () => process.exit(1));
req.on("timeout", () => {
  req.destroy();
  process.exit(1);
});
