// 採点する側。プレイヤーのコードとは別の、まっさらな場所で動かす。
(function (GC) {
  "use strict";
  let rules = [];

  const attr = (node, name) => (node.attrs.find((one) => one[0] === name) || [null, null])[1];
  const isExternal = (url) => /^\s*(?:[a-z][a-z0-9+.-]*:|\/\/)/i.test(url) && !/^\s*data:image\//i.test(url);
  function walk(node, visit) {
    for (const child of node.children || []) {
      visit(child);
      walk(child, visit);
    }
  }

  // files は {ファイル名: 中身}。木、CSS のルール、動かす script、見つかった誤りを返す。
  GC.prepare = function (filesText) {
    const files = JSON.parse(filesText);
    const errors = [];
    const add = (file, kind, one) => errors.push({ kind, file, ...one });
    const own = (name) => (Object.hasOwn(files, name) ? files[name] : null);
    const page = GC.parseHtml(own("index.html") ?? "<!DOCTYPE html><html><head></head><body></body></html>");
    page.errors.forEach((one) => add("index.html", "syntax", one));
    const sheets = [];
    const scripts = [];
    let index = 0;
    walk(page.doc, (node) => {
      if (node.type !== "element") return;
      const bad = (name, message) => add("index.html", "sandbox", { name, message, line: node.line, column: null });
      const handler = node.attrs.find((one) => /^on[a-z]+$/.test(one[0]));
      if (handler) bad("InlineScript", `${handler[0]} 属性に書いたコードは動きません。script.js で addEventListener() を使います。`);
      for (const [name, value] of node.attrs) {
        const loads = name === "src" || (name === "href" && node.tag === "link");
        if (loads && isExternal(value)) bad("ExternalResource", `外部のファイル（${value}）は読み込めません。自分で作ったファイルだけを使います。`);
      }
      if (node.tag === "link" && /(^|\s)stylesheet(\s|$)/i.test(attr(node, "rel") ?? "")) {
        const href = (attr(node, "href") ?? "").replace(/^\.\//, "");
        if (own(href) !== null) sheets.push([href, own(href), 0, attr(node, "media")]);
        else if (!isExternal(href)) bad("MissingFile", `スタイルシート「${href}」がありません。href のファイル名を確かめてください。`);
      }
      if (node.tag === "style" && node.children.length) sheets.push(["index.html", node.children[0].text, node.children[0].line - 1, null]);
      if (node.tag === "script") {
        const at = index++;
        const src = attr(node, "src");
        if (src === null) {
          if (node.children.length && node.children[0].text.trim()) bad("InlineScript", "HTML の中に書いた <script> は動きません。script.js に書いて src で読み込みます。");
          return;
        }
        const file = src.replace(/^\.\//, "");
        if (own(file) !== null) scripts.push({ index: at, file, defer: attr(node, "defer") !== null || attr(node, "type") === "module" });
        else if (!isExternal(src)) bad("MissingFile", `スクリプト「${file}」がありません。src のファイル名を確かめてください。`);
      }
    });
    rules = [];
    const read = new Set();
    const addSheet = (file, text, offset, media) => {
      const sheet = GC.parseCss(text);
      if (!read.has(file) || file === "index.html") sheet.errors.forEach((one) => add(file, "syntax", { ...one, line: one.line + offset }));
      read.add(file);
      sheet.rules.forEach((one) => rules.push({ ...one, media: media ? [media, ...one.media] : one.media, order: rules.length }));
    };
    sheets.forEach((one) => addSheet(...one));
    // 読み込みを忘れていても、書いた CSS の誤りは知らせる。
    for (const name of Object.keys(files)) {
      if (name.endsWith(".css") && !read.has(name)) GC.parseCss(files[name]).errors.forEach((one) => add(name, "syntax", one));
    }
    if (own("index.html") === null) Object.keys(files).filter((one) => one.endsWith(".js")).forEach((file) => scripts.push({ index: null, file, defer: true }));
    return JSON.stringify({ tree: { children: page.doc.children, doctype: page.doc.doctype }, errors, scripts });
  };

  const show = (text) => (text.length > 60 ? text.slice(0, 60) + "…" : text);
  const clean = (text) => text.trim().replace(/\s+/g, " ");

  // ---- ページ全体の決まり ----
  const RULES = {
    doctype: (_doc, page) => (page.doctype === "html" ? "" : "最初の行に <!DOCTYPE html> を書きます。"),
    lang: (doc) => (doc.documentElement?.getAttribute("lang") ? "" : '<html> に lang="ja" を書きます。'),
    charset: (doc) => ([...doc.querySelectorAll("meta[charset]")].some((one) => one.getAttribute("charset").toLowerCase() === "utf-8") ? "" : '<head> の中に <meta charset="UTF-8"> を書きます。'),
    viewport: (doc) => (/width=device-width/.test(doc.querySelector('meta[name="viewport"]')?.getAttribute("content") ?? "") ? "" : '<meta name="viewport" content="width=device-width, initial-scale=1"> を書きます。'),
    title: (doc) => (doc.head?.querySelector("title") && doc.title !== "" ? "" : "<head> の中に、空でない <title> を書きます。"),
    headings(doc) {
      const levels = [...doc.querySelectorAll("h1, h2, h3, h4, h5, h6")].map((one) => [Number(one.localName[1]), clean(one.textContent)]);
      if (levels.filter((one) => one[0] === 1).length !== 1) return "<h1> はページに1つだけ書きます。";
      if (levels[0][0] !== 1) return "最初の見出しは <h1> にします。";
      for (let i = 1; i < levels.length; i++) if (levels[i][0] > levels[i - 1][0] + 1) return `見出し「${show(levels[i][1])}」が <h${levels[i - 1][0]}> から <h${levels[i][0]}> へ段を飛ばしています。`;
      return levels.some((one) => one[1] === "") ? "空の見出しがあります。" : "";
    },
    images: (doc) => ([...doc.querySelectorAll("img")].every((one) => one.hasAttribute("alt") && one.getAttribute("src")) ? "" : "すべての <img> に src と alt を書きます（飾りの画像は alt=\"\"）。"),
    labels(doc) {
      const fields = [...doc.querySelectorAll("input, select, textarea")].filter((one) => !["submit", "button", "reset", "hidden"].includes(one.type));
      const bad = fields.find((one) => !(one.id && doc.querySelector(`label[for="${one.id}"]`)?.textContent.trim()) && !one.closest("label")?.textContent.trim() && !one.getAttribute("aria-label")?.trim());
      return bad ? `<${bad.localName}${bad.id ? ` id="${bad.id}"` : ""}> に対応する <label> がありません。` : "";
    },
    landmarks(doc) {
      const missing = ["header", "main", "footer"].filter((one) => !doc.querySelector(one));
      if (missing.length) return `<${missing[0]}> がありません。`;
      return doc.querySelectorAll("main").length === 1 ? "" : "<main> はページに1つだけ書きます。";
    },
    anchors(doc) {
      const bad = [...doc.querySelectorAll('a[href^="#"]')].find((one) => one.getAttribute("href") !== "#" && !doc.getElementById(one.getAttribute("href").slice(1)));
      return bad ? `リンク先 ${bad.getAttribute("href")} と同じ id の要素がありません。` : "";
    },
    buttons(doc) {
      const bad = [...doc.querySelectorAll("button")].find((one) => !clean(one.textContent) && !one.getAttribute("aria-label"));
      return bad ? "中身の文字がない <button> があります。" : "";
    },
    no_external(doc) {
      const bad = [...doc.querySelectorAll("[href], [src], [action]")].find((one) => ["href", "src", "action"].some((name) => isExternal(one.getAttribute(name) ?? "")));
      return bad ? `外部の URL（${bad.getAttribute("href") ?? bad.getAttribute("src") ?? bad.getAttribute("action")}）を使っています。` : "";
    },
  };
  GC.PAGE_RULES = Object.keys(RULES);

  function viewOf(at) {
    return { width: at.width ?? 1280, height: at.height ?? 720, reducedMotion: Boolean(at.reduced_motion), colorScheme: at.color_scheme ?? "light", states: at.states ?? [], stateElement: null };
  }
  function checkElement(el, check, name) {
    if (check.text !== undefined && clean(el.textContent) !== clean(check.text)) return `${name} の文字が「${show(clean(el.textContent))}」です（正しくは「${show(check.text)}」）。`;
    if (check.text_includes !== undefined && !clean(el.textContent).includes(check.text_includes)) return `${name} の文字に「${check.text_includes}」がありません。`;
    if (check.has_text && clean(el.textContent) === "") return `${name} の中身が空です。`;
    if (check.value !== undefined && el.value !== check.value) return `${name} の入力欄の値が「${show(String(el.value))}」です（正しくは「${check.value}」）。`;
    if (check.checked !== undefined && el.checked !== check.checked) return `${name} の選択の状態が違います。`;
    for (const one of check.class ?? []) {
      if (one.startsWith("!") ? el.classList.contains(one.slice(1)) : !el.classList.contains(one)) {
        return one.startsWith("!") ? `${name} にクラス ${one.slice(1)} が付いたままです。` : `${name} にクラス ${one} が付いていません。`;
      }
    }
    for (const [key, wanted] of Object.entries(check.attr ?? {})) {
      const actual = el.getAttribute(key);
      if (wanted === true && actual === null) return `${name} に ${key} 属性がありません。`;
      if (wanted === false && actual !== null) return `${name} に ${key} 属性が付いています。`;
      if (typeof wanted === "string" && actual !== wanted) return `${name} の ${key} が ${actual === null ? "ありません" : `"${show(actual)}" です`}（正しくは "${wanted}"）。`;
    }
    const view = viewOf(check.at ?? {});
    view.stateElement = el;
    for (const [prop, wanted] of Object.entries(check.style ?? {})) {
      const value = GC.styleOf(el, prop, rules, view, check.pseudo);
      const where = `${name}${view.states.map((one) => ":" + one).join("")}${check.pseudo ? "::" + check.pseudo : ""} の ${prop}${check.at?.width ? `（画面の幅 ${check.at.width}px）` : ""}`;
      if (wanted === true) {
        if (value === null) return `${where} が決められていません。`;
        continue;
      }
      const options = wanted === false ? [] : [wanted].flat().map(GC.normalizeCss);
      if (wanted === false ? value !== null : value === null || !options.includes(GC.normalizeCss(value))) {
        return `${where} が ${value === null ? "決められていません" : `${value} です`}${wanted === false ? "" : `（正しくは ${(Array.isArray(wanted) ? wanted : [wanted]).join(" か ")}）`}。`;
      }
    }
    for (const prop of Object.keys(check.style_not ?? {})) {
      const value = GC.styleOf(el, prop, rules, view, check.pseudo);
      if (value !== null && [check.style_not[prop]].flat().map(GC.normalizeCss).includes(GC.normalizeCss(value))) return `${name} の ${prop} が ${value} になっています。`;
    }
    return "";
  }
  GC.CHECK_KEYS = ["rule", "select", "count", "min", "all", "text", "text_includes", "has_text", "value", "checked", "class", "attr", "style", "style_not", "at", "pseudo", "focused", "title", "say"];

  // 1つの確認をする。合格なら ""、不合格なら理由。
  function evaluate(page, check) {
    const doc = GC.createWindow({ children: page.children }, { global: {}, log() {}, reportError() {}, readyState: () => "complete", onNavigate() {} }).document;
    if (check.rule) return RULES[check.rule](doc, page);
    if (check.title !== undefined) return doc.title === check.title ? "" : `ページの題名が「${doc.title}」です（正しくは「${check.title}」）。`;
    const found = [...doc.querySelectorAll(check.select)];
    if (check.count !== undefined && found.length !== check.count) return `${check.select} が ${found.length} 個あります（正しくは ${check.count} 個）。`;
    if (check.count === 0) return "";
    if (found.length < (check.min ?? 1)) return check.min > 1 ? `${check.select} が ${found.length} 個です（${check.min} 個以上にします）。` : `${check.select} がありません。`;
    if (check.focused && doc.activeElement !== found[0]) return `${check.select} にフォーカスが移っていません。`;
    for (const el of check.all === false ? found.slice(0, 1) : found) {
      const problem = checkElement(el, check, check.select);
      if (problem) return problem;
    }
    return "";
  }
  GC.evaluate = function (pageText, checksText) {
    const page = JSON.parse(pageText);
    return JSON.stringify(JSON.parse(checksText).map((check) => {
      const problem = evaluate(page, check);
      return problem && check.say ? check.say : problem;
    }));
  };
})(globalThis.GC ??= {});
