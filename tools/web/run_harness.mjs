// ブラウザ版ランナーで、record_cases.py が記録した呼び出しをすべて動かす（CI 用）。
//
//   node tools/web/run_harness.mjs <ページの URL> <web_cases.json> <web_results.json>
//
// Playwright の Chromium でページを開き、1件ずつ順番に動かす（時間の制限が混雑で誤って切れないよう、同時には動かさない）。
import { readFileSync, writeFileSync } from "node:fs";
import { chromium } from "playwright";

const [url, casesPath, outPath] = process.argv.slice(2);
const { cases } = JSON.parse(readFileSync(casesPath, "utf-8"));

const browser = await chromium.launch();
const page = await browser.newPage();
page.on("console", (msg) => { if (msg.type() === "error") console.log("[ページ]", msg.text()); });
page.on("pageerror", (err) => console.log("[ページのエラー]", err.message));
await page.goto(url);
const info = await page.evaluate(() => window.gcReady);
console.log("ブラウザ版の Python:", info);

const results = [];
const started = Date.now();
for (const c of cases) {
  const t0 = Date.now();
  let actual = null;
  let failure = null;
  try {
    actual = JSON.parse(await page.evaluate(([kind, args]) => window.gcRunCase(kind, args), [c.kind, JSON.stringify(c.args)]));
  } catch (err) {
    failure = String(err.message || err);
  }
  results.push({ id: c.id, actual, failure, ms: Date.now() - t0 });
  if (results.length % 25 === 0) console.log(`${results.length} / ${cases.length} 件（${Math.round((Date.now() - started) / 1000)} 秒）`);
}
writeFileSync(outPath, JSON.stringify({ info: JSON.parse(info), results }), "utf-8");
console.log(`${results.length} 件を動かしました（${Math.round((Date.now() - started) / 1000)} 秒）`);
await browser.close();
