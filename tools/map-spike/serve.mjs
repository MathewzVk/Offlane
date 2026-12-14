import { createServer } from "node:http";
import { createReadStream, statSync, existsSync } from "node:fs";
import { extname, join, normalize, resolve } from "node:path";

const root = resolve("../..");
const maps = {
  "/pack/": join(root, "backend/data/packs/"),
  "/assets/": join(root, "mobile/assets/map/"),
  "/lib/": resolve("node_modules/"),
  "/": resolve("."),
};
const types = { ".html": "text/html", ".js": "text/javascript", ".mjs": "text/javascript", ".css": "text/css", ".json": "application/json", ".png": "image/png", ".pbf": "application/x-protobuf" };
const log = [];

createServer((req, res) => {
  const url = decodeURIComponent(new URL(req.url, "http://x").pathname);
  if (url === "/__log") return res.end(JSON.stringify(log));
  const prefix = Object.keys(maps).filter((p) => url.startsWith(p)).sort((a, b) => b.length - a.length)[0];
  const file = normalize(join(maps[prefix], url.slice(prefix.length)));
  if (!file.startsWith(maps[prefix]) || !existsSync(file) || !statSync(file).isFile()) {
    log.push({ url, status: 404 });
    res.statusCode = 404;
    return res.end();
  }
  const size = statSync(file).size;
  const range = /bytes=(\d+)-(\d*)/.exec(req.headers.range ?? "");
  res.setHeader("content-security-policy", "default-src 'self'; script-src 'self' 'unsafe-eval' blob:; worker-src 'self' blob:; img-src 'self' data: blob:; style-src 'self' 'unsafe-inline'; connect-src 'self'");
  res.setHeader("content-type", types[extname(file)] ?? "application/octet-stream");
  res.setHeader("accept-ranges", "bytes");
  if (range) {
    const start = Number(range[1]);
    const end = range[2] ? Math.min(Number(range[2]), size - 1) : size - 1;
    res.statusCode = 206;
    res.setHeader("content-range", `bytes ${start}-${end}/${size}`);
    res.setHeader("content-length", end - start + 1);
    log.push({ url, status: 206 });
    return createReadStream(file, { start, end }).pipe(res);
  }
  res.setHeader("content-length", size);
  log.push({ url, status: 200 });
  createReadStream(file).pipe(res);
}).listen(8099, "127.0.0.1", () => console.log("serving on http://127.0.0.1:8099"));
