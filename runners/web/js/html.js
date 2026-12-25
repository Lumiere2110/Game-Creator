// HTML を読んで木にする。閉じ忘れや重なりを、行番号つきで知らせる。
// 教材で使う範囲を扱う。誤りのある HTML をブラウザーのように推測して直すことはしない（誤りとして知らせる）。
(function (GC) {
  "use strict";

  const VOID = new Set(["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"]);
  const RAW = new Set(["script", "style"]);
  const RCDATA = new Set(["title", "textarea"]);
  const HEAD_ONLY = new Set(["base", "link", "meta", "title", "style", "script", "template", "noscript"]);
  // 開始タグが来たら <p> が自動で閉じる要素（HTML の仕様）
  const CLOSES_P = new Set(["address", "article", "aside", "blockquote", "details", "div", "dl", "fieldset", "figcaption",
    "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hgroup", "hr", "main", "menu", "nav",
    "ol", "p", "pre", "search", "section", "table", "ul"]);
  // 終了タグを省ける要素
  const OPTIONAL_END = new Set(["html", "head", "body", "p", "li", "dt", "dd", "option", "optgroup", "tr", "td", "th",
    "thead", "tbody", "tfoot", "colgroup", "caption"]);
  // 同じ仲間の開始タグが来たら閉じる要素と、そこで止まる親
  const SIBLINGS = {
    li: [["li"], ["ul", "ol", "menu"]],
    dt: [["dt", "dd"], ["dl"]], dd: [["dt", "dd"], ["dl"]],
    option: [["option"], ["select", "datalist"]], optgroup: [["option", "optgroup"], ["select"]],
    td: [["td", "th"], ["tr", "table"]], th: [["td", "th"], ["tr", "table"]],
    tr: [["td", "th", "tr"], ["table"]],
    thead: [["td", "th", "tr", "thead", "tbody", "tfoot", "caption", "colgroup"], ["table"]],
    tbody: [["td", "th", "tr", "thead", "tbody", "tfoot", "caption", "colgroup"], ["table"]],
    tfoot: [["td", "th", "tr", "thead", "tbody", "tfoot", "caption", "colgroup"], ["table"]],
  };
  const ENTITIES = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: "\u00a0", copy: "\u00a9", reg: "\u00ae",
    hellip: "\u2026", ndash: "\u2013", mdash: "\u2014", times: "\u00d7", yen: "\u00a5", larr: "\u2190", rarr: "\u2192",
    uarr: "\u2191", darr: "\u2193", laquo: "\u00ab", raquo: "\u00bb", middot: "\u00b7", bull: "\u2022" };

  function decode(text) {
    return text.replace(/&(#[xX][0-9a-fA-F]+|#[0-9]+|[A-Za-z][A-Za-z0-9]*);/g, (all, name) => {
      if (name[0] === "#") {
        const hex = name[1] === "x" || name[1] === "X";
        const code = parseInt(name.slice(hex ? 2 : 1), hex ? 16 : 10);
        return code > 0 && code <= 0x10ffff && !(code >= 0xd800 && code <= 0xdfff) ? String.fromCodePoint(code) : "\ufffd";
      }
      return Object.hasOwn(ENTITIES, name) ? ENTITIES[name] : all;
    });
  }

  // options.fragment が true なら、innerHTML のように部品として読む（html / head / body を補わない）。
  function parseHtml(source, options) {
    const fragment = Boolean(options && options.fragment);
    const src = source.replace(/\r\n?/g, "\n");
    const errors = [];
    const doc = { type: "document", children: [], doctype: null };
    const ids = new Map();
    const stack = [];
    let pos = 0;
    const lineStarts = [0];
    for (let i = src.indexOf("\n"); i >= 0; i = src.indexOf("\n", i + 1)) lineStarts.push(i + 1);

    function lineAt(offset) {
      let low = 0, high = lineStarts.length - 1;
      while (low < high) {
        const mid = (low + high + 1) >> 1;
        if (lineStarts[mid] <= offset) low = mid; else high = mid - 1;
      }
      return low + 1;
    }
    function fail(name, message, offset) {
      const line = lineAt(offset);
      errors.push({ name, message, line, column: offset - lineStarts[line - 1] + 1 });
    }
    const top = () => (stack.length ? stack[stack.length - 1] : doc);
    function open(tag, attrs, offset) {
      const node = { type: "element", tag, attrs, children: [], line: lineAt(offset), offset };
      top().children.push(node);
      stack.push(node);
      return node;
    }
    const find = (tag) => stack.findLastIndex((node) => node.tag === tag);

    // depth より上に積まれた要素を閉じる。終了タグを省けない要素が残っていれば、閉じ忘れとして知らせる。
    function closeTo(depth) {
      while (stack.length > depth) {
        const node = stack.pop();
        if (!OPTIONAL_END.has(node.tag)) {
          fail("HtmlUnclosedTag", `<${node.tag}> を閉じる </${node.tag}> がありません。`, node.offset);
        }
      }
    }
    // 文章や要素を置く前に、書かれていない <html> <head> <body> を補う（ブラウザーと同じ）。
    function ensureParent(tag, offset) {
      if (fragment) return;
      if (find("html") < 0) open("html", [], offset);
      if (tag === "head" || tag === "body") return;
      if (find("head") >= 0) {
        if (tag !== null && HEAD_ONLY.has(tag)) return;
        if (top().tag !== "head") return; // <title> の中など
        stack.pop();
      }
      if (find("body") >= 0) return;
      const html = stack[0];
      const hasHead = html.children.some((node) => node.tag === "head");
      if (!hasHead) {
        open("head", [], offset);
        if (tag !== null && HEAD_ONLY.has(tag)) return;
        stack.pop();
      }
      open("body", [], offset);
    }
    function addText(text, offset) {
      if (text === "") return;
      if (text.trim() === "" && !fragment && find("body") < 0) return; // <html> や <head> の間の改行
      if (find("head") < 0 || top().tag === "head") ensureParent(null, offset);
      const siblings = top().children;
      const last = siblings[siblings.length - 1];
      if (last && last.type === "text") last.text += text;
      else siblings.push({ type: "text", text, line: lineAt(offset) });
    }

    function readAttributes(start, tag) {
      const attrs = [];
      let i = start;
      for (;;) {
        while (i < src.length && /[\s/]/.test(src[i])) {
          if (src[i] === "/" && src[i + 1] === ">") return { attrs, end: i + 2 };
          i++;
        }
        if (i >= src.length || src[i] === "<") {
          fail("HtmlBadTag", `<${tag}> の終わりの > がありません。`, start - tag.length - 1);
          return { attrs, end: i };
        }
        if (src[i] === ">") return { attrs, end: i + 1 };
        const nameStart = i;
        while (i < src.length && !/[\s=>/<]/.test(src[i])) i++;
        const name = src.slice(nameStart, i).toLowerCase();
        if (name === "" || /["']/.test(name)) {
          fail("HtmlBadAttribute", `<${tag}> の属性の書き方が正しくありません。引用符 " の数を確かめてください。`, nameStart);
          const close = src.indexOf(">", i);
          return { attrs, end: close < 0 ? src.length : close + 1 };
        }
        while (i < src.length && /\s/.test(src[i])) i++;
        let value = "";
        if (src[i] === "=") {
          i++;
          while (i < src.length && /\s/.test(src[i])) i++;
          const quote = src[i];
          if (quote === '"' || quote === "'") {
            const close = src.indexOf(quote, i + 1);
            if (close < 0) {
              fail("HtmlBadAttribute", `属性 ${name} の値を閉じる ${quote} がありません。`, nameStart);
              return { attrs, end: src.length };
            }
            value = src.slice(i + 1, close);
            i = close + 1;
            if (value.includes("\n") && /[<>]/.test(value)) {
              fail("HtmlBadAttribute", `属性 ${name} の値が次の行まで続いています。閉じる ${quote} を確かめてください。`, nameStart);
            }
          } else {
            const valueStart = i;
            while (i < src.length && !/[\s>]/.test(src[i])) i++;
            value = src.slice(valueStart, i);
          }
        }
        value = decode(value);
        if (attrs.some((attr) => attr[0] === name)) {
          fail("HtmlDuplicateAttribute", `<${tag}> に属性 ${name} が2つあります。使われるのは最初の1つだけです。`, nameStart);
          continue;
        }
        attrs.push([name, value]);
        if (name === "id") {
          if (ids.has(value)) {
            fail("HtmlDuplicateId", `id "${value}" が ${ids.get(value)} 行目にもあります。id は1ページに1つだけです。`, nameStart);
          } else ids.set(value, lineAt(nameStart));
        }
      }
    }

    function startTag(tag, offset, attrsStart) {
      const { attrs, end } = readAttributes(attrsStart, tag);
      pos = end;
      if (!fragment && (tag === "html" || tag === "head" || tag === "body")) {
        const existing = tag === "html" ? find("html") >= 0 : (stack[0] || doc).children.some((node) => node.tag === tag);
        if (existing) {
          fail("HtmlBadNesting", `<${tag}> は1ページに1つだけです。`, offset);
          return;
        }
        if (tag === "body" && find("head") >= 0) stack.splice(find("head"));
        if (tag !== "html") ensureParent(tag, offset);
        if (tag === "body" && !stack[0].children.some((node) => node.tag === "head")) {
          open("head", [], offset);
          stack.pop();
        }
        open(tag, attrs, offset);
        return;
      }
      ensureParent(tag, offset);
      if (CLOSES_P.has(tag)) {
        const p = find("p");
        if (p >= 0 && !stack.slice(p + 1).some((node) => node.tag === "button")) closeTo(p);
      }
      const rule = SIBLINGS[tag];
      if (rule) {
        for (let i = stack.length - 1; i >= 0; i--) {
          if (rule[1].includes(stack[i].tag)) break;
          if (rule[0].includes(stack[i].tag)) closeTo(i);
        }
      }
      if (tag === "tr" && top().tag === "table") open("tbody", [], offset);
      if (tag === "a" && find("a") >= 0) fail("HtmlBadNesting", "<a> の中に別の <a> は入れられません。前の </a> を確かめてください。", offset);
      if (tag === "button" && find("button") >= 0) fail("HtmlBadNesting", "<button> の中に別の <button> は入れられません。", offset);
      const node = open(tag, attrs, offset);
      if (tag === "pre" && src[pos] === "\n") pos++; // 最初の改行は中身に入らない
      if (VOID.has(tag)) {
        stack.pop();
      } else if (RAW.has(tag) || RCDATA.has(tag)) {
        const close = new RegExp(`</${tag}[\\s>]`, "gi");
        close.lastIndex = pos;
        const found = close.exec(src);
        const text = src.slice(pos + (tag === "textarea" && src[pos] === "\n" ? 1 : 0), found ? found.index : src.length); // 最初の改行は中身に入らない
        if (text !== "") node.children.push({ type: "text", text: RAW.has(tag) ? text : decode(text), line: lineAt(pos) });
        stack.pop();
        if (!found) {
          fail("HtmlUnclosedTag", `<${tag}> を閉じる </${tag}> がありません。`, offset);
          pos = src.length;
        } else {
          const gt = src.indexOf(">", found.index);
          pos = gt < 0 ? src.length : gt + 1;
        }
      }
    }

    function endTag(tag, offset) {
      const gt = src.indexOf(">", offset);
      if (gt < 0) fail("HtmlBadTag", `</${tag}> の終わりの > がありません。`, offset);
      pos = gt < 0 ? src.length : gt + 1;
      if (VOID.has(tag)) {
        fail("HtmlMismatchedTag", `<${tag}> は中身を持たない要素なので、</${tag}> は書きません。`, offset);
        return;
      }
      const depth = find(tag);
      if (depth < 0) {
        fail("HtmlMismatchedTag", `</${tag}> に対応する <${tag}> がありません（もう閉じているか、書き忘れています）。`, offset);
        return;
      }
      if (tag === "body" || tag === "html") {
        // 終了タグの後ろの改行を body の外に置かないよう、最後まで開いたままにする（ブラウザーと同じ木になる）
        closeTo(find("body") + 1);
        return;
      }
      closeTo(depth + 1);
      stack.pop();
    }

    while (pos < src.length) {
      const lt = src.indexOf("<", pos);
      if (lt < 0) {
        addText(decode(src.slice(pos)), pos);
        break;
      }
      if (lt > pos) addText(decode(src.slice(pos, lt)), pos);
      pos = lt;
      if (src.startsWith("<!--", lt)) {
        const close = src.indexOf("-->", lt + 4);
        if (close < 0) {
          fail("HtmlUnclosedComment", "コメント <!-- を閉じる --> がありません。", lt);
          pos = src.length;
        } else pos = close + 3;
        continue;
      }
      const doctype = /^<!doctype([^>]*)>/i.exec(src.slice(lt, lt + 200));
      if (doctype) {
        if (doc.doctype !== null || stack.length) fail("HtmlBadDoctype", "<!DOCTYPE html> は、いちばん最初に1回だけ書きます。", lt);
        doc.doctype = doctype[1].trim().toLowerCase();
        pos = lt + doctype[0].length;
        continue;
      }
      const tag = /^<(\/?)([A-Za-z][A-Za-z0-9-]*)/.exec(src.slice(lt, lt + 100));
      if (!tag) {
        if (/^<[/!?]/.test(src.slice(lt, lt + 2))) fail("HtmlBadTag", "タグの書き方が正しくありません。", lt);
        addText("<", lt);
        pos = lt + 1;
        continue;
      }
      if (tag[1]) endTag(tag[2].toLowerCase(), lt);
      else startTag(tag[2].toLowerCase(), lt, lt + tag[0].length);
    }
    if (!fragment) {
      const body = find("body");
      closeTo(body >= 0 ? body + 1 : 0);
      if (!doc.children.some((node) => node.tag === "html") || !doc.children[0].children.some((node) => node.tag === "body")) {
        stack.length = doc.children.length ? 1 : 0;
        if (stack.length) stack[0] = doc.children[0];
        ensureParent(null, 0);
      }
    }
    closeTo(0);
    // 引用符や > の書き忘れは、後ろの「閉じ忘れ」の原因になるので先に出す
    const cause = (one) => (["HtmlBadAttribute", "HtmlBadTag", "HtmlUnclosedComment"].includes(one.name) ? 0 : 1);
    errors.sort((a, b) => cause(a) - cause(b) || a.line - b.line || a.column - b.column);
    return { doc, errors };
  }

  GC.parseHtml = parseHtml;
  GC.VOID_ELEMENTS = VOID;
})(globalThis.GC ??= {});
