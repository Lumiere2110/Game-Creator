// node --test tests/web   （HTML・CSS・DOM の読み方のテスト。ブラウザーとの一致は parity.html で見る）
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const { trusted, openPage } = require("./harness.js");
const GC = trusted();
const plain = (value) => JSON.parse(JSON.stringify(value));
const page = (body, head = "") => `<!DOCTYPE html>\n<html lang="ja">\n<head>\n<meta charset="UTF-8">\n<title>題名</title>\n${head}</head>\n<body>\n${body}\n</body>\n</html>\n`;
const names = (html) => plain(GC.parseHtml(html).errors).map((one) => [one.name, one.line]);

test("正しい HTML には誤りを出さない", () => {
  assert.deepEqual(names(page('<h1>a</h1><p>b<br>c<ul><li>1<li>2</ul><img src="a.svg" alt=""><!-- <b> --><textarea><b></textarea><p>x</p>')), []);
  assert.deepEqual(names(page("<table><tr><td>1<td>2<tr><td>3</table><p>1 < 2 &amp; 3</p><dl><dt>a<dd>b<dt>c<dd>d</dl><select><option>a<option>b</select>")), []);
  assert.deepEqual(names("<p>だけ</p>"), []);
  assert.deepEqual(names(""), []);
});

test("HTML の誤りを、行番号つきで見つける", () => {
  assert.deepEqual(names("<!DOCTYPE html>\n<h1>a\n<p>b</p>"), [["HtmlUnclosedTag", 2]]);
  assert.deepEqual(names("<div>\n<b>a<i>b</b></i>\n</div>"), [["HtmlUnclosedTag", 2], ["HtmlMismatchedTag", 2]]);
  assert.deepEqual(names("<p>a</p>\n</div>"), [["HtmlMismatchedTag", 2]]);
  assert.deepEqual(names('<p id="a"></p>\n<p id="a"></p>'), [["HtmlDuplicateId", 2]]);
  assert.deepEqual(names("<p>a</p>\n<br></br>"), [["HtmlMismatchedTag", 2]]);
  assert.deepEqual(names('<p>a</p>\n<a href="x>b</a>'), [["HtmlBadAttribute", 2], ["HtmlUnclosedTag", 2]]);
  assert.deepEqual(names("<p>a</p>\n<!-- b"), [["HtmlUnclosedComment", 2]]);
  assert.deepEqual(names("<title>a\n<p>b</p>"), [["HtmlUnclosedTag", 1]]);
  assert.deepEqual(names("<div\n<p>a</p>"), [["HtmlBadTag", 1], ["HtmlUnclosedTag", 1]]);
});

test("CSS の誤りを、行番号つきで見つける", () => {
  const css = (text) => plain(GC.parseCss(text).errors).map((one) => [one.name, one.line]);
  assert.deepEqual(css("/* a */ h1, .a > b { color: red; background: url(\"a;b.svg\") }\n@media (max-width: 600px) { p { margin: 0 } }\n@keyframes x { from { top: 0 } }"), []);
  assert.deepEqual(css("h1 {\n  color: red\n  margin: 0;\n}"), [["CssMissingSemicolon", 2]]);
  assert.deepEqual(css("h1 {\n  color red;\n}"), [["CssMissingColon", 2]]);
  assert.deepEqual(css("h1 {\n  color: red;\n"), [["CssUnclosedBlock", 1]]);
  assert.deepEqual(css("h1 {\n  color: red;\np {\n  margin: 0;\n}"), [["CssUnclosedBlock", 1]]);
  assert.deepEqual(css("h1 { }\n}"), [["CssExtraBrace", 2]]);
  assert.deepEqual(css("h1 { }\n/* a"), [["CssUnclosedComment", 2]]);
  assert.deepEqual(css("h1 {}\n.a:hoverr { color: red }"), [["CssBadSelector", 2]]);
  assert.deepEqual(css("h1 { color: ; }"), [["CssMissingValue", 1]]);
  assert.deepEqual(css(".a {\n font-family: \"a, b;\n}"), [["CssUnclosedString", 2]]);
});

test("詳細度", () => {
  const of = (text) => plain(GC.parseSelector(text)[0].specificity);
  assert.deepEqual(of("#a .b > c"), [1, 1, 1]);
  assert.deepEqual(of("ul li:first-child a[href]::before"), [0, 2, 4]);
  assert.deepEqual(of(":not(#a, .b)"), [1, 0, 0]);
  assert.deepEqual(of(":where(#a) *"), [0, 0, 0]);
});

