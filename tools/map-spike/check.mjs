import * as maplibregl from "/lib/maplibre-gl/dist/maplibre-gl.mjs";

const q = new URLSearchParams(location.search);
const protocol = new pmtiles.Protocol();
maplibregl.addProtocol("pmtiles", protocol.tile);
const style = await (await fetch("/out/style.json")).json();
const map = new maplibregl.Map({
  container: "map",
  style,
  attributionControl: false,
  fadeDuration: 0,
  center: [Number(q.get("lng") ?? 76.22), Number(q.get("lat") ?? 11.27)],
  zoom: Number(q.get("z") ?? 12),
});
map.on("error", (e) => console.log("MAPERR " + (e.error && e.error.message)));
map.on("idle", () => {
  document.title = "idle";
  console.log("IDLE z=" + map.getZoom());
});
