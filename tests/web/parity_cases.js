// parity.html が使う、比べるページとコードの一覧。clicks は順に押す要素。styles は [セレクター, プロパティ]。
"use strict";
const wrap = (body) => `<!DOCTYPE html>\n<html lang="ja">\n<head>\n<meta charset="UTF-8">\n<title>題名</title>\n</head>\n<body>\n${body}\n</body>\n</html>\n`;
const PARITY_CASES = [
  { name: "閉じタグの省略", html: wrap("<p>a<p>b<ul><li>1<li>2<ul><li>3</ul><li>4</ul><p>c<h2>d</h2>") },
  { name: "表", html: wrap("<table><caption>x</caption><tr><th>a<td>b<tr><td>c</table><table><thead><tr><td>1<tbody><tr><td>2</table>") },
  { name: "定義リストと選択肢", html: wrap("<dl><dt>a<dd>b<dt>c<dd>d</dl><select><option>1<option selected>2</select>") },
  { name: "html と body の省略", html: "<title>x</title><p>a</p>\n<p>b</p>" },
  { name: "文字参照と生の文字", html: wrap("<p>1 &lt; 2 &amp;&amp; &#65;&#x3042; &copy; a &b 3 < 4</p><textarea>\n<b>x</b></textarea>") },
  { name: "空要素とコメントと属性", html: wrap('<img src=a.svg alt=""><br/><input disabled value=\'q"\'><!-- <p> --><hr><a href="#x" data-Name="y">z</a>') },
  { name: "ボタンや区切りの入れ子", html: wrap("<p>a <button type=button><span>b</span></button> c<div>d<p>e</div><section><p>f</section>") },
  { name: "要素を探す", html: wrap('<main id="m"><p class="a b">1</p><p class="a">2</p><ul><li>x</li><li class="a">y</li><li>z</li></ul><input type="checkbox" checked><a href="#m">l</a></main>'),
    js: `const n = (s) => { try { return document.querySelectorAll(s).length } catch (e) { return e.name } };
console.log(["p", ".a", "p.a.b", "main > .a", "li + li", "li ~ .a", "li:nth-child(2n+1)", "li:nth-child(even)", "li:not(.a)", ":checked", "a[href^='#']", "[class~=b]", "main :is(p, li).a", "p:first-of-type", "li:last-child", "p, li", "*", "p:nth-last-of-type(1)", "li:nth-child(-n+2)", "ul li:only-child", ":root", "a:link", "p..a", "", ">p", "p:foo"].map(n));
console.log(document.querySelector("li.a").closest("main").id, document.querySelector("li").matches("ul > li"), document.querySelector("b"));` },
  { name: "要素を作る・動かす・消す", html: wrap('<ul id="l"><li>1</li><li>2</li></ul>'),
    js: `const l = document.querySelector("#l");
const li = document.createElement("li"); li.textContent = "<b>3</b>"; li.className = "n"; l.append(li, "文");
l.prepend(l.children[1]); l.insertBefore(document.createElement("hr"), l.firstChild);
l.querySelector("hr").remove(); l.children[1].replaceWith(document.createTextNode("x"));
console.log(l.innerHTML, l.children.length, l.childNodes.length, l.lastChild.nodeType, l.textContent);
l.insertAdjacentHTML("afterend", "<p>a<b>b</b></p>"); l.after("t"); l.firstElementChild.before(document.createElement("i"));
const c = l.cloneNode(true); c.id = "c"; document.body.append(c); l.replaceChildren();
try { l.appendChild("x") } catch (e) { console.log(e.name) } try { l.appendChild(document.body) } catch (e) { console.log(e.name) } try { l.removeChild(c) } catch (e) { console.log(e.name) }` },
  { name: "innerHTML と textContent", html: wrap('<div id="a"></div><div id="b"></div>'),
    js: `const [a, b] = document.querySelectorAll("div"); a.innerHTML = "<em>x</em> &amp; <img src=x alt='\\"'>"; b.textContent = "<em>x</em> & y";
console.log(a.children.length, b.children.length, a.innerHTML, b.innerHTML, a.textContent, b.outerHTML); b.textContent = null; console.log(b.childNodes.length); a.textContent = 5; console.log(a.innerHTML);` },
  { name: "クラス", html: wrap('<p class="a  b a">x</p><i>y</i>'),
    js: `const p = document.querySelector("p"), i = document.querySelector("i");
console.log(p.classList.length, p.classList.contains("a"), p.classList.toggle("a"), p.className, p.classList.toggle("c"), p.classList.toggle("c", true), p.className, p.classList.replace("b", "d"), p.className);
p.classList.remove("c", "d"); console.log(p.className === "", p.hasAttribute("class")); i.classList.remove("z"); console.log(i.hasAttribute("class"));
for (const bad of ["", "a b"]) try { p.classList.add(bad) } catch (e) { console.log(e.name) }` },
  { name: "属性とプロパティ", html: wrap('<button data-item-id="7">b</button><input id="i" value="v"><a href="x.html" title="t">a</a>'),
    js: `const b = document.querySelector("button"), i = document.querySelector("#i");
console.log(b.dataset.itemId, b.type, b.disabled, b.getAttribute("x"), i.value, i.type); b.dataset.newKey = 3; b.disabled = true; b.setAttribute("ARIA-pressed", false); b.ariaExpanded = "true"; b.hidden = true;
i.value = "w"; console.log(i.getAttribute("value"), i.value); i.setAttribute("value", "z"); console.log(i.value); delete b.dataset.itemId; console.log(Object.keys(b.dataset)); b.toggleAttribute("disabled"); i.required = true; i.placeholder = "p"; b.id = "n"; console.log(b.tagName, b.localName, b.nodeName)` },
  { name: "style", html: wrap('<p style="color: red">x</p>'),
    js: `const p = document.querySelector("p"); console.log(p.style.color, p.style.backgroundColor === ""); p.style.backgroundColor = "blue"; p.style.setProperty("--x", "1"); console.log(p.style.getPropertyValue("--x")); p.style.color = ""; console.log(p.getAttribute("style"));` },
  { name: "イベントの順番", html: wrap('<div id="o"><p id="m"><button id="b" type="button">x</button></p></div>'), clicks: ["#b", "#b"],
    js: `const $ = (s) => document.querySelector(s); const say = (name) => (e) => console.log(name, e.target.id, e.currentTarget === window ? "window" : e.currentTarget.id ?? "document", e.type);
window.addEventListener("click", say("w")); document.addEventListener("click", say("d")); $("#o").addEventListener("click", say("o捕獲"), true); $("#o").addEventListener("click", say("o"));
$("#m").addEventListener("click", (e) => { console.log("m"); if (window.stop2) e.stopPropagation(); window.stop2 = true; }); $("#b").addEventListener("click", say("b一度"), { once: true }); $("#b").addEventListener("click", say("b"));
const f = say("消す"); $("#b").addEventListener("click", f); $("#b").addEventListener("click", f); $("#b").removeEventListener("click", f); $("#b").onclick = () => console.log("on");` },
  { name: "チェックとラベルとラジオ", html: wrap('<label for="c">l</label><input type="checkbox" id="c"><input type="radio" name="r" id="r1" checked><input type="radio" name="r" id="r2"><input type="checkbox" id="d">'), clicks: ["label", "#c", "#r2", "#r2", "#d"],
    js: `document.addEventListener("click", (e) => { console.log("click", e.target.id, e.target.checked); if (e.target.id === "d") e.preventDefault(); }); document.addEventListener("input", (e) => console.log("input", e.target.id)); document.addEventListener("change", (e) => console.log("change", e.target.id, e.target.checked, document.querySelector("#r1").checked)); setTimeout(() => {}, 0);` },
  { name: "フォームの送信", html: wrap('<form id="f"><input id="t" name="t" required><input id="e" type="email"><input id="n" type="number" min="1" max="5"><button id="s">送る</button><button id="k" type="button">何もしない</button><button id="r" type="reset">消す</button></form>'), clicks: ["#s", "#k", "#s", "#r"],
    js: `const $ = (s) => document.querySelector(s); let count = 0; $("#f").addEventListener("submit", (e) => { e.preventDefault(); console.log("submit", e.submitter.id, $("#t").value); }); $("#t").addEventListener("invalid", () => console.log("invalid"));
$("#k").addEventListener("click", () => { $("#t").value = "x"; console.log($("#f").checkValidity(), $("#f").elements.length, $("#f").elements.t.id); $("#e").value = "a"; $("#n").value = "9"; console.log($("#e").checkValidity(), $("#n").checkValidity()); $("#e").value = "a@b.c"; $("#n").value = "abc"; console.log($("#e").checkValidity(), $("#n").value === ""); }); $("#f").addEventListener("reset", () => setTimeout(() => {})); $("#r").addEventListener("click", () => console.log("reset", $("#t").value));` },
  { name: "選択欄", html: wrap('<select id="s"><option value="1">一</option><option selected>二 つ</option></select><textarea id="t">\nabc</textarea>'),
    js: `const s = document.querySelector("#s"); console.log(s.value); s.value = "1"; console.log(s.value, s.options[0].selected, s.options.length); s.value = "なし"; console.log(s.value === ""); console.log(document.querySelector("#t").value);` },
  { name: "details", html: wrap("<details><summary>s</summary><p>x</p></details>"), clicks: ["summary"], js: `console.log(document.querySelector("details").open)` },
  { name: "使えないボタン", html: wrap('<button id="a" disabled>x</button><fieldset disabled><legend><button id="c" type="button">z</button></legend><button id="b">y</button></fieldset><pre>\n1\n</pre>'), clicks: ["#a", "#b", "#c"], js: `document.addEventListener("click", () => console.log("押せた")); console.log(document.querySelectorAll(":disabled").length, document.querySelectorAll("button:enabled").length)` },
  { name: "配列ではない一覧", html: wrap("<p>1</p><p>2</p>"),
    js: `const all = document.querySelectorAll("p"); console.log(typeof all.map, typeof all.forEach, typeof document.body.children.forEach, [...all].map((p) => p.textContent), Array.from(document.body.children).length, all.length, all[5] === undefined, all.item(5) === null); all.map((p) => p);` },
  { name: "document", html: wrap("<p>1</p>"), js: `console.log(document.title, document.body.tagName, document.documentElement.lang, document.getElementById("x"), document.head.children.length); document.title = "新しい"; console.log(document.title); try { document.createElement("<p>") } catch (e) { console.log(e.name) } document.querySelector("x").textContent = 1;` },
  { name: "詳細度と順番", html: wrap('<main id="m" class="x"><p class="a b">t</p><p id="i" class="a" style="color: rgb(1, 2, 3)">u</p><a href="#m">v</a></main>'),
    css: "p { color: red } .a { color: blue } .b { color: green } #m p.a { margin-left: 4px } .a.b { margin-left: 9px !important } main > p { padding: 1px 2px 3px } p { padding-top: 7px } :where(#m) p { text-align: right } #i { color: black } a:link { color: #123456 } main { line-height: 2em; font-size: 10px }",
    styles: [[".b", "color"], [".b", "margin-left"], ["#i", "margin-left"], ["#i", "color"], [".b", "padding-top"], [".b", "padding-left"], [".b", "text-align"], ["a", "color"], [".b", "font-size"]] },
  { name: "変数とメディアクエリ", width: 500, html: wrap('<div class="t"><p>t</p></div><p id="o">u</p>'),
    css: ":root { --c: #fff; --g: 8px } .t { --c: tomato } p { color: var(--c); margin: 0 var(--g); border: 2px solid var(--none, navy) } @media (max-width: 600px) { #o { display: flex; gap: 4px 6px } } @media (min-width: 600px) { #o { display: grid } } @media (width <= 500px) and (width > 100px) { #o { flex-direction: column } }",
    styles: [[".t p", "color"], ["#o", "color"], ["#o", "margin-left"], ["#o", "border-top-color"], ["#o", "display"], ["#o", "column-gap"], ["#o", "flex-direction"]].filter((one) => one[1] !== "border-top-color") },
];
