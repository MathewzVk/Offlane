import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { PackStore, RegionCatalog, buildRegionPack } from "../src/index.js";

const [, , regionId = "malappuram"] = process.argv;
const catalog = new RegionCatalog(JSON.parse(readFileSync("data/regions.geojson", "utf8")).features, "osm-2026-10-single");
const store = new PackStore(resolve("data/packs"));
const t0 = Date.now();
const r = await buildRegionPack(regionId, catalog, {
  store,
  source: process.env.PMTILES_SOURCE!,
  pmtilesBin: resolve("bin/pmtiles.exe"),
});
console.log(`${regionId}: cached=${r.cached} in ${((Date.now() - t0) / 1000).toFixed(1)}s`);
console.log(`coverage ${r.manifest.coverage.present}/${r.manifest.coverage.total} (${r.manifest.coverage.pct.toFixed(2)}%)`);
for (const f of r.manifest.files) console.log(f.name.padEnd(16), (f.bytes / 1e6).toFixed(2), "MB");
console.log("total", (r.manifest.totalBytes / 1e6).toFixed(2), "MB");
