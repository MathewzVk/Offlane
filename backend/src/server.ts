import { S3Client } from "@aws-sdk/client-s3";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { buildApi } from "./api.js";
import { CellCatalog } from "./cells.js";
import { RegionCatalog } from "./regions.js";
import { ValhallaClient } from "./routing.js";
import { S3Storage } from "./storage.js";
import { valhallaSlice } from "./valhalla-slice.js";
import { PackStore } from "./store.js";

const env = (k: string) => {
  const v = process.env[k];
  if (!v) throw new Error(`${k} is required`);
  return v;
};

const source = process.env.PMTILES_SOURCE;
if (!source) throw new Error("PMTILES_SOURCE must point to the source .pmtiles archive (or URL)");

const regionsFile = process.env.REGIONS_FILE;
const districts = regionsFile ? new RegionCatalog(JSON.parse(readFileSync(regionsFile, "utf8")).features) : undefined;
const catalog = new CellCatalog({ label: (lng, lat) => districts?.regionForPoint(lng, lat)?.name, version: process.env.CELLS_VERSION });

const store = process.env.R2_BUCKET
  ? new PackStore(
      new S3Storage({
        client: new S3Client({
          region: "auto",
          endpoint: process.env.S3_ENDPOINT ?? `https://${env("R2_ACCOUNT_ID")}.r2.cloudflarestorage.com`,
          credentials: { accessKeyId: env("R2_ACCESS_KEY_ID"), secretAccessKey: env("R2_SECRET_ACCESS_KEY") },
          forcePathStyle: Boolean(process.env.S3_ENDPOINT),
        }),
        bucket: env("R2_BUCKET"),
        publicBaseUrl: env("R2_PUBLIC_BASE_URL"),
      }),
    )
  : new PackStore(resolve(process.env.PACK_ROOT ?? "./packs"));

const routing = process.env.VALHALLA_URL ? new ValhallaClient(process.env.VALHALLA_URL) : undefined;
const routingSlice = process.env.VALHALLA_TILES_DIR && process.env.INCLUDE_ROUTING_SLICE === "1" ? valhallaSlice(process.env.VALHALLA_TILES_DIR) : undefined;

const { app } = buildApi(undefined, undefined, { store, source, pmtilesBin: process.env.PMTILES_BIN, routingSlice }, catalog, routing);

await app.listen({ port: Number(process.env.PORT ?? 3000), host: process.env.HOST ?? "127.0.0.1" });
