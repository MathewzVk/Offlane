import { DatabaseSync } from "node:sqlite";
import { booleanPointInPolygon, point } from "@turf/turf";
import type { Region } from "./types.js";

export const POI_CATEGORIES = ["fuel", "food", "medical", "atm", "mechanic"] as const;
export type PoiCategory = (typeof POI_CATEGORIES)[number];

export interface Poi {
  id: string;
  name: string;
  category: string;
  lng: number;
  lat: number;
}

export function buildPoiDb(path: string, pois: Poi[], corridor: Region): number {
  const db = new DatabaseSync(path);
  db.exec(`
    CREATE TABLE poi (id TEXT PRIMARY KEY, name TEXT NOT NULL, category TEXT NOT NULL, lng REAL NOT NULL, lat REAL NOT NULL);
    CREATE INDEX poi_cat ON poi(category);
    CREATE VIRTUAL TABLE poi_fts USING fts5(name, category, content='poi', content_rowid='rowid');
  `);
  const ins = db.prepare("INSERT OR IGNORE INTO poi VALUES (?,?,?,?,?)");
  let n = 0;
  db.exec("BEGIN");
  for (const p of pois) {
    if (!(POI_CATEGORIES as readonly string[]).includes(p.category)) continue;
    if (!booleanPointInPolygon(point([p.lng, p.lat]), corridor)) continue;
    n += Number(ins.run(p.id, p.name, p.category, p.lng, p.lat).changes);
  }
  db.exec("INSERT INTO poi_fts(rowid, name, category) SELECT rowid, name, category FROM poi");
  db.exec("COMMIT");
  db.close();
  return n;
}
