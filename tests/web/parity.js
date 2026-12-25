// 同じページとコードを、ブラウザーの iframe と runners/web/js の DOM の両方で動かして比べる。
"use strict";

// 木を比べやすい形にする（<head> と <body> の間の改行など、見た目に関係しない空白は数えない）。
function shape(node) {
  if (node.nodeType === 3) return node.textContent;
  const attrs = Array.from(node.getAttributeNames()).sort().map((name) => `${name}=${node.getAttribute(name)}`);
  const inside = ["HTML", "HEAD"].includes(node.tagName);
  const children = Array.from(node.childNodes).filter((one) => one.nodeType === 1 || (one.nodeType === 3 && !inside)).map(shape);
  if (node.tagName === "BODY" && typeof children.at(-1) === "string") children.push(children.pop().trimEnd());
  if (node.tagName === "BODY" && typeof children[0] === "string") children.unshift(children.shift().trimStart());
  return [node.localName, attrs, children.filter((one) => one !== "")];
}
const text = (values) => values.map((one) => (typeof one === "string" ? one : typeof one === "number" || typeof one === "boolean" || one === null || one === undefined ? String(one) : JSON.stringify(one))).join(" ");

const ARGS = ["window", "document", "console", "setTimeout", "addEventListener", "Event", "KeyboardEvent", "NodeList"];
function perform(document, script, scope, actions) {
  const logs = [];
  scope.console = { log: (...values) => logs.push(text(values)) };
  const guard = (fn) => {
    try {
      fn();
    } catch (error) {
      logs.push(`例外 ${error.name}`);
    }
  };
  guard(() => new scope.Function(...ARGS, script)(...ARGS.map((name) => scope[name])));
  for (const selector of actions ?? []) guard(() => document.querySelector(selector).click());
  return logs;
}

async function inBrowser(one) {
  const frame = document.createElement("iframe");
  frame.width = one.width ?? 1280;
  frame.srcdoc = one.html.replace("</head>", `<style>${one.css ?? ""}</style></head>`);
  document.body.append(frame);
  await new Promise((resolve) => frame.addEventListener("load", resolve, { once: true }));
  const win = frame.contentWindow;
  const scope = { window: win, document: win.document, Function: win.Function, setTimeout: win.setTimeout.bind(win), addEventListener: win.addEventListener.bind(win), Event: win.Event, KeyboardEvent: win.KeyboardEvent, NodeList: win.NodeList };
  win.addEventListener("submit", (event) => event.preventDefault());
  const logs = perform(win.document, one.js ?? "", scope, one.clicks);
  const styles = (one.styles ?? []).map(([selector, prop]) => win.getComputedStyle(win.document.querySelector(selector)).getPropertyValue(prop));
  const out = { tree: shape(win.document.documentElement), logs, styles };
  frame.remove();
  return out;
}

function inGame(one) {
  const html = one.html.replace("</head>", `<style>${one.css ?? ""}</style></head>`);
  const errors = [];
  const global = {};
  const parsed = GC.parseHtml(html);
  const page = GC.createWindow(parsed.doc, { global, log() {}, readyState: () => "complete", reportError: (error) => errors.push(error), onNavigate() {} });
  const scope = { ...page.globals, window: global, Function, addEventListener: global.addEventListener };
  const logs = perform(page.document, one.js ?? "", scope, one.clicks);
  const rules = GC.parseCss(one.css ?? "").rules;
  const view = { width: one.width ?? 1280, height: 150, reducedMotion: false, colorScheme: "light", states: [] };
  const styles = (one.styles ?? []).map(([selector, prop]) => GC.styleOf(page.document.querySelector(selector), prop, rules, view));
  return { tree: shape(page.document.documentElement), logs: logs.concat(errors.map((error) => `処理の例外 ${error.name}`)), styles, problems: parsed.errors.map((error) => error.name) };
}

(async () => {
  const lines = [];
  let failed = 0;
  for (const one of PARITY_CASES) {
    const real = await inBrowser(one);
    const mine = inGame(one);
    const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
    const styles = real.styles.every((value, i) => mine.styles[i] !== null && GC.normalizeCss(value) === GC.normalizeCss(mine.styles[i]));
    if (same(real.tree, mine.tree) && same(real.logs, mine.logs) && styles && !mine.problems.length) continue;
    failed++;
    lines.push(`NG ${one.name}`);
    for (const key of ["tree", "logs", "styles"]) if (!same(real[key], mine[key])) lines.push(`  ${key}\n    ブラウザー ${JSON.stringify(real[key])}\n    ゲーム     ${JSON.stringify(mine[key])}`);
    if (mine.problems.length) lines.push(`  正しい HTML に誤りを出した：${mine.problems.join(", ")}`);
  }
  lines.push(`PARITY ${PARITY_CASES.length} 件中 ${failed} 件が違う`);
  document.querySelector("#result").textContent = lines.join("\n");
})();
