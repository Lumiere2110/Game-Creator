// ブラウザーの DOM のうち、教材で使う部分だけを作る。動きは実際のブラウザーに合わせる
// （tests/web/parity.html で、本物のブラウザーと同じ結果になるかを確かめている）。
(function (GC) {
  "use strict";

  const HTML = "http://www.w3.org/1999/xhtml";
  const S = Symbol("state"); // 要素の内側の状態を置く場所

  class DOMException extends Error {
    constructor(message, name = "Error") {
      super(message);
      Object.defineProperty(this, "name", { value: name, configurable: true });
    }
  }

  // GC.createWindow(木, 設定) は {document, window, exports} を返す。setting.log は console の出力を受け取る。
  function createWindow(tree, setting) {
    const log = setting.log;
    const reportError = setting.reportError;
    let active = null;

    // ---- イベント ----
    class Event {
      constructor(type, init = {}) {
        this[S] = { stop: false, stopNow: false, prevented: false, passive: false };
        this.type = String(type);
        this.bubbles = Boolean(init.bubbles);
        this.cancelable = Boolean(init.cancelable);
        this.target = null;
        this.currentTarget = null;
      }
      get defaultPrevented() { return this[S].prevented; }
      preventDefault() { if (this.cancelable) this[S].prevented = true; }
      stopPropagation() { this[S].stop = true; }
      stopImmediatePropagation() { this[S].stop = this[S].stopNow = true; }
    }
    class CustomEvent extends Event {
      constructor(type, init = {}) { super(type, init); this.detail = init.detail ?? null; }
    }
    class MouseEvent extends Event {}
    class SubmitEvent extends Event {
      constructor(type, init = {}) { super(type, init); this.submitter = init.submitter ?? null; }
    }
    class KeyboardEvent extends Event {
      constructor(type, init = {}) {
        super(type, init);
        this.key = init.key ?? "";
        this.code = init.code ?? "";
        this.shiftKey = Boolean(init.shiftKey);
        this.ctrlKey = Boolean(init.ctrlKey);
        this.altKey = Boolean(init.altKey);
        this.metaKey = Boolean(init.metaKey);
        this.repeat = Boolean(init.repeat);
      }
    }

    class EventTarget {
      constructor() { Object.defineProperty(this, S, { value: { listeners: [] }, enumerable: false }); }
      addEventListener(type, handler, options) {
        if (handler === null || handler === undefined) return;
        if (typeof handler !== "function" && typeof handler !== "object") {
          throw new TypeError("Failed to execute 'addEventListener' on 'EventTarget': parameter 2 is not of type 'Object'.");
        }
        const capture = typeof options === "boolean" ? options : Boolean(options?.capture);
        const once = typeof options === "object" && Boolean(options?.once);
        const list = this[S].listeners;
        if (!list.some((one) => one.type === String(type) && one.handler === handler && one.capture === capture)) {
          list.push({ type: String(type), handler, capture, once, removed: false });
        }
      }
      removeEventListener(type, handler, options) {
        const capture = typeof options === "boolean" ? options : Boolean(options?.capture);
        const list = this[S].listeners;
        const at = list.findIndex((one) => one.type === String(type) && one.handler === handler && one.capture === capture);
        if (at >= 0) list.splice(at, 1)[0].removed = true;
      }
      dispatchEvent(event) {
        if (!(event instanceof Event)) throw new TypeError("Failed to execute 'dispatchEvent' on 'EventTarget': parameter 1 is not of type 'Event'.");
        dispatch(this, event);
        return !event.defaultPrevented;
      }
    }
    function runListeners(target, event, capture) {
      event.currentTarget = target;
      const handlers = target[S].listeners.filter((one) => one.type === event.type && (capture === null || one.capture === capture));
      if (capture !== true && typeof target[S]["on" + event.type] === "function") {
        handlers.push({ handler: target[S]["on" + event.type], property: true });
      }
      for (const one of handlers) {
        if (one.removed) continue;
        if (event[S].stopNow) return;
        if (one.once) target.removeEventListener(one.type, one.handler, one.capture);
        try {
          const result = typeof one.handler === "function" ? one.handler.call(target, event) : one.handler.handleEvent(event);
          if (one.property && result === false) event.preventDefault();
        } catch (error) {
          reportError(error);
        }
      }
    }
    function dispatch(target, event) {
      event.target = target;
      const path = [];
      for (let node = target; node; node = node === document ? window : node[S].parent) path.push(node);
      for (let i = path.length - 1; i > 0 && !event[S].stop; i--) runListeners(path[i], event, true);
      if (!event[S].stop) runListeners(target, event, true);
      if (!event[S].stop) runListeners(target, event, false);
      if (event.bubbles) for (let i = 1; i < path.length && !event[S].stop; i++) runListeners(path[i], event, false);
      event.currentTarget = null;
    }

    // ---- 木の要素 ----
    class Node extends EventTarget {
      constructor() {
        super();
        this[S].parent = null;
        this[S].children = [];
      }
      get parentNode() { return this[S].parent; }
      get parentElement() { return this[S].parent instanceof Element ? this[S].parent : null; }
      get childNodes() { return list(this[S].children, NodeList); }
      get firstChild() { return this[S].children[0] ?? null; }
      get lastChild() { return this[S].children.at(-1) ?? null; }
      get nextSibling() { return sibling(this, 1, () => true); }
      get previousSibling() { return sibling(this, -1, () => true); }
      get isConnected() { return rootOf(this) === document; }
      get ownerDocument() { return this === document ? null : document; }
      hasChildNodes() { return this[S].children.length > 0; }
      contains(other) {
        for (let node = other; node; node = node[S].parent) if (node === this) return true;
        return false;
      }
      appendChild(child) { return this.insertBefore(child, null); }
      insertBefore(child, before) {
        if (!(child instanceof Node)) throw new TypeError("Failed to execute 'appendChild' on 'Node': parameter 1 is not of type 'Node'.");
        if (child.contains(this)) throw new DOMException("The new child element contains the parent.", "HierarchyRequestError");
        if (before && before[S].parent !== this) throw new DOMException("The node before which the new node is to be inserted is not a child of this node.", "NotFoundError");
        if (before === child) before = child.nextSibling;
        const nodes = child instanceof DocumentFragment ? [...child[S].children] : [child];
        for (const node of nodes) {
          detach(node);
          const siblings = this[S].children;
          siblings.splice(before ? siblings.indexOf(before) : siblings.length, 0, node);
          node[S].parent = this;
        }
        return child;
      }
      removeChild(child) {
        if (!(child instanceof Node)) throw new TypeError("Failed to execute 'removeChild' on 'Node': parameter 1 is not of type 'Node'.");
        if (child[S].parent !== this) throw new DOMException("The node to be removed is not a child of this node.", "NotFoundError");
        detach(child);
        return child;
      }
      replaceChild(next, old) {
        this.insertBefore(next, old);
        return this.removeChild(old);
      }
      remove() { detach(this); }
      before(...nodes) { const p = this[S].parent; if (p) nodes.forEach((one) => p.insertBefore(toNode(one), this)); }
      after(...nodes) { const p = this[S].parent, next = this.nextSibling; if (p) nodes.forEach((one) => p.insertBefore(toNode(one), next)); }
      replaceWith(...nodes) { this.before(...nodes); detach(this); }
      cloneNode(deep = false) { return clone(this, deep); }
    }
    function detach(node) {
      const parent = node[S].parent;
      if (!parent) return;
      parent[S].children.splice(parent[S].children.indexOf(node), 1);
      node[S].parent = null;
      if (active && node.contains(active)) active = null;
    }
    const rootOf = (node) => { while (node[S].parent) node = node[S].parent; return node; };
    function sibling(node, step, test) {
      const all = node[S].parent ? node[S].parent[S].children : [node];
      for (let i = all.indexOf(node) + step; i >= 0 && i < all.length; i += step) if (test(all[i])) return all[i];
      return null;
    }
    const toNode = (value) => (value instanceof Node ? value : new Text(String(value)));

    class NodeList extends Array {}
    class HTMLCollection extends Array {}
    // 配列そのものではないので、map や filter は使えないようにする（本物のブラウザーと同じ間違いに気づけるように）。
    for (const Kind of [NodeList, HTMLCollection]) {
      for (const name of Object.getOwnPropertyNames(Array.prototype)) {
        if (["length", "constructor", "entries", "keys", "values"].includes(name) || (name === "forEach" && Kind === NodeList)) continue;
        Object.defineProperty(Kind.prototype, name, { value: undefined, configurable: true, writable: true });
      }
      Kind.prototype.item = function (i) { return this[i] ?? null; };
    }
    function list(items, Kind) {
      const out = new Kind();
      for (let i = 0; i < items.length; i++) out[i] = items[i];
      return out;
    }

    class Text extends Node {
      constructor(text = "") { super(); this[S].text = String(text); }
      get nodeType() { return 3; }
      get nodeName() { return "#text"; }
      get textContent() { return this[S].text; }
      set textContent(value) { this[S].text = String(value ?? ""); }
      get data() { return this[S].text; }
      set data(value) { this[S].text = String(value); }
      get nodeValue() { return this[S].text; }
    }

    // Element・Document・DocumentFragment に共通のもの
    const parentMethods = {
      children: { get() { return list(elements(this), HTMLCollection); } },
      childElementCount: { get() { return elements(this).length; } },
      firstElementChild: { get() { return elements(this)[0] ?? null; } },
      lastElementChild: { get() { return elements(this).at(-1) ?? null; } },
      querySelector: { value(selector) { return query(this, "querySelector", selector, true)[0] ?? null; } },
      querySelectorAll: { value(selector) { return list(query(this, "querySelectorAll", selector, false), NodeList); } },
      getElementsByClassName: { value(names) {
        const wanted = String(names).split(/\s+/).filter(Boolean);
        return list(descendants(this).filter((el) => wanted.length && wanted.every((one) => el.classList.contains(one))), HTMLCollection);
      } },
      getElementsByTagName: { value(name) {
        const wanted = String(name).toLowerCase();
        return list(descendants(this).filter((el) => wanted === "*" || el.localName === wanted), HTMLCollection);
      } },
      append: { value(...nodes) { nodes.forEach((one) => this.appendChild(toNode(one))); } },
      prepend: { value(...nodes) { const first = this.firstChild; nodes.forEach((one) => this.insertBefore(toNode(one), first)); } },
      replaceChildren: { value(...nodes) { [...this[S].children].forEach(detach); nodes.forEach((one) => this.appendChild(toNode(one))); } },
    };
    const elements = (node) => node[S].children.filter((one) => one instanceof Element);
    function descendants(node, out = []) {
      for (const child of node[S].children) {
        if (child instanceof Element) {
          out.push(child);
          descendants(child, out);
        }
      }
      return out;
    }
    function query(root, method, selector, first) {
      const states = { names: active ? ["focus", "focus-visible"] : [], element: active };
      let test;
      try {
        GC.parseSelector(String(selector));
        test = (el) => GC.matches(el, String(selector), states);
      } catch {
        throw new DOMException(`Failed to execute '${method}': '${selector}' is not a valid selector.`, "SyntaxError");
      }
      const all = descendants(root);
      return first ? [all.find(test)].filter(Boolean) : all.filter(test);
    }

    class DOMTokenList {
      constructor(el) { Object.defineProperty(this, S, { value: el, enumerable: false }); }
      get length() { return tokens(this[S]).length; }
      get value() { return this[S].getAttribute("class") ?? ""; }
      contains(name) { return tokens(this[S]).includes(String(name)); }
      add(...names) { names.forEach(checkToken); setTokens(this[S], [...tokens(this[S]), ...names.map(String)]); }
      remove(...names) { names.forEach(checkToken); setTokens(this[S], tokens(this[S]).filter((one) => !names.map(String).includes(one))); }
      toggle(name, force) {
        checkToken(name);
        const want = force === undefined ? !this.contains(name) : Boolean(force);
        if (want) this.add(name); else this.remove(name);
        return want;
      }
      replace(from, to) {
        if (!this.contains(from)) return false;
        setTokens(this[S], tokens(this[S]).map((one) => (one === from ? String(to) : one)));
        return true;
      }
      item(i) { return tokens(this[S])[i] ?? null; }
      forEach(fn) { tokens(this[S]).forEach(fn); }
      [Symbol.iterator]() { return tokens(this[S])[Symbol.iterator](); }
      toString() { return this.value; }
    }
    const tokens = (el) => [...new Set((el.getAttribute("class") ?? "").split(/\s+/).filter(Boolean))];
    function setTokens(el, names) {
      const unique = [...new Set(names)];
      if (unique.length || el.hasAttribute("class")) el.setAttribute("class", unique.join(" "));
    }
    function checkToken(name) {
      if (String(name) === "") throw new DOMException("The token provided must not be empty.", "SyntaxError");
      if (/\s/.test(String(name))) throw new DOMException(`The token provided ('${name}') contains HTML space characters, which are not valid in tokens.`, "InvalidCharacterError");
    }

    const kebab = (name) => name.replace(/[A-Z]/g, (ch) => "-" + ch.toLowerCase());
    const camel = (name) => name.replace(/-([a-z])/g, (_all, ch) => ch.toUpperCase());
    function readStyle(el) {
      const rule = GC.parseCss(`x{${el.getAttribute("style") ?? ""}}`).rules[0];
      return new Map((rule ? rule.decls : []).map((decl) => [decl.prop, decl.value]));
    }
    function writeStyle(el, map) {
      if (map.size) el.setAttribute("style", [...map].map(([k, v]) => `${k}: ${v};`).join(" "));
      else if (el.hasAttribute("style")) el.setAttribute("style", "");
    }
    function styleProxy(el) {
      const api = {
        setProperty(name, value) {
          const map = readStyle(el);
          if (value === "" || value === null) map.delete(name); else map.set(name, String(value));
          writeStyle(el, map);
        },
        getPropertyValue(name) { return readStyle(el).get(name) ?? ""; },
        removeProperty(name) { const old = api.getPropertyValue(name); api.setProperty(name, ""); return old; },
      };
      return new Proxy({}, {
        get(_t, key) {
          if (typeof key !== "string") return undefined;
          if (Object.hasOwn(api, key)) return api[key];
          if (key === "cssText") return el.getAttribute("style") ?? "";
          return api.getPropertyValue(key === "cssFloat" ? "float" : kebab(key));
        },
        set(_t, key, value) {
          if (key === "cssText") el.setAttribute("style", String(value)); else api.setProperty(kebab(String(key)), value);
          return true;
        },
      });
    }
    function datasetProxy(el) {
      const attr = (key) => "data-" + kebab(String(key));
      return new Proxy({}, {
        get: (_t, key) => (typeof key === "string" ? el.getAttribute(attr(key)) ?? undefined : undefined),
        set: (_t, key, value) => { el.setAttribute(attr(key), String(value)); return true; },
        has: (_t, key) => el.hasAttribute(attr(key)),
        deleteProperty: (_t, key) => { el.removeAttribute(attr(key)); return true; },
        ownKeys: () => el.getAttributeNames().filter((one) => one.startsWith("data-")).map((one) => camel(one.slice(5))),
        getOwnPropertyDescriptor: (_t, key) => (el.hasAttribute(attr(key)) ? { value: el.getAttribute(attr(key)), enumerable: true, configurable: true, writable: true } : undefined),
      });
    }

    class Element extends Node {
      constructor(tag) {
        super();
        this[S].tag = tag;
        this[S].attrs = new Map();
      }
      get nodeType() { return 1; }
      get localName() { return this[S].tag; }
      get tagName() { return this[S].tag.toUpperCase(); }
      get nodeName() { return this.tagName; }
      get namespaceURI() { return HTML; }
      getAttribute(name) { return this[S].attrs.get(String(name).toLowerCase()) ?? null; }
      hasAttribute(name) { return this[S].attrs.has(String(name).toLowerCase()); }
      getAttributeNames() { return [...this[S].attrs.keys()]; }
      setAttribute(name, value) {
        const key = String(name).toLowerCase();
        if (!/^[^\s"'<>/=]+$/.test(key)) throw new DOMException(`Failed to execute 'setAttribute' on 'Element': '${name}' is not a valid attribute name.`, "InvalidCharacterError");
        this[S].attrs.set(key, String(value));
      }
      removeAttribute(name) { this[S].attrs.delete(String(name).toLowerCase()); }
      toggleAttribute(name, force) {
        const want = force === undefined ? !this.hasAttribute(name) : Boolean(force);
        if (!want) this.removeAttribute(name); else if (!this.hasAttribute(name)) this.setAttribute(name, "");
        return want;
      }
      get classList() { return (this[S].classList ??= new DOMTokenList(this)); }
      get className() { return this.getAttribute("class") ?? ""; }
      set className(value) { this.setAttribute("class", value); }
      get style() { return (this[S].style ??= styleProxy(this)); }
      set style(value) { this.setAttribute("style", value); }
      get dataset() { return (this[S].dataset ??= datasetProxy(this)); }
      get textContent() { return textOf(this); }
      set textContent(value) { this.replaceChildren(...(value === null || value === undefined || value === "" ? [] : [String(value)])); }
      get innerText() { return textOf(this); }
      set innerText(value) { this.textContent = value; }
      get innerHTML() { return this[S].children.map(serialize).join(""); }
      set innerHTML(value) {
        this.replaceChildren(...GC.parseHtml(String(value ?? ""), { fragment: true }).doc.children.map(build).filter(Boolean));
      }
      get outerHTML() { return serialize(this); }
      insertAdjacentHTML(where, html) {
        const nodes = GC.parseHtml(String(html), { fragment: true }).doc.children.map(build).filter(Boolean);
        this.insertNodes(where, nodes);
      }
      insertAdjacentElement(where, el) { this.insertNodes(where, [el]); return el; }
      insertAdjacentText(where, text) { this.insertNodes(where, [new Text(text)]); }
      get nextElementSibling() { return sibling(this, 1, (one) => one instanceof Element); }
      get previousElementSibling() { return sibling(this, -1, (one) => one instanceof Element); }
      matches(selector) {
        try {
          return GC.matches(this, String(selector), { names: active ? ["focus", "focus-visible"] : [], element: active });
        } catch {
          throw new DOMException(`Failed to execute 'matches': '${selector}' is not a valid selector.`, "SyntaxError");
        }
      }
      closest(selector) {
        for (let el = this; el; el = el.parentElement) if (el.matches(selector)) return el;
        return null;
      }
      get hidden() { return this.hasAttribute("hidden"); }
      set hidden(value) { this.toggleAttribute("hidden", Boolean(value)); }
      get tabIndex() { return this.hasAttribute("tabindex") ? Number(this.getAttribute("tabindex")) : focusable(this) ? 0 : -1; }
      set tabIndex(value) { this.setAttribute("tabindex", value); }
      focus() {
        if (active === this || !focusable(this) || !this.isConnected) return;
        const old = active;
        active = this;
        if (old) fireFocus(old, "blur", "focusout");
        fireFocus(this, "focus", "focusin");
      }
      blur() {
        if (active !== this) return;
        active = null;
        fireFocus(this, "blur", "focusout");
      }
      click() { if (!isDisabled(this)) activate(this); }
      scrollIntoView() {}
    }
    Element.prototype.insertNodes = function (where, nodes) {
      const spot = String(where).toLowerCase();
      if (spot === "beforeend") this.append(...nodes);
      else if (spot === "afterbegin") this.prepend(...nodes);
      else if (spot === "beforebegin") this.before(...nodes);
      else if (spot === "afterend") this.after(...nodes);
      else throw new DOMException(`The value provided ('${where}') is not one of 'beforebegin', 'afterbegin', 'beforeend', or 'afterend'.`, "SyntaxError");
    };
    Object.defineProperty(Element.prototype, "insertNodes", { enumerable: false });
    const textOf = (node) => (node instanceof Text ? node[S].text : node[S].children.map(textOf).join(""));
    const fireFocus = (el, type, bubbling) => {
      dispatch(el, new Event(type));
      dispatch(el, new Event(bubbling, { bubbles: true }));
    };
    const isDisabled = (el) => ["button", "input", "select", "textarea"].includes(el.localName) && el.matches(":disabled");
    const focusable = (el) => el.hasAttribute("tabindex") || (el.localName === "a" ? el.hasAttribute("href")
      : ["button", "input", "select", "textarea", "summary"].includes(el.localName) && !isDisabled(el) && el.getAttribute("type") !== "hidden");

    // 属性と同じ名前で読み書きできるもの
    const REFLECT = { id: "id", title: "title", lang: "lang", href: "href", src: "src", alt: "alt", name: "name", placeholder: "placeholder",
      htmlFor: "for", rel: "rel", target: "target", min: "min", max: "max", step: "step", action: "action", method: "method", role: "role" };
    for (const [prop, attr] of Object.entries(REFLECT)) {
      Object.defineProperty(Element.prototype, prop, { configurable: true, get() { return this.getAttribute(attr) ?? ""; }, set(value) { this.setAttribute(attr, value); } });
    }
    for (const name of ["disabled", "required", "readOnly", "multiple", "open", "noValidate", "autofocus"]) {
      Object.defineProperty(Element.prototype, name, { configurable: true, get() { return this.hasAttribute(name); }, set(value) { this.toggleAttribute(name, Boolean(value)); } });
    }
    for (const name of ["Expanded", "Pressed", "Label", "Hidden", "Live", "Current", "Checked", "Selected", "Controls", "Describedby", "Invalid"]) {
      Object.defineProperty(Element.prototype, "aria" + name, { configurable: true, get() { return this.getAttribute("aria-" + name.toLowerCase()); }, set(value) { if (value === null) this.removeAttribute("aria-" + name.toLowerCase()); else this.setAttribute("aria-" + name.toLowerCase(), value); } });
    }
    Object.defineProperty(Element.prototype, "type", { configurable: true,
      get() { const value = (this.getAttribute("type") ?? "").toLowerCase(); return this.localName === "button" ? (["button", "reset"].includes(value) ? value : "submit") : this.localName === "input" ? value || "text" : this.localName === "textarea" ? "textarea" : value; },
      set(value) { this.setAttribute("type", value); } });
    // 入力欄の値。type="checkbox" などでは、value は属性そのもの。
    Object.defineProperty(Element.prototype, "value", { configurable: true,
      get() {
        switch (this.localName) {
          case "input":
            if (["checkbox", "radio"].includes(this.type)) return this.getAttribute("value") ?? "on";
            if (["submit", "button", "reset", "hidden"].includes(this.type)) return this.getAttribute("value") ?? "";
            return this[S].value ?? this.getAttribute("value") ?? "";
          case "textarea": return this[S].value ?? textOf(this);
          case "select": { const one = selectedOption(this); return one ? one.value : ""; }
          case "option": return this.getAttribute("value") ?? textOf(this).trim().replace(/\s+/g, " ");
          case "button": case "data": return this.getAttribute("value") ?? "";
          default: return this[S].plainValue;
        }
      },
      set(value) {
        const text = String(value ?? "");
        if (this.localName === "select") {
          const options = this.querySelectorAll("option");
          options.forEach((one) => { one[S].selected = false; });
          const found = [...options].find((one) => one.value === text);
          this[S].none = !found;
          if (found) found[S].selected = true;
        } else if (this.localName === "textarea" || (this.localName === "input" && !["checkbox", "radio", "submit", "button", "reset", "hidden"].includes(this.type))) {
          this[S].value = this.type === "number" && text !== "" && !/^-?(\d+\.?\d*|\.\d+)(e[+-]?\d+)?$/i.test(text) ? "" : text;
        } else if (["input", "option", "button", "data"].includes(this.localName)) this.setAttribute("value", text);
        else this[S].plainValue = value; // 値のない要素では、ただのプロパティになる
      } });
    const selectedOption = (select) => {
      if (select[S].none) return null;
      const options = [...select.querySelectorAll("option")];
      return options.findLast((one) => one[S].selected) ?? options.findLast((one) => one[S].selected === undefined && one.hasAttribute("selected")) ?? options.find((one) => !one.hasAttribute("disabled")) ?? null;
    };
    Object.defineProperty(Element.prototype, "valueAsNumber", { configurable: true, get() { return this.value === "" ? NaN : Number(this.value); } });
    Object.defineProperty(Element.prototype, "checked", { configurable: true,
      get() { return this.localName === "input" ? this[S].checked ?? this.hasAttribute("checked") : undefined; },
      set(value) {
        this[S].checked = Boolean(value);
        if (value && this.type === "radio") radioGroup(this).forEach((one) => { if (one !== this) one[S].checked = false; });
      } });
    Object.defineProperty(Element.prototype, "selected", { configurable: true,
      get() { if (this.localName !== "option") return undefined; const select = this.closest("select"); return select ? selectedOption(select) === this : this.hasAttribute("selected"); },
      set(value) { const select = this.closest("select"); if (select && value) select.value = this.value; else this[S].selected = Boolean(value); } });
    Object.defineProperty(Element.prototype, "options", { configurable: true, get() { return this.localName === "select" ? this.querySelectorAll("option") : undefined; } });
    Object.defineProperty(Element.prototype, "form", { configurable: true, get() { return formOf(this); } });
    Object.defineProperty(Element.prototype, "elements", { configurable: true, get() {
      if (this.localName !== "form") return undefined;
      const all = list(descendants(document).filter((el) => ["button", "input", "select", "textarea", "fieldset", "output"].includes(el.localName) && formOf(el) === this), HTMLCollection);
      [...all].reverse().forEach((el) => { for (const key of [el.getAttribute("name"), el.id]) if (key && !(key in all)) all[key] = el; });
      return all;
    } });
    const radioGroup = (el) => [...rootOf(el).querySelectorAll('input[type="radio"]')].filter((one) => one.name !== "" && one.name === el.name && formOf(one) === formOf(el));
    const formOf = (el) => (el.hasAttribute("form") ? document.getElementById(el.getAttribute("form")) : el.closest("form"));

    // ---- 入力の確かめ（required など） ----
    function validity(el) {
      const value = el.value;
      if (isDisabled(el) || el.hasAttribute("readonly") || ["submit", "button", "reset", "hidden"].includes(el.type)) return true;
      if (el.hasAttribute("required")) {
        if (el.type === "checkbox") { if (!el.checked) return false; }
        else if (el.type === "radio") { if (!radioGroup(el).some((one) => one.checked) && !el.checked) return false; }
        else if (value === "") return false;
      }
      if (value === "" || value === undefined) return true;
      if (el.type === "email" && !/^[\w.!#$%&'*+/=?^`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)*$/.test(value)) return false;
      if (el.type === "number" && ((el.min !== "" && Number(value) < Number(el.min)) || (el.max !== "" && Number(value) > Number(el.max)))) return false;
      if (el.hasAttribute("pattern") && el.localName === "input" && !new RegExp(`^(?:${el.getAttribute("pattern")})$`, "v").test(value)) return false;
      return true;
    }
    Element.prototype.checkValidity = function () {
      const targets = this.localName === "form" ? [...this.elements] : [this];
      return targets.filter((el) => ["input", "select", "textarea"].includes(el.localName) && !validity(el))
        .map((el) => dispatch(el, new Event("invalid", { cancelable: true }))).length === 0;
    };
    Element.prototype.reportValidity = function () { return this.checkValidity(); };
    Element.prototype.requestSubmit = function (submitter = null) {
      if (!this.hasAttribute("novalidate") && !this.checkValidity()) return;
      const event = new SubmitEvent("submit", { bubbles: true, cancelable: true, submitter });
      dispatch(this, event);
      if (!event.defaultPrevented) setting.onNavigate("submit");
    };
    Element.prototype.reset = function () {
      for (const el of this.elements) {
        delete el[S].value;
        delete el[S].checked;
        delete el[S].none;
        if (el.localName === "select") el.querySelectorAll("option").forEach((one) => { delete one[S].selected; });
      }
      dispatch(this, new Event("reset", { bubbles: true, cancelable: true }));
    };

    // クリックしたときの、要素ごとの動き
    function activate(el) {
      const box = el.localName === "input" && ["checkbox", "radio"].includes(el.type);
      const before = box ? el.checked : null;
      const group = box && el.type === "radio" ? radioGroup(el).map((one) => [one, one.checked]) : [];
      if (box) el.checked = el.type === "radio" ? true : !before;
      const event = new MouseEvent("click", { bubbles: true, cancelable: true });
      dispatch(el, event);
      if (event.defaultPrevented) {
        if (box) {
          el[S].checked = before;
          group.forEach(([one, checked]) => { one[S].checked = checked; });
        }
        return;
      }
      if (box) {
        if (el.checked !== before) {
          dispatch(el, new Event("input", { bubbles: true }));
          dispatch(el, new Event("change", { bubbles: true }));
        }
        return;
      }
      const target = el.closest("a[href], button, label, summary, input");
      if (!target || isDisabled(target)) return;
      if (target.localName === "label") {
        const id = target.getAttribute("for");
        const control = id !== null ? document.getElementById(id) : target.querySelector("input, select, textarea, button");
        if (control && !control.contains(el)) {
          if (["checkbox", "radio", "submit", "button", "reset"].includes(control.type)) control.click();
          else control.focus();
        }
      } else if (target.localName === "summary") {
        const details = target.parentElement;
        if (details && details.localName === "details") details.toggleAttribute("open");
      } else if (target.localName === "a") {
        const href = target.getAttribute("href");
        if (!href.startsWith("#")) setting.onNavigate("link", href);
      } else {
        const form = formOf(target);
        if (form && target.type === "submit") form.requestSubmit(target);
        else if (form && target.type === "reset") form.reset();
      }
    }

    class DocumentFragment extends Node {
      get nodeType() { return 11; }
      get textContent() { return textOf(this); }
    }
    class Document extends Node {
      get nodeType() { return 9; }
      get documentElement() { return elements(this)[0] ?? null; }
      get head() { return elements(this.documentElement ?? this).find((el) => el.localName === "head") ?? null; }
      get body() { return elements(this.documentElement ?? this).find((el) => el.localName === "body") ?? null; }
      get title() { return (this.querySelector("title")?.textContent ?? "").trim().replace(/\s+/g, " "); }
      set title(value) {
        let el = this.querySelector("title");
        if (!el && this.head) el = this.head.appendChild(new Element("title"));
        if (el) el.textContent = value;
      }
      get activeElement() { return active ?? this.body; }
      get readyState() { return setting.readyState(); }
      get forms() { return this.querySelectorAll("form"); }
      getElementById(id) { return descendants(this).find((el) => el.getAttribute("id") === String(id) && id !== "") ?? null; }
      createElement(tag) {
        if (!/^[A-Za-z][^\s/>]*$/.test(String(tag))) throw new DOMException(`Failed to execute 'createElement' on 'Document': The tag name provided ('${tag}') is not a valid name.`, "InvalidCharacterError");
        return new Element(String(tag).toLowerCase());
      }
      createTextNode(text) { return new Text(text); }
      createDocumentFragment() { return new DocumentFragment(); }
    }
    for (const Kind of [Element, Document, DocumentFragment]) Object.defineProperties(Kind.prototype, parentMethods);
    for (const type of ["click", "input", "change", "submit", "keydown", "keyup", "focus", "blur", "load", "reset"]) {
      const on = { configurable: true, get() { return this[S]["on" + type] ?? null; }, set(value) { this[S]["on" + type] = typeof value === "function" ? value : null; } };
      Object.defineProperty(Node.prototype, "on" + type, on);
    }

    // ---- 木と文字の行き来 ----
    function build(data) {
      if (data.type === "text") return new Text(data.text);
      if (data.type !== "element") return null;
      const el = new Element(data.tag);
      for (const [name, value] of data.attrs) el[S].attrs.set(name, value);
      if (data.state) Object.assign(el[S], data.state);
      for (const child of data.children) {
        const node = build(child);
        if (node) {
          el[S].children.push(node);
          node[S].parent = el;
        }
      }
      return el;
    }
    function clone(node, deep) {
      if (node instanceof Text) return new Text(node[S].text);
      const copy = node instanceof DocumentFragment ? new DocumentFragment() : new Element(node.localName);
      if (node instanceof Element) node[S].attrs.forEach((value, name) => copy[S].attrs.set(name, value));
      if (deep) node[S].children.forEach((child) => copy.appendChild(clone(child, true)));
      return copy;
    }
    const escapeText = (text) => text.replace(/&/g, "&amp;").replace(/\u00a0/g, "&nbsp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    function serialize(node) {
      if (node instanceof Text) return ["script", "style"].includes(node[S].parent?.localName) ? node[S].text : escapeText(node[S].text);
      const attrs = [...node[S].attrs].map(([k, v]) => ` ${k}="${v.replace(/&/g, "&amp;").replace(/\u00a0/g, "&nbsp;").replace(/"/g, "&quot;")}"`).join("");
      return `<${node.localName}${attrs}>` + (GC.VOID_ELEMENTS.has(node.localName) ? "" : node[S].children.map(serialize).join("") + `</${node.localName}>`);
    }
    // 採点側に渡すために、今の状態を木に書き出す。
    function dump(node) {
      if (node instanceof Text) return { type: "text", text: node[S].text };
      const state = {};
      for (const key of ["value", "checked", "selected", "none"]) if (node[S][key] !== undefined) state[key] = node[S][key];
      return { type: "element", tag: node.localName, attrs: [...node[S].attrs], state, focused: node === active, children: node[S].children.map(dump) };
    }

    // ---- window ----
    const document = new Document();
    for (const child of tree.children) {
      const node = build(child);
      if (node) document.appendChild(node);
    }
    (function restoreFocus(node, data) {
      data.children.filter((one) => one.type !== "comment").forEach((one, i) => {
        if (one.focused) active = node[S].children[i];
        if (one.type === "element") restoreFocus(node[S].children[i], one);
      });
    })(document, tree);

    const timers = new Map();
    let now = 0;
    let timerId = 0;
    const addTimer = (repeat) => (fn, delay = 0, ...args) => {
      if (typeof fn !== "function") throw new TypeError("setTimeout には関数を渡してください");
      const wait = Math.max(repeat ? 1 : 0, Number(delay) || 0);
      timers.set(++timerId, { fn, args, at: now + wait, every: repeat ? wait : null, id: timerId });
      return timerId;
    };
    // ms ミリ秒が過ぎたことにして、時間が来たものを順に呼ぶ。
    function advance(ms) {
      const end = now + ms;
      for (let count = 0; count < 10000; count++) {
        let next = null;
        for (const one of timers.values()) if (one.at <= end && (!next || one.at < next.at)) next = one;
        if (!next) break;
        now = Math.max(now, next.at);
        if (next.every === null) timers.delete(next.id); else next.at += next.every;
        try {
          next.fn(...next.args);
        } catch (error) {
          reportError(error);
        }
      }
      now = end;
    }

    const windowTarget = setting.global;
    Object.defineProperty(windowTarget, S, { value: { listeners: [], parent: null }, enumerable: false });
    for (const name of ["addEventListener", "removeEventListener", "dispatchEvent"]) {
      Object.defineProperty(windowTarget, name, { value: EventTarget.prototype[name].bind(windowTarget), writable: true, configurable: true });
    }
    const window = windowTarget;
    const counters = new Map();
    const print = (...args) => log(args.map((one) => (typeof one === "string" ? one : inspect(one))).join(" "));
    const console = {
      log: print, info: print, debug: print, warn: print, error: print,
      table: print,
      count(label = "default") { counters.set(label, (counters.get(label) ?? 0) + 1); print(`${label}: ${counters.get(label)}`); },
      assert(ok, ...args) { if (!ok) print("Assertion failed:", ...args); },
    };
    function inspect(value, depth = 0, seen = []) {
      if (typeof value === "string") return depth ? `'${value}'` : value;
      if (typeof value === "bigint") return `${value}n`;
      if (Object.is(value, -0)) return "-0";
      if (value === null || ["undefined", "number", "boolean", "symbol"].includes(typeof value)) return String(value);
      if (typeof value === "function") return /^class\b/.test(Function.prototype.toString.call(value)) ? `class ${value.name}` : `ƒ ${value.name || "(名前なし)"}`;
      if (value instanceof Error) return `${value.name}: ${value.message}`;
      if (value instanceof Element) return `<${value.localName}${value.id ? ` id="${value.id}"` : ""}>`;
      if (value instanceof Text) return `"${value.data}"`;
      if (value === document) return "#document";
      if (value === window) return "Window";
      if (seen.includes(value)) return "[循環]";
      if (depth > 3) return Array.isArray(value) ? "[…]" : "{…}";
      const inner = [...seen, value];
      const show = (one) => inspect(one, depth + 1, inner);
      if (value instanceof NodeList || value instanceof HTMLCollection) return `${value.constructor.name} [${Array.from({ length: value.length }, (_v, i) => show(value[i])).join(", ")}]`;
      if (Array.isArray(value)) return `[${Array.from(value, show).join(", ")}]`;
      if (value instanceof Map) return `Map {${[...value].map(([k, v]) => `${show(k)} => ${show(v)}`).join(", ")}}`;
      if (value instanceof Set) return `Set {${[...value].map(show).join(", ")}}`;
      if (value instanceof Date) return value.toISOString();
      if (value instanceof Event) return `${value.constructor.name} {type: '${value.type}'}`;
      const name = value.constructor?.name;
      return `${name && name !== "Object" ? name + " " : ""}{${Object.entries(value).map(([k, v]) => `${k}: ${show(v)}`).join(", ")}}`;
    }

    const globals = { document, console, Event, CustomEvent, MouseEvent, KeyboardEvent, SubmitEvent, EventTarget, Node, Element, HTMLElement: Element,
      Text, NodeList, HTMLCollection, DocumentFragment, DOMException,
      setTimeout: addTimer(false), setInterval: addTimer(true),
      clearTimeout: (id) => { timers.delete(id); }, clearInterval: (id) => { timers.delete(id); } };

    return {
      document, globals, advance, inspect,
      dump: () => ({ children: document[S].children.map(dump) }),
      fire: (type) => dispatch(type === "load" ? window : document, new Event(type, { bubbles: type !== "load" })),
      // 利用者の操作
      click: (el) => { if (!isDisabled(el)) { if (focusable(el)) el.focus(); activate(el); } },
      input(el, value) {
        el.focus();
        if (el.localName === "select") el.value = value; else el.value = String(value);
        dispatch(el, new Event("input", { bubbles: true }));
        dispatch(el, new Event("change", { bubbles: true }));
      },
      key(el, key) {
        const init = { key, bubbles: true, cancelable: true };
        el.focus();
        const down = new KeyboardEvent("keydown", init);
        dispatch(el, down);
        if (!down.defaultPrevented) {
          if (["button", "summary"].includes(el.localName) && [" ", "Enter"].includes(key)) el.click();
          else if (el.localName === "a" && key === "Enter") el.click();
          else if (el.localName === "input" && key === "Enter" && formOf(el)) {
            const submit = [...formOf(el).elements].find((one) => one.type === "submit");
            if (submit) submit.click(); else formOf(el).requestSubmit();
          }
        }
        dispatch(el, new KeyboardEvent("keyup", init));
      },
      // <script> の時点ではまだ読まれていない、後ろの部分を外す。戻り値を呼ぶと元に戻る。
      hideAfter(el) {
        const hidden = [];
        for (let node = el; node[S].parent; node = node[S].parent) {
          const siblings = node[S].parent[S].children;
          const later = siblings.splice(siblings.indexOf(node) + 1);
          later.forEach((one) => { one[S].parent = null; });
          hidden.push([node[S].parent, later]);
        }
        return () => hidden.forEach(([parent, later]) => later.forEach((one) => parent.appendChild(one)));
      },
    };
  }

  GC.createWindow = createWindow;
})(globalThis.GC ??= {});
