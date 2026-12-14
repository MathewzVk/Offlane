import { open } from "node:fs/promises";
import { PMTiles, type RangeResponse, type Source } from "pmtiles";
import type { TileId } from "./types.js";

export interface TileCheck {
  has(t: TileId): Promise<boolean>;
  close(): Promise<void>;
}

export type TileCheckFactory = (path: string) => Promise<TileCheck>;

export const openPmtilesCheck: TileCheckFactory = async (path) => {
  const fh = await open(path, "r");
  const source: Source = {
    getKey: () => path,
    getBytes: async (offset, length): Promise<RangeResponse> => {
      const buf = Buffer.alloc(length);
      const { bytesRead } = await fh.read(buf, 0, length, offset);
      return { data: buf.buffer.slice(buf.byteOffset, buf.byteOffset + bytesRead) as ArrayBuffer };
    },
  };
  const archive = new PMTiles(source);
  return {
    has: async (t) => (await archive.getZxy(t.z, t.x, t.y)) !== undefined,
    close: () => fh.close(),
  };
};
