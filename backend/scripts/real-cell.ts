import { resolve } from "node:path";
import { CellCatalog, PackStore, buildPack, buildRegionPack, type Route } from "../src/index.js";

const [, , lng = "11.575", lat = "48.137", mode = "cell"] = process.argv;
const cats = new CellCatalog();
const store = new PackStore(resolve("data/packs"));
const deps = { store, source: process.env.PMTILES_SOURCE!, pmtilesBin: resolve("bin/pmtiles.exe") };
const t0 = Date.now();
const cell = cats.regionForPoint(Number(lng), Number(lat));
console.log("cell", cell.id, cell.name, cats.areaKm2(cell.id).toFixed(0), "km2");
const r =
  mode === "route"
    ? await buildPack({ type: "Feature", properties: {}, geometry: { type: "LineString", coordinates: [[11.575, 48.137], [11.33, 47.9], [11.1, 47.49]] } } as Route, deps)
    : await buildRegionPack(cell.id, cats, deps);
console.log(`${mode}: cached=${r.cached} in ${((Date.now() - t0) / 1000).toFixed(1)}s`);
console.log(`coverage ${r.manifest.coverage.present}/${r.manifest.coverage.total} (${r.manifest.coverage.pct.toFixed(2)}%)`);
for (const f of r.manifest.files) console.log(f.name.padEnd(14), (f.bytes / 1e6).toFixed(2), "MB");
console.log("bounds", r.manifest.bounds?.map((n) => n.toFixed(2)).join(", "));
