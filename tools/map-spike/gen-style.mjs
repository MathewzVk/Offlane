import { layers, namedFlavor } from "@protomaps/basemaps";
import { writeFileSync, mkdirSync } from "node:fs";

const flavor = process.argv[2] ?? "light";
const ls = layers("protomaps", namedFlavor(flavor), { lang: "en" });
mkdirSync("out", { recursive: true });
writeFileSync(`out/layers-${flavor}.json`, JSON.stringify(ls));
const fonts = new Set();
const walk = (v) => {
  if (Array.isArray(v)) v.forEach(walk);
  else if (v && typeof v === "object") Object.values(v).forEach(walk);
};
for (const l of ls) {
  const f = l.layout?.["text-font"];
  if (Array.isArray(f)) f.forEach((x) => (Array.isArray(x) ? x.forEach((y) => typeof y === "string" && fonts.add(y)) : typeof x === "string" && fonts.add(x)));
}
console.log("layers", ls.length, "bytes", JSON.stringify(ls).length);
console.log("fonts", [...fonts]);
const text = JSON.stringify(ls);
console.log("text-font raw samples", [...new Set([...text.matchAll(/"text-font":(\[[^\]]*\]|\[\[.*?\]\])/g)].map((m) => m[1]))].slice(0, 6));
console.log("sources", [...new Set(ls.map((l) => l.source))]);
console.log("source-layers", [...new Set(ls.map((l) => l["source-layer"]).filter(Boolean))]);
