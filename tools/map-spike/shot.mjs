import puppeteer from "puppeteer-core";

const [, , name, z, lng, lat] = process.argv;
const browser = await puppeteer.launch({
  executablePath: "C:/Program Files/Google/Chrome/Application/chrome.exe",
  headless: true,
  args: ["--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist", "--no-sandbox"],
});
const page = await browser.newPage();
await page.setViewport({ width: 900, height: 700 });
const logs = [];
page.on("console", (m) => logs.push(m.text()));
page.on("pageerror", (e) => logs.push("PAGEERROR " + e.message));
const external = [];
page.on("request", (r) => {
  if (!r.url().startsWith("http://127.0.0.1:8099") && !r.url().startsWith("data:") && !r.url().startsWith("blob:")) external.push(r.url());
});
await page.goto(`http://127.0.0.1:8099/check.html?z=${z}&lng=${lng}&lat=${lat}`);
await page.waitForFunction(() => document.title === "idle", { timeout: 60000 }).catch(() => logs.push("TIMEOUT waiting for idle"));
await new Promise((r) => setTimeout(r, 1500));
await page.screenshot({ path: `out/shot-${name}.png` });
console.log(JSON.stringify({ name, logs: logs.slice(0, 12), external }, null, 1));
await browser.close();
