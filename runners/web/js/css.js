// CSS を読む・セレクターを照らし合わせる・どの宣言が勝つか（カスケード）を計算する。
(function (GC) {
  "use strict";

  // ---- 書かれた CSS をルールの一覧にする ----
  function parseCss(source) {
    const src = source.replace(/\r\n?/g, "\n");
    const errors = [];
    const rules = [];
    let pos = 0;
    let order = 0;
    const lineAt = (offset) => {
      let line = 1;
      for (let i = src.indexOf("\n"); i >= 0 && i < offset; i = src.indexOf("\n", i + 1)) line++;
      return line;
    };
    const fail = (name, message, offset) => {
      errors.push({ name, message, line: lineAt(offset), column: offset - src.lastIndexOf("\n", offset - 1) });
    };
    function skipSpace() {
      for (;;) {
        while (pos < src.length && /\s/.test(src[pos])) pos++;
        if (!src.startsWith("/*", pos)) return;
        skipComment();
      }
    }
    function skipComment() {
      const close = src.indexOf("*/", pos + 2);
      if (close < 0) fail("CssUnclosedComment", "コメント /* を閉じる */ がありません。", pos);
      pos = close < 0 ? src.length : close + 2;
    }
    // stops のどれかの文字まで読む（文字列・かっこ・コメントの中は飛ばす）。
    function readUntil(stops) {
      let text = "";
      let depth = 0;
      while (pos < src.length) {
        const ch = src[pos];
        if (src.startsWith("/*", pos)) {
          skipComment();
          text += " ";
          continue;
        }
        if (ch === '"' || ch === "'") {
          let end = pos + 1;
          while (end < src.length && src[end] !== ch && src[end] !== "\n") end += src[end] === "\\" ? 2 : 1;
          if (src[end] !== ch) fail("CssUnclosedString", `文字列を閉じる ${ch} がありません。`, pos);
          text += src.slice(pos, end + 1);
          pos = Math.min(end + 1, src.length);
          continue;
        }
        if (depth === 0 && stops.includes(ch)) return text;
        if (ch === "(" || ch === "[") depth++;
        else if ((ch === ")" || ch === "]") && depth > 0) depth--;
        else if (depth > 0 && (ch === "{" || ch === "}")) return text; // かっこの閉じ忘れ
        text += ch;
        pos++;
      }
      return text;
    }

    function readDeclarations(blockStart) {
      const decls = [];
      for (;;) {
        skipSpace();
        if (pos >= src.length) {
          fail("CssUnclosedBlock", "{ を閉じる } がありません。", blockStart);
          return decls;
        }
        if (src[pos] === "}") {
          pos++;
          return decls;
        }
        if (src[pos] === ";") {
          pos++;
          continue;
        }
        const start = pos;
        const text = readUntil([";", "}", "{"]);
        if (src[pos] === "{") {
          fail("CssUnclosedBlock", "前のルールを閉じる } がないまま、次のルールが始まっています。", blockStart);
          pos = start;
          return decls;
        }
        const colon = text.indexOf(":");
        if (colon < 0) {
          fail("CssMissingColon", `「${text.trim()}」に : がありません。「プロパティ: 値;」の形で書きます。`, start);
          continue;
        }
        const name = text.slice(0, colon).trim();
        let value = text.slice(colon + 1).trim();
        const next = /\n\s*(--)?[a-zA-Z][a-zA-Z-]*\s*:/.exec(value);
        if (next && !name.startsWith("--")) {
          fail("CssMissingSemicolon", `「${name}」の行の終わりに ; がありません。`, start);
          continue;
        }
        if (!/^(--[\w-]+|-?[a-zA-Z][a-zA-Z-]*)$/.test(name)) {
          fail("CssBadProperty", `「${name}」はプロパティの名前として正しくありません。`, start);
          continue;
        }
        if (value === "" && !name.startsWith("--")) {
          fail("CssMissingValue", `「${name}」の値がありません。`, start);
          continue;
        }
        const important = /!\s*important$/i.test(value);
        if (important) value = value.replace(/!\s*important$/i, "").trim();
        decls.push({ prop: name.startsWith("--") ? name : name.toLowerCase(), value, important, line: lineAt(start) });
      }
    }

    function readRules(media, blockStart) {
      for (;;) {
        skipSpace();
        if (pos >= src.length) {
          if (blockStart !== null) fail("CssUnclosedBlock", "{ を閉じる } がありません。", blockStart);
          return;
        }
        if (src[pos] === "}") {
          if (blockStart === null) fail("CssExtraBrace", "対応する { のない } があります。", pos);
          pos++;
          if (blockStart !== null) return;
          continue;
        }
        const start = pos;
        const prelude = readUntil(["{", ";", "}"]).trim();
        if (src[pos] === ";" && prelude.startsWith("@")) { // @import など。教材では使わない
          pos++;
          continue;
        }
        if (src[pos] !== "{") {
          fail("CssMissingBrace", `「${prelude.split("\n")[0]}」の後に { がありません。`, start);
          if (src[pos] === ";") pos++;
          continue;
        }
        const open = pos;
        pos++;
        if (prelude.startsWith("@")) {
          const at = /^@([\w-]+)\s*([^]*)$/.exec(prelude);
          if (at[1].toLowerCase() === "media") {
            readRules(media.concat(at[2].trim()), open);
          } else if (at[1].toLowerCase() === "supports" || at[1].toLowerCase() === "layer") {
            readRules(media, open);
          } else skipBlock(open); // @keyframes や @font-face は、どの宣言が勝つかに関係しない
          continue;
        }
        if (prelude === "") {
          fail("CssBadSelector", "{ の前にセレクターがありません。", start);
          readDeclarations(open);
          continue;
        }
        const problem = selectorProblem(prelude);
        if (problem) fail("CssBadSelector", `セレクター「${prelude}」が正しくありません。${problem}`, start);
        const decls = readDeclarations(open);
        if (!problem) rules.push({ selector: prelude, decls, media, line: lineAt(start), order: order++ });
      }
    }
    function skipBlock(open) {
      let depth = 1;
      while (pos < src.length && depth > 0) {
        if (src.startsWith("/*", pos)) {
          skipComment();
          continue;
        }
        if (src[pos] === "{") depth++;
        if (src[pos] === "}") depth--;
        pos++;
      }
      if (depth > 0) fail("CssUnclosedBlock", "{ を閉じる } がありません。", open);
    }
    readRules([], null);
    errors.sort((a, b) => a.line - b.line || a.column - b.column);
    return { rules, errors };
  }

  function selectorProblem(text) {
    try {
      parseSelector(text);
      return "";
    } catch (error) {
      return error.message;
    }
  }

  // ---- セレクター ----
  const cache = new Map();
  const NAME = /^-?(?:[A-Za-z_\u0080-\uffff]|--)[\w\u0080-\uffff-]*/;
  const PSEUDO_ELEMENTS = new Set(["before", "after", "marker", "placeholder", "selection", "first-line", "first-letter", "backdrop"]);

  // "a.b > c, d" を [{parts: [{combinator, tests}], pseudoElement, specificity}] にする。
  function parseSelector(text) {
    const cached = cache.get(text);
    if (cached) return cached;
    let i = 0;
    const space = () => { while (i < text.length && /\s/.test(text[i])) i++; };
    const name = () => {
      const found = NAME.exec(text.slice(i));
      if (!found) throw new Error(i >= text.length ? "途中で終わっています。" : `「${text[i]}」が使えない場所にあります。`);
      i += found[0].length;
      return found[0];
    };
    function compound() {
      const tests = [];
      let pseudoElement = null;
      if (text[i] === "*") {
        i++;
        tests.push({ kind: "any" });
      } else if (NAME.test(text.slice(i))) tests.push({ kind: "tag", value: name().toLowerCase() });
      for (;;) {
        const ch = text[i];
        if (ch === "#") {
          i++;
          tests.push({ kind: "id", value: name() });
        } else if (ch === ".") {
          i++;
          tests.push({ kind: "class", value: name() });
        } else if (ch === "[") {
          const found = /^\[\s*([\w-]+)\s*(?:([~|^$*]?=)\s*(?:"([^"]*)"|'([^']*)'|([\w-]+))\s*([iI])?\s*)?\]/.exec(text.slice(i));
          if (!found) throw new Error("[ ] の中の書き方が正しくありません。");
          i += found[0].length;
          tests.push({ kind: "attr", name: found[1].toLowerCase(), op: found[2] || "", value: found[3] ?? found[4] ?? found[5] ?? "", fold: Boolean(found[6]) });
        } else if (ch === ":") {
          i++;
          const double = text[i] === ":";
          if (double) i++;
          const pseudo = name().toLowerCase();
          if (double || ["before", "after", "first-line", "first-letter"].includes(pseudo)) {
            if (!PSEUDO_ELEMENTS.has(pseudo)) throw new Error(`::${pseudo} は扱えません。`);
            pseudoElement = pseudo;
            continue;
          }
          let argument = null;
          if (text[i] === "(") {
            let depth = 0;
            const from = i + 1;
            for (; i < text.length; i++) {
              if (text[i] === "(") depth++;
              if (text[i] === ")" && --depth === 0) break;
            }
            if (i >= text.length) throw new Error("( を閉じる ) がありません。");
            argument = text.slice(from, i++).trim();
          }
          tests.push(pseudoTest(pseudo, argument));
        } else break;
      }
      if (!tests.length && !pseudoElement) throw new Error(i >= text.length ? "途中で終わっています。" : `「${text[i]}」が使えない場所にあります。`);
      return { tests, pseudoElement };
    }
    const list = [];
    for (;;) {
      space();
      const parts = [];
      let combinator = null;
      let pseudoElement = null;
      for (;;) {
        const one = compound();
        parts.push({ combinator, tests: one.tests });
        pseudoElement = one.pseudoElement;
        const before = i;
        space();
        if (i >= text.length || text[i] === ",") break;
        if (">+~".includes(text[i])) {
          combinator = text[i++];
          space();
        } else if (i > before) combinator = " ";
        else throw new Error(`「${text[i]}」が使えない場所にあります。`);
      }
      list.push({ parts, pseudoElement, specificity: specificityOf(parts, pseudoElement) });
      if (i >= text.length) break;
      i++; // ,
    }
    cache.set(text, list);
    return list;
  }

  const STATES = new Set(["hover", "focus", "focus-visible", "focus-within", "active", "visited", "target"]);
  const STRUCTURAL = new Set(["root", "empty", "first-child", "last-child", "only-child", "first-of-type", "last-of-type",
    "only-of-type", "checked", "disabled", "enabled", "required", "optional", "link", "any-link"]);
  function pseudoTest(pseudo, argument) {
    if (STATES.has(pseudo) && argument === null) return { kind: "state", value: pseudo };
    if (STRUCTURAL.has(pseudo) && argument === null) return { kind: "pseudo", value: pseudo };
    if (["not", "is", "where"].includes(pseudo) && argument !== null) return { kind: pseudo, list: parseSelector(argument) };
    if (/^nth-(last-)?(child|of-type)$/.test(pseudo) && argument !== null) {
      const found = /^(?:(odd|even)|([+-]?\d*)n\s*(?:([+-])\s*(\d+))?|([+-]?\d+))$/i.exec(argument);
      if (!found) throw new Error(`:${pseudo}( ) の中の書き方が正しくありません。`);
      let a = 0, b = 0;
      if (found[1]) [a, b] = [2, found[1].toLowerCase() === "odd" ? 1 : 0];
      else if (found[5] !== undefined) b = Number(found[5]);
      else {
        a = found[2] === "" || found[2] === "+" ? 1 : found[2] === "-" ? -1 : Number(found[2]);
        b = found[4] ? Number(found[3] + found[4]) : 0;
      }
      return { kind: "nth", a, b, last: pseudo.includes("last"), ofType: pseudo.includes("of-type") };
    }
    throw new Error(`:${pseudo} は扱えません。つづりを確かめてください。`);
  }

  function specificityOf(parts, pseudoElement) {
    const total = [0, 0, pseudoElement ? 1 : 0];
    const add = (other) => other.forEach((value, k) => { total[k] += value; });
    for (const part of parts) {
      for (const test of part.tests) {
        if (test.kind === "id") total[0]++;
        else if (["class", "attr", "pseudo", "state", "nth"].includes(test.kind)) total[1]++;
        else if (test.kind === "tag") total[2]++;
        else if (test.kind === "not" || test.kind === "is") {
          add(test.list.map((one) => one.specificity).sort((x, y) => compare(y, x))[0]);
        }
      }
    }
    return total;
  }
  const compare = (x, y) => x[0] - y[0] || x[1] - y[1] || x[2] - y[2];

  const CONTROLS = new Set(["button", "input", "select", "textarea", "optgroup", "option", "fieldset"]);
  // disabled な <fieldset> の中の部品も使えない（最初の <legend> の中は除く）
  function isDisabled(el) {
    if (!CONTROLS.has(el.localName)) return false;
    if (el.hasAttribute("disabled")) return true;
    if (el.localName === "option") return el.parentElement?.localName === "optgroup" && el.parentElement.hasAttribute("disabled");
    if (el.localName === "optgroup") return false;
    for (let node = el, up = el.parentElement; up; node = up, up = up.parentElement) {
      if (up.localName !== "fieldset" || !up.hasAttribute("disabled")) continue;
      if (node.localName !== "legend" || Array.from(up.children).find((one) => one.localName === "legend") !== node) return true;
    }
    return false;
  }
  const siblingsOf = (el) => (el.parentNode ? Array.from(el.parentNode.children) : [el]);

  // states は {要素か null, 名前の集合}。:hover などを「今その状態にある」とみなして照らし合わせるときに使う。
  function testOne(el, test, states) {
    switch (test.kind) {
      case "any": return true;
      case "tag": return el.localName === test.value;
      case "id": return el.id === test.value;
      case "class": return el.classList.contains(test.value);
      case "attr": {
        if (!el.hasAttribute(test.name)) return false;
        if (test.op === "") return true;
        let actual = el.getAttribute(test.name), wanted = test.value;
        if (test.fold) [actual, wanted] = [actual.toLowerCase(), wanted.toLowerCase()];
        if (test.op === "=") return actual === wanted;
        if (test.op === "|=") return actual === wanted || actual.startsWith(wanted + "-");
        if (wanted === "") return false;
        if (test.op === "~=") return actual.split(/\s+/).includes(wanted);
        if (test.op === "^=") return actual.startsWith(wanted);
        if (test.op === "$=") return actual.endsWith(wanted);
        return actual.includes(wanted);
      }
      case "state": return Boolean(states) && states.names.includes(test.value) && (!states.element || states.element === el);
      case "not": return !test.list.some((one) => matchParts(el, one.parts, states));
      case "is": case "where": return test.list.some((one) => matchParts(el, one.parts, states));
      case "nth": {
        let list = siblingsOf(el);
        if (test.ofType) list = list.filter((one) => one.localName === el.localName);
        if (test.last) list = list.reverse();
        const offset = list.indexOf(el) + 1 - test.b;
        return test.a === 0 ? offset === 0 : offset % test.a === 0 && offset / test.a >= 0;
      }
      default: return testPseudo(el, test.value);
    }
  }
  function testPseudo(el, name) {
    const all = siblingsOf(el);
    const same = all.filter((one) => one.localName === el.localName);
    switch (name) {
      case "root": return !el.parentElement;
      case "empty": return el.childNodes.length === 0;
      case "first-child": return all[0] === el;
      case "last-child": return all[all.length - 1] === el;
      case "only-child": return all.length === 1;
      case "first-of-type": return same[0] === el;
      case "last-of-type": return same[same.length - 1] === el;
      case "only-of-type": return same.length === 1;
      case "checked": return el.checked === true || (el.localName === "option" && el.selected === true);
      case "disabled": return isDisabled(el);
      case "enabled": return CONTROLS.has(el.localName) && !isDisabled(el);
      case "required": return ["input", "select", "textarea"].includes(el.localName) && el.hasAttribute("required");
      case "optional": return ["input", "select", "textarea"].includes(el.localName) && !el.hasAttribute("required");
      default: return ["a", "area"].includes(el.localName) && el.hasAttribute("href"); // link / any-link
    }
  }
  function matchParts(el, parts, states, index = parts.length - 1) {
    const part = parts[index];
    if (!part.tests.every((test) => testOne(el, test, states))) return false;
    if (index === 0) return true;
    const next = index - 1;
    if (part.combinator === ">") return Boolean(el.parentElement) && matchParts(el.parentElement, parts, states, next);
    if (part.combinator === " ") {
      for (let up = el.parentElement; up; up = up.parentElement) if (matchParts(up, parts, states, next)) return true;
      return false;
    }
    const all = siblingsOf(el);
    const at = all.indexOf(el);
    if (part.combinator === "+") return at > 0 && matchParts(all[at - 1], parts, states, next);
    return all.slice(0, at).some((one) => matchParts(one, parts, states, next));
  }
  function matches(el, selector, states) {
    return parseSelector(selector).some((one) => !one.pseudoElement && matchParts(el, one.parts, states));
  }

  // ---- メディアクエリ ----
  function px(text) {
    const found = /^(-?[\d.]+)(px|r?em)?$/i.exec(text.trim());
    if (!found) return NaN;
    return Number(found[1]) * (/em$/i.test(found[2] || "") ? 16 : 1);
  }
  function mediaMatches(query, view) {
    return query.split(",").some((one) => {
      let text = one.trim().toLowerCase();
      const negate = text.startsWith("not ");
      text = text.replace(/^(not|only)\s+/, "");
      const result = text.split(/\s+and\s+/).every((part) => {
        const condition = part.trim();
        if (["all", "screen", ""].includes(condition)) return true;
        if (condition === "print") return false;
        const inner = condition.replace(/^\(\s*|\s*\)$/g, "");
        let found = /^(min|max)-(width|height)\s*:\s*(.+)$/.exec(inner);
        if (found) return found[1] === "min" ? view[found[2]] >= px(found[3]) : view[found[2]] <= px(found[3]);
        found = /^(width|height)\s*(<=|>=|<|>|=|:)\s*(.+)$/.exec(inner);
        if (found) {
          const actual = view[found[1]], limit = px(found[3]);
          return { "<=": actual <= limit, ">=": actual >= limit, "<": actual < limit, ">": actual > limit }[found[2]] ?? actual === limit;
        }
        if (/^prefers-reduced-motion(\s*:\s*reduce)?$/.test(inner)) return view.reducedMotion;
        if (/^prefers-reduced-motion\s*:\s*no-preference$/.test(inner)) return !view.reducedMotion;
        found = /^prefers-color-scheme\s*:\s*(light|dark)$/.exec(inner);
        if (found) return view.colorScheme === found[1];
        found = /^orientation\s*:\s*(landscape|portrait)$/.exec(inner);
        if (found) return (view.width >= view.height ? "landscape" : "portrait") === found[1];
        return false;
      });
      return negate ? !result : result;
    });
  }

  // ---- 値 ----
  const COLORS = { black: "0,0,0", white: "255,255,255", red: "255,0,0", green: "0,128,0", blue: "0,0,255", yellow: "255,255,0",
    orange: "255,165,0", purple: "128,0,128", gray: "128,128,128", grey: "128,128,128", silver: "192,192,192", navy: "0,0,128",
    teal: "0,128,128", aqua: "0,255,255", cyan: "0,255,255", lime: "0,255,0", maroon: "128,0,0", olive: "128,128,0",
    fuchsia: "255,0,255", magenta: "255,0,255", pink: "255,192,203", gold: "255,215,0", tomato: "255,99,71",
    skyblue: "135,206,235", lightblue: "173,216,230", steelblue: "70,130,180", darkblue: "0,0,139", darkgreen: "0,100,0",
    whitesmoke: "245,245,245", lightgray: "211,211,211", lightgrey: "211,211,211", darkgray: "169,169,169",
    darkgrey: "169,169,169", crimson: "220,20,60", coral: "255,127,80", beige: "245,245,220", ivory: "255,255,240",
    lavender: "230,230,250", indigo: "75,0,130", violet: "238,130,238", salmon: "250,128,114", khaki: "240,230,140" };
  // 書き方の違い（大文字、#fff と white など）をそろえる。
  function normalize(value) {
    return value.replace(/"([^"]*)"|'([^']*)'|[^"']+/g, (part, double, single) => {
      if (double !== undefined || single !== undefined) return `"${double ?? single}"`;
      return part.toLowerCase().replace(/\s+/g, " ").replace(/\s*,\s*/g, ", ").replace(/\(\s+/g, "(").replace(/\s+\)/g, ")")
        .replace(/#([0-9a-f]{8}|[0-9a-f]{6}|[0-9a-f]{3,4})\b/g, (_all, hex) => {
          const full = hex.length < 6 ? hex.replace(/./g, "$&$&") : hex;
          const n = [0, 2, 4, 6].map((k) => parseInt(full.slice(k, k + 2), 16));
          return full.length === 8 && n[3] !== 255 ? `rgba(${n[0]}, ${n[1]}, ${n[2]}, ${+(n[3] / 255).toFixed(3)})` : `rgb(${n[0]}, ${n[1]}, ${n[2]})`;
        })
        .replace(/rgba?\((\d+)[ ,]+(\d+)[ ,]+(\d+)(?:\s*[,/]\s*([\d.]+)(%?))?\)/g, (_all, r, g, b, a, percent) => {
          const alpha = a === undefined ? 1 : Number(a) / (percent ? 100 : 1);
          return alpha === 1 ? `rgb(${r}, ${g}, ${b})` : `rgba(${r}, ${g}, ${b}, ${alpha})`;
        })
        .replace(/(^|[ ,(])([a-z]+)(?=$|[ ,)])/g, (all, before, word) => (Object.hasOwn(COLORS, word) ? `${before}rgb(${COLORS[word].replace(/,/g, ", ")})` : all))
        .replace(/(^|[ ,(])(-?)0?(\.\d+)/g, "$1$20$3")
        .replace(/(^|[ ,(])-?0(px|r?em|%|vh|vw)(?=$|[ ,)])/g, "$10");
    }).trim();
  }
  const isColor = (value) => /^(rgba?|hsla?)\(.*\)$|^(transparent|currentcolor)$/.test(normalize(value));

  // かっこの外の空白で分ける。
  function words(value) {
    const list = [];
    let depth = 0, current = "";
    for (const ch of value) {
      if (ch === "(") depth++;
      if (ch === ")") depth--;
      if (/\s/.test(ch) && depth === 0) {
        if (current) list.push(current);
        current = "";
      } else current += ch;
    }
    if (current) list.push(current);
    return list;
  }

  // まとめて書くプロパティ（margin など）を、1つずつのプロパティに分ける。
  function expand(prop, value) {
    const out = [[prop, value]];
    const list = words(value);
    const sides = (make) => {
      const [t, r = t, b = t, l = r] = list;
      [["top", t], ["right", r], ["bottom", b], ["left", l]].forEach(([side, one]) => out.push([make(side), one]));
    };
    if (prop === "margin" || prop === "padding") {
      sides((side) => `${prop}-${side}`);
      out.push([`${prop}-inline`, list.length === 1 ? list[0] : list[1] === (list[3] ?? list[1]) ? list[1] : `${list[3]} ${list[1]}`]);
    } else if (prop === "margin-inline" || prop === "padding-inline") {
      const base = prop.split("-")[0];
      out.push([`${base}-left`, list[0]], [`${base}-right`, list[1] ?? list[0]]);
    } else if (prop === "margin-block" || prop === "padding-block") {
      const base = prop.split("-")[0];
      out.push([`${base}-top`, list[0]], [`${base}-bottom`, list[1] ?? list[0]]);
    } else if (prop === "gap") out.push(["row-gap", list[0]], ["column-gap", list[1] ?? list[0]]);
    else if (prop === "background") out.push(["background-color", list.find(isColor) ?? "transparent"]);
    else if (prop === "border" || prop === "outline") {
      const style = list.find((one) => /^(none|hidden|solid|dashed|dotted|double|groove|ridge|inset|outset|auto)$/i.test(one)) ?? "none";
      const width = list.find((one) => /^(-?[\d.]+[a-z]*|thin|medium|thick)$/i.test(one)) ?? "medium";
      out.push([`${prop}-style`, style], [`${prop}-width`, width], [`${prop}-color`, list.find(isColor) ?? "currentcolor"]);
    } else if (prop === "flex-flow") {
      out.push(["flex-direction", list.find((one) => /^(row|column)/i.test(one)) ?? "row"], ["flex-wrap", list.find((one) => /wrap/i.test(one)) ?? "nowrap"]);
    } else if (prop === "flex" && list.length === 1 && /^[\d.]+$/.test(value)) out.push(["flex-grow", value], ["flex-shrink", "1"], ["flex-basis", "0%"]);
    else if (prop === "overflow") out.push(["overflow-x", list[0]], ["overflow-y", list[1] ?? list[0]]);
    else if (prop === "list-style" && value.trim().toLowerCase() === "none") out.push(["list-style-type", "none"]);
    return out;
  }

  const INHERITED = new Set(["color", "cursor", "direction", "font", "font-family", "font-size", "font-style", "font-variant",
    "font-weight", "letter-spacing", "line-height", "list-style", "list-style-position", "list-style-type", "quotes",
    "text-align", "text-indent", "text-transform", "visibility", "white-space", "word-break", "overflow-wrap", "word-spacing"]);

  // 要素に直接当たった宣言のうち、勝ったものを {プロパティ: 値} で返す。
  function cascaded(el, rules, view, pseudoElement) {
    const winners = new Map();
    const put = (prop, value, weight) => {
      const now = winners.get(prop);
      if (now) {
        for (let k = 0; k < weight.length; k++) {
          if (weight[k] > now.weight[k]) break;
          if (weight[k] < now.weight[k]) return;
        }
      }
      winners.set(prop, { value, weight });
    };
    const states = view.states && view.states.length ? { names: view.states, element: view.stateElement || null } : null;
    for (const rule of rules) {
      if (!rule.media.every((query) => mediaMatches(query, view))) continue;
      const hits = parseSelector(rule.selector).filter((one) => one.pseudoElement === (pseudoElement || null) && matchParts(el, one.parts, states));
      if (!hits.length) continue;
      const best = hits.map((one) => one.specificity).sort((x, y) => compare(y, x))[0];
      rule.decls.forEach((decl, k) => {
        for (const [prop, value] of expand(decl.prop, decl.value)) put(prop, value, [decl.important ? 1 : 0, 0, ...best, rule.order, k]);
      });
    }
    if (!pseudoElement && el.hasAttribute("style")) {
      const inline = parseCss(`x{${el.getAttribute("style")}}`).rules[0];
      if (inline) {
        inline.decls.forEach((decl, k) => {
          for (const [prop, value] of expand(decl.prop, decl.value)) put(prop, value, [decl.important ? 1 : 0, 1, 0, 0, 0, 0, k]);
        });
      }
    }
    return winners;
  }

  // 要素に効いている値（書かれたとおりの値）。どこにも書かれていなければ null。親から受け継ぐものは親をたどる。
  function styleOf(el, prop, rules, view, pseudoElement) {
    const inherits = INHERITED.has(prop) || prop.startsWith("--");
    let value = null;
    for (let node = el; node; node = node.parentElement) {
      const found = cascaded(node, rules, view, node === el ? pseudoElement : null).get(prop);
      if (found) {
        const keyword = found.value.toLowerCase();
        if (keyword === "initial" || (keyword === "unset" && !inherits)) return null;
        if (keyword !== "inherit" && keyword !== "unset") {
          value = found.value;
          return resolveVars(value, node, rules, view, 0);
        }
      } else if (!inherits) return null;
    }
    return value;
  }
  function resolveVars(value, el, rules, view, depth) {
    if (depth > 10) return value;
    return value.replace(/var\(\s*(--[\w-]+)\s*(?:,\s*([^()]*(?:\([^()]*\)[^()]*)*))?\)/g, (all, name, fallback) => {
      const actual = styleOf(el, name, rules, view);
      return actual !== null ? actual : fallback !== undefined ? resolveVars(fallback.trim(), el, rules, view, depth + 1) : all;
    });
  }

  Object.assign(GC, { parseCss, parseSelector, matches, styleOf, normalizeCss: normalize, mediaMatches });
})(globalThis.GC ??= {});
