import { resolve } from "node:path";
import { PackStore, buildBuffers, buildPack, countTiles, estimateBytes, type Route } from "../src/index.js";

const route: Route = {
  type: "Feature",
  properties: {},
  geometry: { type: "LineString", coordinates: [[76.2262, 11.2745], [76.2650, 11.3140], [76.3300, 11.3600], [76.4100, 11.4300], [76.4900, 11.5000]] },
};
const b = buildBuffers(route);
console.log("core tiles", countTiles(b.core, 11, 14), "mid tiles", countTiles(b.mid, 6, 10), "estimate", (estimateBytes(b) / 1e6).toFixed(2), "MB (incl. 8 MB fixed routing+poi)");
const r = await buildPack(route, { store: new PackStore(resolve("data/packs")), source: process.env.PMTILES_SOURCE!, pmtilesBin: resolve("bin/pmtiles.exe") });
console.log("coverage", r.manifest.coverage.present, "/", r.manifest.coverage.total, r.manifest.coverage.pct.toFixed(2) + "%");
for (const f of r.manifest.files) console.log(f.name, (f.bytes / 1e6).toFixed(2), "MB");
