(() => {
  if (window !== window.top || !["http:", "https:"].includes(location.protocol)) return;
  // An already open tab may still have the previous extension's pan listener.
  if (globalThis.lianCursorImageGrip?.enabled || globalThis.lianMouseImageGrip?.enabled) return;
  const hands = globalThis.lianCursorHands;
  const token = "data-lian-pan-" + crypto.getRandomValues(new Uint32Array(1))[0].toString(36);
  const origin = location.origin;

  function attach(w) {
    const doc = w.document;
    const events = new AbortController();
    const opts = {capture: true, passive: true, signal: events.signal};
    const sheet = new w.CSSStyleSheet();
    const imageSet = w.CSS.supports("cursor", 'image-set(url("data:,") 1x) 0 0, grab') ?
      "image-set" : "-webkit-image-set";
    const roots = new Set(), marks = new Map(), frames = new Map(), inline = new Map();
    const observedShadowFrames = new WeakSet();
    const cursorCSS = {};
    let position = null, eventTarget = null, held = null, captured = null;
    let queued = 0, density = 0, observed = [];
    const mutations = new w.MutationObserver(records => {
      if (records.some(r => r.attributeName !== token)) schedule();
    });

    function refreshSheet() {
      const scale = Math.max(80 / 120, w.devicePixelRatio || 1);
      if (scale === density) return;
      density = scale;
      const x = Math.round(hands.x/scale), y = Math.round(hands.y/scale);
      sheet.replaceSync(["grab", "grabbing"].map(role => {
        const url = role === "grab" ? hands.open : hands.closed;
        cursorCSS[role] = imageSet+'(url("'+url+'") '+scale+'x) '+x+' '+y+', '+role;
        return ':is(#unused-lian-a#unused-lian-b,['+token+'="'+role+'"]){cursor:'+cursorCSS[role]+' !important}';
      }).join("\n"));
    }
    function rootFor(el) {
      const root = el.getRootNode();
      if (!roots.has(root)) {
        root.adoptedStyleSheets = [...root.adoptedStyleSheets, sheet];
        roots.add(root);
      }
    }
    function releaseInline() {
      for (const [el, saved] of inline) {
        if (el.style.getPropertyValue("cursor") === saved.applied &&
            el.style.getPropertyPriority("cursor") === "important") {
          el.style.setProperty("cursor", saved.original, "important");
        }
      }
      inline.clear();
    }
    function setMarks(next) {
      releaseInline();
      for (const el of marks.keys()) if (!next.has(el)) el.removeAttribute(token);
      for (const [el, role] of next) {
        rootFor(el);
        if (el.getAttribute(token) !== role) el.setAttribute(token, role);
        // Inline !important wins over author stylesheets. Preserve its exact
        // value, including a CSS variable, and respect later site-side writes.
        if (el.style?.getPropertyPriority("cursor") === "important" && roleOf(el)) {
          const original = el.style.getPropertyValue("cursor");
          el.style.setProperty("cursor", cursorCSS[role], "important");
          inline.set(el, {original, applied:el.style.getPropertyValue("cursor")});
        }
      }
      marks.clear();
      for (const [el, role] of next) marks.set(el, role);
      for (const root of roots) {
        if (root.host && !root.host.isConnected) {
          root.adoptedStyleSheets = root.adoptedStyleSheets.filter(s => s !== sheet);
          roots.delete(root);
        }
      }
      mutations.takeRecords();
    }
    function roleOf(el) {
      if (!el?.isConnected) return null;
      const css = w.getComputedStyle(el).cursor;
      if (css === "grab" || css === "-webkit-grab") return "grab";
      if (css === "grabbing" || css === "-webkit-grabbing") return "grabbing";
      return null;
    }
    function readNative(fn) {
      // Suspend only our own rules, so changes to a viewer's class, inline
      // cursor or inherited cursor remain observable while the skin is active.
      releaseInline();
      if (!marks.size) return fn();
      sheet.disabled = true;
      try {return fn();} finally {sheet.disabled = false;}
    }
    function targetAtPointer() {
      let el = position ? doc.elementFromPoint(position.x, position.y) : null;
      if (!el && !position) {
        const hovered = doc.querySelectorAll(":hover"); el = hovered[hovered.length-1];
      }
      while (el?.shadowRoot) {
        const inner = position ? el.shadowRoot.elementFromPoint(position.x, position.y) :
          [...el.shadowRoot.querySelectorAll(":hover")].pop();
        if (!inner || inner === el) break;
        el = inner;
      }
      return el;
    }
    function watch(...elements) {
      const path = [];
      for (let el of elements) {
        while (el && !path.includes(el)) {
          path.push(el);
          if (el.nodeType === 11 && el.host && !observedShadowFrames.has(el)) {
            observedShadowFrames.add(el);
            frameChanges.observe(el, {childList:true, subtree:true});
            findFrames(el);
          }
          el = el.parentElement || (el.parentNode?.host ? el.parentNode : el.host);
        }
      }
      if (path.length === observed.length && path.every((el,i) => el === observed[i])) return;
      mutations.disconnect(); observed = path;
      for (const el of path) mutations.observe(el, {attributes:true, childList:true});
    }
    function render() {
      queued = 0;
      if (doc.hidden) {setMarks(new Map()); return;}
      refreshSheet();
      const hit = targetAtPointer(), next = new Map();
      if (held && !held.origin.isConnected) held = captured = null;
      const capture = captured?.isConnected && held ? captured : null;
      watch(hit, capture, held?.origin);
      readNative(() => {
        const natural = roleOf(hit);
        const locked = capture && (roleOf(capture) || roleOf(held.origin));
        if (natural) next.set(hit, held ? "grabbing" : natural);
        if (locked) {
          next.set(capture, "grabbing");
          if (hit) next.set(hit, "grabbing");
        }
      });
      setMarks(next);
    }
    function schedule() {
      if (!queued && !doc.hidden) queued = w.requestAnimationFrame(render);
    }
    function clear() {
      if (queued) w.cancelAnimationFrame(queued);
      queued = 0; held = captured = position = eventTarget = null;
      watch(); setMarks(new Map());
    }
    function point(e) {
      position = {x:e.clientX, y:e.clientY};
      const el = e.composedPath().find(node => node.nodeType === 1);
      if (eventTarget !== el || held) schedule();
      eventTarget = el;
      return el;
    }
    w.addEventListener("pointerover", e => {if (e.pointerType !== "touch") {point(e); schedule();}}, opts);
    w.addEventListener("pointermove", e => {
      if (e.pointerType === "touch") return;
      if (held && e.pointerId === held.id && !(e.buttons & 1)) {held = captured = null; schedule();}
      point(e);
    }, opts);
    w.addEventListener("pointerdown", e => {
      if (!e.isPrimary || e.button !== 0 || e.pointerType === "touch") return;
      const target = point(e);
      if (readNative(() => roleOf(target)) === "grab") held = {id:e.pointerId, origin:target};
      schedule();
    }, opts);
    w.addEventListener("gotpointercapture", e => {
      if (held?.id === e.pointerId) {captured = point(e); schedule();}
    }, opts);
    w.addEventListener("lostpointercapture", e => {
      if (held?.id === e.pointerId) {captured = null; if (!(e.buttons & 1)) held = null; schedule();}
    }, opts);
    w.addEventListener("pointerup", e => {
      if (e.pointerType !== "touch" && e.button === 0) {held = captured = null; point(e); schedule();}
    }, opts);
    w.addEventListener("pointercancel", clear, opts);
    w.addEventListener("pointerout", e => {
      if (!e.relatedTarget && !captured) clear();
    }, opts);
    w.addEventListener("blur", e => {if (e.target === w) clear();}, opts);
    w.addEventListener("pagehide", clear, opts);
    doc.addEventListener("visibilitychange", () => {if (doc.hidden) clear(); else schedule();}, opts);
    for (const name of ["fullscreenchange", "transitionend", "animationend", "dblclick", "wheel", "resize", "pageshow"]) {
      w.addEventListener(name, schedule, opts);
    }
    const sig = events.signal;
    function watchDensity() {
      const media = w.matchMedia("(resolution: "+w.devicePixelRatio+"dppx)");
      media.addEventListener("change", () => {schedule(); watchDensity();}, {once:true, signal:sig});
    }
    watchDensity();

    function addFrame(frame) {
      if (frames.has(frame)) return;
      const record = {};
      const load = () => {
        let child;
        try {
          const url = frame.contentWindow.location;
          if (url.origin === origin || url.protocol === "about:") child = frame.contentDocument;
        } catch { /* Cross-origin and sandboxed frames keep their own cursors. */ }
        if (record.doc === child) return;
        record.stop?.(); record.doc = child; record.stop = child ? attach(child.defaultView) : null;
      };
      frames.set(frame, record); record.load = load;
      frame.addEventListener("load", load); load();
    }
    function removeFrame(frame, record) {
      frame.removeEventListener("load", record.load); record.stop?.(); frames.delete(frame);
    }
    function findFrames(node) {
      if (node.nodeType === 1 && node.matches("iframe,frame")) addFrame(node);
      if (node.childElementCount) for (const frame of node.querySelectorAll("iframe,frame")) addFrame(frame);
    }
    const frameChanges = new w.MutationObserver(records => {
      for (const [f, record] of frames) if (!f.isConnected) removeFrame(f, record);
      for (const r of records) for (const node of r.addedNodes) findFrames(node);
    });
    frameChanges.observe(doc, {childList:true, subtree:true});
    findFrames(doc); schedule();
    return () => {
      events.abort(); frameChanges.disconnect(); clear();
      for (const [f, record] of frames) removeFrame(f, record);
      for (const root of roots) root.adoptedStyleSheets = root.adoptedStyleSheets.filter(s => s !== sheet);
      roots.clear();
    };
  }
  const detach = attach(window);
  function stop() {
    detach(); chrome.runtime.onMessage.removeListener(revoke);
    globalThis.lianCursorImageGrip.enabled = false;
  }
  function revoke(message) {
    if (message.type === "lian-site-off" && message.pattern === location.protocol+"//"+location.hostname+"/*") stop();
  }
  chrome.runtime.onMessage.addListener(revoke);
  globalThis.lianCursorImageGrip = {enabled:true, stop};
})();