test("カスケードと継承と変数", () => {
  const p = openPage({
    "index.html": page('<main><p class="a" id="x">x</p><p class="a b" style="margin-top: 3px">y</p><a href="#x">z</a></main>', '<link rel="stylesheet" href="style.css">\n'),
    "style.css": ":root { --c: #FFF; --d: var(--c); }\nmain { color: navy; }\np { color: red; }\n.a { color: var(--d); padding: 1px 2px; }\np.b { color: #000 }\n.b { color: green !important }\n@media (max-width: 600px) { .a { display: none } }\na:focus-visible { outline: 3px solid gold }\np::before { content: 'a' }",
  });
  assert.deepEqual(p.check(
    { select: "#x", style: { color: "white", "padding-left": "2px", "padding-top": "1px", display: false } },
    { select: ".b", style: { color: "rgb(0,128,0)", "margin-top": "3px" } },
    { select: "a", style: { color: "#000080", outline: false } },
    { select: "a", at: { states: ["focus-visible"] }, style: { "outline-width": "3px", "outline-style": "solid", "outline-color": "gold" } },
    { select: "#x", at: { width: 500 }, style: { display: "none" } },
    { select: "#x", pseudo: "before", style: { content: '"a"' } },
  ), ["", "", "", "", "", ""]);
  assert.deepEqual(p.errors, []);
  assert.match(p.check({ select: "#x", style: { color: "red" } })[0], /color が #FFF です/);
});

test("ページの決まり", () => {
  const good = openPage({ "index.html": page('<header><h1>a</h1></header><main><h2>b</h2><img src="a.svg" alt="絵"><form><label for="n">名前</label><input id="n"><button>送る</button></form><a href="#n">c</a></main><footer>d</footer>', '<meta name="viewport" content="width=device-width, initial-scale=1">\n') });
  const all = [...GC.PAGE_RULES].map((rule) => ({ rule }));
  assert.deepEqual(good.check(...all), all.map(() => ""));
  const bad = openPage({ "index.html": '<html><head></head><body><h3>a</h3><main></main><main></main><img src="a"><input id="q"><a href="#z">x</a><a href="https://example.com">y</a><button></button></body></html>' });
  assert.deepEqual(bad.check(...all).map((one) => one !== ""), all.map(() => true));
});

test("script.js を動かし、操作して確かめる", () => {
  const p = openPage({
    "index.html": page('<button id="b" type="button" aria-pressed="false">明るく</button><form id="f"><label for="n">n</label><input id="n" required><button id="s">足す</button></form><ul id="l"></ul>', '<script src="script.js" defer></script>\n'),
    "script.js": `
const button = document.querySelector("#b");
let on = false;
button.addEventListener("click", () => { on = !on; document.body.classList.toggle("light", on); button.setAttribute("aria-pressed", String(on)); });
document.querySelector("#f").addEventListener("submit", (event) => {
  event.preventDefault();
  const input = document.querySelector("#n");
  const li = document.createElement("li");
  li.textContent = input.value;
  document.querySelector("#l").append(li);
  input.value = "";
  input.focus();
});
console.log("準備", [1, "a"], { a: null });
`,
  });
  assert.deepEqual(p.errors, []);
  p.call("click", "#b");
  assert.deepEqual(p.check({ select: "body", class: ["light"] }, { select: "#b", attr: { "aria-pressed": "true" } }), ["", ""]);
  p.call("click", "#b");
  assert.deepEqual(p.check({ select: "body", class: ["!light"] }), [""]);
  p.call("click", "#s"); // required が空なので submit は起きない
  assert.deepEqual(p.check({ select: "#l li", count: 0 }), [""]);
  p.call("input", ["#n", "<b>太字</b>"]);
  p.call("key", ["#n", "Enter"]);
  assert.deepEqual(p.check({ select: "#l li", count: 1, text: "<b>太字</b>" }, { select: "#n", value: "", focused: true }, { select: "#l b", count: 0 }), ["", "", ""]);
  assert.deepEqual(p.logs, ["準備 [1, 'a'] {a: null}"]);
});

test("defer がないと、まだ読まれていない要素は見つからない", () => {
  const script = { "script.js": "console.log(document.body === null, document.querySelector('p') === null);" };
  assert.deepEqual((() => { const p = openPage({ "index.html": page("<p>a</p>", '<script src="script.js"></script>\n'), ...script }); p.take(); return p.logs; })(), ["true true"]);
  assert.deepEqual((() => { const p = openPage({ "index.html": page('<p>a</p><script src="script.js"></script><p id="after">b</p>'), "script.js": "console.log(document.querySelectorAll('p').length); addEventListener('load', () => console.log(document.querySelectorAll('p').length));" }); p.take(); return p.logs; })(), ["1", "2"]);
});

test("使えない書き方を知らせる", () => {
  const kinds = (html) => openPage({ "index.html": html }).prepared.errors.map((one) => one.name);
  assert.deepEqual(kinds(page('<button onclick="a()">x</button>')), ["InlineScript"]);
  assert.deepEqual(kinds(page("<script>alert(1)</script>")), ["InlineScript"]);
  assert.deepEqual(kinds(page('<img src="https://example.com/a.png" alt="">')), ["ExternalResource"]);
  assert.deepEqual(kinds(page("", '<link rel="stylesheet" href="styel.css">\n')), ["MissingFile"]);
});

test("関数の値の受け渡し", () => {
  const { context, LIBS } = require("./harness.js");
  const call = require("node:vm").runInContext("GC", context([...LIBS, "player.js"])).callFunction;
  const vm = require("node:vm");
  void vm;
  const run = (fn, ...args) => JSON.parse(call(fn, JSON.stringify(args)));
  assert.deepEqual(run(() => undefined), { value: { $: "undefined" }, changed: false });
  assert.deepEqual(run(() => NaN).value, { $: "NaN" });
  assert.equal(run((list) => { list.push(1); return 1; }, []).changed, true);
});
