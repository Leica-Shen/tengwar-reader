/* MD 阅读器 · Markdown 渲染核心
 * 纯前端、无依赖：块解析 -> 行内解析 -> TOC -> 交互
 */
(function () {
  "use strict";

  var CFG = window.__MD__ || {};
  var SRC = String(CFG.src || "");
  var doc = document.getElementById("doc");
  var tocNav = document.getElementById("tocList");
  var fences = [];
  var rawTags = [];

  /* ---------- 转义 ---------- */
  function esc(s) {
    return String(s)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  /* ---------- 行内解析 ---------- */
  function inline(text) {
    var codes = [];
    var tags = [];
    var t = String(text);

    // 行内代码优先保护
    t = t.replace(/`+([^`]+?)`+/g, function (m, c) {
      codes.push(esc(c.trim()));
      return "\u0001C" + (codes.length - 1) + "\u0001";
    });

    // 白名单内联 HTML 标签原样保留
    t = t.replace(/<(br|hr|b|i|u|s|em|strong|code|kbd|sup|sub|span|small|mark)\b([^<>]*)>/gi, function (m) {
      tags.push(m);
      return "\u0001T" + (tags.length - 1) + "\u0001";
    });

    t = esc(t);

    // 图片
    t = t.replace(/!\[([^\]]*)\]\(\s*([^)\s]*)\s*\)/g, function (m, alt, url) {
      return '<img src="' + url + '" alt="' + alt + '" loading="lazy">';
    });

    // 链接
    t = t.replace(/\[([^\]]+)\]\(\s*([^)\s]*)\s*\)/g, function (m, txt, url) {
      return '<a href="' + url + '">' + txt + "</a>";
    });

    // 裸链接
    t = t.replace(/&lt;(https?:\/\/[^\s&]+)&gt;/g, function (m, u) {
      return '<a href="' + u + '">' + u + "</a>";
    });
    t = t.replace(/(^|[\s(])(https?:\/\/[^\s<)）"，。]+)/g, function (m, pre, u) {
      return pre + '<a href="' + u + '">' + u + "</a>";
    });

    // 强调
    t = t.replace(/\*\*\*([^*]+)\*\*\*/g, "<strong><em>$1</em></strong>");
    t = t.replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>");
    t = t.replace(/(^|[^\w])__([^_]+)__(?!\w)/g, "$1<strong>$2</strong>");
    t = t.replace(/(^|[^\w*])\*([^*\s][^*]*?)\*(?!\*)/g, "$1<em>$2</em>");
    t = t.replace(/(^|[^_\w])_([^_\s][^_]*?)_(?!\w)/g, "$1<em>$2</em>");
    t = t.replace(/~~([^~]+)~~/g, "<del>$1</del>");
    t = t.replace(/==([^=]+)==/g, "<mark>$1</mark>");
    t = t.replace(/\\([\\`*_{}\[\]()#+\-.!~|=<>$])/g, "$1");

    // 行内换行 -> <br>
    t = t.replace(/\n/g, "<br>");

    // 任务勾选框
    t = t.replace(/\u0003T([ xX])\u0003/g, function (m, v) {
      var on = v.toLowerCase() === "x";
      return '<span class="task' + (on ? " on" : "") + '">' + "" + "</span>";
    });

    // 还原占位
    t = t.replace(/\u0001C(\d+)\u0001/g, function (m, i) {
      return "<code>" + codes[+i] + "</code>";
    });
    t = t.replace(/\u0001T(\d+)\u0001/g, function (m, i) {
      return tags[+i];
    });
    return t;
  }

  /* ---------- 围栏代码块预抽取 ---------- */
  function extractFences(src) {
    var lines = src.replace(/\r\n?/g, "\n").replace(/^\uFEFF/, "").split("\n");
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i];
      var m = line.match(/^(\s*)(`{3,}|~{3,})\s*([^`]*)$/);
      if (!m) continue;
      var fence = m[2];
      var lang = (m[3] || "").trim().split(/\s+/)[0];
      var body = [];
      var j = i + 1;
      while (j < lines.length && !new RegExp("^\\s*" + fence[0] + "{" + fence.length + ",}\\s*$").test(lines[j])) {
        body.push(lines[j]);
        j++;
      }
      fences.push(
        '<div class="codeblock">' +
          (lang ? '<span class="lang">' + esc(lang) + "</span>" : "") +
          "<pre><code>" + esc(body.join("\n")) + "</code></pre>" +
          "</div>"
      );
      lines[i] = "\u0002F" + (fences.length - 1) + "\u0002";
      for (var k = i + 1; k <= j && k < lines.length; k++) lines[k] = "";
      i = j;
    }
    return lines;
  }

  /* ---------- 块解析 ---------- */
  var RE_ITEM = /^(\s*)([-*+]|\d{1,9}[.)])\s+(.*)$/;

  function indentOf(line) {
    var m = line.match(/^[ \t]*/);
    var s = m ? m[0] : "";
    var n = 0;
    for (var i = 0; i < s.length; i++) n += s[i] === "\t" ? 4 : 1;
    return n;
  }

  function isBlockStart(line) {
    return (
      /^\s{0,3}#{1,6}\s/.test(line) ||
      /^\s{0,3}>/.test(line) ||
      RE_ITEM.test(line) ||
      /^\s{0,3}(`{3,}|~{3,})/.test(line) ||
      /^\s{0,3}([-*_])\s*(\1\s*){2,}$/.test(line) ||
      /^\u0002F\d+\u0002$/.test(line.trim())
    );
  }

  function splitRow(line) {
    var s = line.trim().replace(/^\|/, "").replace(/\|$/, "");
    return s.split("|");
  }

  function parseBlocks(lines) {
    var out = [];
    var i = 0;
    while (i < lines.length) {
      var line = lines[i];
      if (!line.trim()) { i++; continue; }

      // 围栏占位
      var mf = line.trim().match(/^\u0002F(\d+)\u0002$/);
      if (mf) { out.push(fences[+mf[1]]); i++; continue; }

      // 分隔线
      if (/^\s{0,3}([-*_])(\s*\1){2,}\s*$/.test(line)) { out.push("<hr>"); i++; continue; }

      // 标题
      var mh = line.match(/^\s{0,3}(#{1,6})\s+(.*?)\s*#*\s*$/);
      if (mh) {
        var lv = mh[1].length;
        out.push("<h" + lv + ">" + inline(mh[2]) + "</h" + lv + ">");
        i++;
        continue;
      }

      // 表格
      if (
        line.indexOf("|") !== -1 &&
        i + 1 < lines.length &&
        /^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$/.test(lines[i + 1])
      ) {
        var head = splitRow(line);
        var aligns = splitRow(lines[i + 1]).map(function (c) {
          var t = c.trim();
          var l = t.charAt(0) === ":", r = t.charAt(t.length - 1) === ":";
          return l && r ? "center" : l ? "left" : r ? "right" : "";
        });
        var j = i + 2;
        var rows = [];
        while (j < lines.length && lines[j].trim() && lines[j].indexOf("|") !== -1) {
          rows.push(splitRow(lines[j]));
          j++;
        }
        var html = '<div class="tablewrap"><table><thead><tr>';
        for (var h = 0; h < head.length; h++) {
          html += '<th' + (aligns[h] ? ' style="text-align:' + aligns[h] + '"' : "") + ">" + inline(head[h]) + "</th>";
        }
        html += "</tr></thead><tbody>";
        for (var r = 0; r < rows.length; r++) {
          html += "<tr>";
          for (var c = 0; c < head.length; c++) {
            html += "<td" + (aligns[c] ? ' style="text-align:' + aligns[c] + '"' : "") + ">" + inline(rows[r][c] || "") + "</td>";
          }
          html += "</tr>";
        }
        html += "</tbody></table></div>";
        out.push(html);
        i = j;
        continue;
      }

      // 引用
      if (/^\s{0,3}>/.test(line)) {
        var q = [];
        while (i < lines.length && (/^\s{0,3}>/.test(lines[i]) || (lines[i].trim() === "" && i + 1 < lines.length && /^\s{0,3}>/.test(lines[i + 1])))) {
          q.push(lines[i].replace(/^\s{0,3}>\s?/, ""));
          i++;
        }
        out.push("<blockquote>" + parseBlocks(q) + "</blockquote>");
        continue;
      }

      // 列表
      if (RE_ITEM.test(line)) {
        var res = parseList(lines, i);
        out.push(res.html);
        i = res.next;
        continue;
      }

      // 缩进代码块
      if (/^( {4}|\t)\S/.test(line)) {
        var code = [];
        while (i < lines.length && (/^( {4}|\t)/.test(lines[i]) || !lines[i].trim())) {
          if (!lines[i].trim() && !(i + 1 < lines.length && /^( {4}|\t)/.test(lines[i + 1]))) break;
          code.push(lines[i].replace(/^( {4}|\t)/, ""));
          i++;
        }
        out.push('<div class="codeblock"><pre><code>' + esc(code.join("\n")) + "</code></pre></div>");
        continue;
      }

      // 段落
      var para = [line];
      i++;
      while (i < lines.length && lines[i].trim() && !isBlockStart(lines[i])) {
        if (
          lines[i].indexOf("|") !== -1 &&
          i + 1 < lines.length &&
          /^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$/.test(lines[i + 1])
        ) break;
        para.push(lines[i]);
        i++;
      }
      out.push("<p>" + inline(para.join("\n")) + "</p>");
    }
    return out.join("\n");
  }

  function parseList(lines, start) {
    var baseIndent = indentOf(lines[start]);
    var ordered = /^\s*\d{1,9}[.)]\s+/.test(lines[start]);
    var items = [];
    var i = start;

    while (i < lines.length) {
      var m = lines[i].match(RE_ITEM);
      if (!m) break;
      if (indentOf(lines[i]) !== baseIndent) break;
      if (m[2].length > 1 && !ordered) break;
      var itemLines = [m[3]];
      i++;
      while (i < lines.length) {
        var l = lines[i];
        if (!l.trim()) {
          var k = i + 1;
          while (k < lines.length && !lines[k].trim()) k++;
          if (k < lines.length && indentOf(lines[k]) > baseIndent) {
            itemLines.push("");
            i++;
            continue;
          }
          break;
        }
        if (indentOf(l) > baseIndent && !RE_ITEM.test(l)) {
          itemLines.push(l.replace(new RegExp("^ {0," + (baseIndent + 4) + "}"), ""));
          i++;
          continue;
        }
        if (indentOf(l) > baseIndent && RE_ITEM.test(l)) {
          itemLines.push(l.replace(new RegExp("^ {0," + (baseIndent + 4) + "}"), ""));
          i++;
          continue;
        }
        break;
      }
      items.push(itemLines);
    }

    var html = ordered ? "<ol>" : "<ul>";
    for (var n = 0; n < items.length; n++) {
      var first = items[n][0] || "";
      var task = first.match(/^\[([ xX])\]\s+([\s\S]*)$/);
      if (task) {
        items[n][0] = "\u0003T" + (task[1].toLowerCase() === "x" ? "x" : " ") + "\u0003" + task[2];
      }
      var body = parseBlocks(items[n]);
      // 收紧单段项的 <p>
      if (items[n].filter(function (x) { return x.trim(); }).length === 1) {
        body = body.replace(/^<p>([\s\S]*)<\/p>$/, "$1");
      }
      html += '<li class="' + (task ? "taskitem" : "") + '">' + body + "</li>";
    }
    html += ordered ? "</ol>" : "</ul>";
    return { html: html, next: i };
  }

  /* ---------- 渲染 ---------- */
  var lines = extractFences(SRC);
  var blocks = SRC.trim() ? parseBlocks(lines) : '<p class="empty">（空文件）</p>';
  doc.innerHTML = blocks;

  /* ---------- TOC ---------- */
  var heads = doc.querySelectorAll("h1,h2,h3,h4,h5,h6");
  var toc = [];
  for (var hi = 0; hi < heads.length; hi++) {
    var el = heads[hi];
    var id = "sec-" + hi;
    el.id = id;
    var text = (el.textContent || "").trim();
    if (!text) continue;
    toc.push({ id: id, level: +el.tagName.slice(1), text: text });
  }

  if (tocNav) {
    if (!toc.length) {
      document.body.classList.add("no-toc");
      tocNav.innerHTML = '<div class="toc-empty">无标题</div>';
    } else {
      var frag = document.createDocumentFragment();
      toc.forEach(function (h) {
        var a = document.createElement("a");
        a.className = "toc-item";
        a.href = "#" + h.id;
        a.textContent = h.text;
        a.style.paddingLeft = 12 + (h.level - 1) * 12 + "px";
        a.dataset.level = h.level;
        a.addEventListener("click", function (e) {
          e.preventDefault();
          var target = document.getElementById(h.id);
          if (target) target.scrollIntoView({ behavior: "smooth", block: "start" });
          document.querySelectorAll(".toc-item.active").forEach(function (x) { x.classList.remove("active"); });
          a.classList.add("active");
        });
        frag.appendChild(a);
      });
      tocNav.innerHTML = "";
      tocNav.appendChild(frag);

      // 滚动高亮
      var sectionEl = document.getElementById("curSection");
      var obs = new IntersectionObserver(function (entries) {
        entries.forEach(function (en) {
          if (!en.isIntersecting) return;
          if (sectionEl) sectionEl.textContent = (en.target.textContent || "").trim();
          var id = en.target.id;
          document.querySelectorAll(".toc-item").forEach(function (x) {
            x.classList.toggle("active", x.getAttribute("href") === "#" + id);
          });
        });
      }, { rootMargin: "0px 0px -75% 0px", threshold: 0 });
      for (var oi = 0; oi < heads.length; oi++) obs.observe(heads[oi]);
    }
  }

  /* ---------- 交互 ---------- */
  function post(msg) {
    try {
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mdviewer) {
        window.webkit.messageHandlers.mdviewer.postMessage(msg);
      }
    } catch (e) {}
  }

  doc.addEventListener("click", function (e) {
    var a = e.target.closest ? e.target.closest("a") : null;
    if (!a) return;
    var href = a.getAttribute("href") || "";
    if (!href || href.charAt(0) === "#") return;
    e.preventDefault();
    post({ type: "open", href: href });
  });

  // 标题与元信息
  var titleEl = document.getElementById("fileTitle");
  var metaEl = document.getElementById("fileMeta");
  if (titleEl && CFG.title) titleEl.textContent = CFG.title;
  if (metaEl && CFG.meta) metaEl.textContent = CFG.meta;
  if (CFG.snapshot) document.body.classList.add("snapshot");

  // 入场错位动画
  var kids = doc.children;
  for (var k = 0; k < kids.length && k < 24; k++) kids[k].style.setProperty("--d", k);

  // 工具条点击
  var toolbar = document.getElementById("toolbar");
  if (toolbar) {
    toolbar.addEventListener("click", function (e) {
      var btn = e.target.closest ? e.target.closest("button[data-act]") : null;
      if (!btn) return;
      post({ type: "action", name: btn.getAttribute("data-act") });
    });
  }

  // 轻提示
  var toastEl = document.getElementById("toast");
  var toastTimer = null;
  function toast(text) {
    if (!toastEl) return;
    toastEl.textContent = text;
    toastEl.classList.add("show");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { toastEl.classList.remove("show"); }, 1700);
  }

  post({ type: "ready", headings: toc.length, chars: SRC.length });




  /* ---------- 编辑模式 ---------- */
  (function editorMode() {
    var editorEl = document.getElementById("editor");
    var editBtn = document.getElementById("editBtn");
    var rawText = typeof CFG.raw === "string" ? CFG.raw : SRC;
    if (!editorEl || !editBtn) return;
    if (CFG.readOnly) { editBtn.hidden = true; return; }
    var editing = false;
    var dirty = false;

    function enterEdit() {
      editing = true;
      editorEl.value = rawText;
      editorEl.hidden = false;
      doc.style.display = "none";
      editBtn.textContent = "预览";
      editBtn.title = "预览（保存后刷新）";
      editorEl.focus();
    }
    function exitEdit() {
      if (dirty) {
        post({ type: "save", text: editorEl.value, preview: true });
      } else {
        editing = false;
        editorEl.hidden = true;
        doc.style.display = "";
        editBtn.textContent = "编辑";
        editBtn.title = "编辑 / 预览（⌘E）";
      }
    }
    editorEl.addEventListener("input", function () {
      dirty = editorEl.value !== rawText;
    });
    editBtn.addEventListener("click", function () {
      if (editing) exitEdit(); else enterEdit();
    });
    document.addEventListener("keydown", function (e) {
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "s") {
        e.preventDefault();
        if (editing) post({ type: "save", text: editorEl.value, preview: false });
      } else if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "e") {
        e.preventDefault();
        if (editing) exitEdit(); else enterEdit();
      }
    });
    if (CFG.startEditing) enterEdit();

    // 新建文档：格式选择
    var fmtSel = document.getElementById("fmtSel");
    if (fmtSel && CFG.untitled) {
      fmtSel.hidden = false;
      fmtSel.value = CFG.format || "md";
      fmtSel.addEventListener("change", function () {
        post({ type: "format", ext: fmtSel.value });
      });
    }
  })();

  /* ---------- 侧栏可伸缩 ---------- */
  (function resizableSidebar() {
    var toc = document.getElementById("toc");
    if (!toc) return;
    var saved = localStorage.getItem("toc-width");
    if (saved) document.documentElement.style.setProperty("--side", saved + "px");

    var handle = document.createElement("div");
    handle.className = "toc-resizer";
    document.body.appendChild(handle);

    handle.addEventListener("pointerdown", function (e) {
      e.preventDefault();
      handle.setPointerCapture(e.pointerId);
      document.body.classList.add("resizing");

      function move(ev) {
        var w = Math.max(168, Math.min(460, ev.clientX + 6));
        document.documentElement.style.setProperty("--side", w + "px");
      }
      function up() {
        handle.removeEventListener("pointermove", move);
        handle.removeEventListener("pointerup", up);
        document.body.classList.remove("resizing");
        var cur = parseInt(getComputedStyle(document.documentElement).getPropertyValue("--side"), 10);
        if (cur) localStorage.setItem("toc-width", cur);
        post({ type: "action", name: "resize" });
      }
      handle.addEventListener("pointermove", move);
      handle.addEventListener("pointerup", up);
    });

    handle.addEventListener("dblclick", function () {
      document.documentElement.style.setProperty("--side", "252px");
      localStorage.removeItem("toc-width");
    });
  })();

  /* ---------- 文档地图 ---------- */
  (function buildDocMap() {
    if (!heads.length) return;
    var map = document.createElement("div");
    map.id = "docmap";
    document.body.appendChild(map);
    var total = Math.max(1, document.documentElement.scrollHeight);

    heads.forEach(function (h) {
      if (!h.id) return;
      var mark = document.createElement("div");
      mark.className = "mapmark";
      mark.style.top = Math.min(99.5, (h.offsetTop / total) * 100) + "%";
      mark.title = (h.textContent || "").trim().slice(0, 40);
      mark.addEventListener("click", function () {
        h.scrollIntoView({ behavior: "smooth", block: "start" });
        post({ type: "action", name: "mapjump" });
      });
      map.appendChild(mark);
    });

    var thumb = document.createElement("div");
    thumb.id = "mapthumb";
    map.appendChild(thumb);

    function sync() {
      var vh = window.innerHeight;
      var h = Math.max(1, document.documentElement.scrollHeight);
      thumb.style.height = Math.max(3, (vh / h) * 100) + "%";
      thumb.style.top = (window.scrollY / h) * 100 + "%";
    }
    window.addEventListener("scroll", sync, { passive: true });
    window.addEventListener("resize", sync);
    sync();
  })();


  /* ---------- 工具条自适应 ---------- */
  (function toolbarFit() {
    var content = document.getElementById("content");
    if (!content || !window.ResizeObserver) return;
    var ro = new ResizeObserver(function (entries) {
      var w = entries[0].contentRect.width;
      document.body.classList.toggle("narrow", w < 640);
      document.body.classList.toggle("xnarrow", w < 470);
    });
    ro.observe(content);
  })();

  /* ---------- 工具条随滚动自动收纳 ---------- */
  var toolbarEl = document.getElementById("toolbar");
  var lastY = window.scrollY;
  window.addEventListener("scroll", function () {
    if (!toolbarEl) return;
    var y = window.scrollY;
    var goingDown = y > lastY + 4;
    var goingUp = y < lastY - 4;
    if (goingDown && y > 140) document.body.classList.add("toolbar-hidden");
    else if (goingUp || y < 60) document.body.classList.remove("toolbar-hidden");
    document.body.classList.toggle("scrolled", y > 80);
    lastY = y;
  }, { passive: true });

  /* ---------- 目录筛选 ---------- */
  var tocHead = document.querySelector("#toc .toc-head");
  if (tocHead && toc.length) {
    var filter = document.createElement("input");
    filter.type = "search";
    filter.className = "toc-filter";
    filter.placeholder = "筛选标题";
    filter.addEventListener("input", function () {
      var q = filter.value.trim().toLowerCase();
      document.querySelectorAll(".toc-item").forEach(function (item) {
        var hit = !q || item.textContent.toLowerCase().indexOf(q) !== -1;
        item.classList.toggle("filtered", !hit);
      });
    });
    tocHead.appendChild(filter);
  }

  /* ---------- 代码块复制 ---------- */
  function fallbackCopy(text) {
    var ta = document.createElement("textarea");
    ta.value = text;
    ta.style.position = "fixed";
    ta.style.opacity = "0";
    document.body.appendChild(ta);
    ta.select();
    try { document.execCommand("copy"); } catch (e) {}
    document.body.removeChild(ta);
  }

  doc.querySelectorAll(".codeblock").forEach(function (block) {
    var btn = document.createElement("button");
    btn.className = "copybtn";
    btn.type = "button";
    btn.textContent = "复制";
    btn.addEventListener("click", function (ev) {
      ev.stopPropagation();
      var code = block.querySelector("code");
      var text = code ? code.innerText : "";
      fallbackCopy(text);
      post({ type: "copy", text: text });
      btn.textContent = "已复制";
      btn.classList.add("done");
      setTimeout(function () { btn.textContent = "复制"; btn.classList.remove("done"); }, 1300);
    });
    block.appendChild(btn);
  });

  /* ---------- 图片灯箱 ---------- */
  function openLightbox(src) {
    var lb = document.createElement("div");
    lb.id = "lightbox";
    var img = document.createElement("img");
    img.src = src;
    lb.appendChild(img);
    document.body.appendChild(lb);
    requestAnimationFrame(function () { lb.classList.add("show"); });
    function close() {
      lb.classList.remove("show");
      document.removeEventListener("keydown", onKey);
      setTimeout(function () { lb.remove(); }, 240);
    }
    function onKey(e) { if (e.key === "Escape") close(); }
    lb.addEventListener("click", close);
    document.addEventListener("keydown", onKey);
  }
  doc.querySelectorAll("img").forEach(function (img) {
    img.style.cursor = "zoom-in";
    img.addEventListener("click", function () { openLightbox(img.src); });
  });

  /* ---------- 阅读进度 ---------- */
  var progress = document.createElement("div");
  progress.id = "progress";
  document.body.appendChild(progress);
  function updateProgress() {
    var el = document.documentElement;
    var max = el.scrollHeight - el.clientHeight;
    var p = max > 0 ? Math.min(1, el.scrollTop / max) : 0;
    progress.style.transform = "scaleX(" + p.toFixed(4) + ")";
    progress.classList.toggle("hidden", p <= 0.001);
  }
  window.addEventListener("scroll", updateProgress, { passive: true });
  window.addEventListener("resize", updateProgress);

  /* ---------- 滚动位置记忆 ---------- */
  var scrollTimer = null;
  window.addEventListener("scroll", function () {
    clearTimeout(scrollTimer);
    scrollTimer = setTimeout(function () {
      post({ type: "scroll", y: Math.round(window.scrollY) });
    }, 220);
  }, { passive: true });

  // 恢复上次阅读位置
  if (CFG.restoreY && CFG.restoreY > 0) {
    requestAnimationFrame(function () { window.scrollTo(0, CFG.restoreY); });
  }
  setTimeout(updateProgress, 60);

  window.__md = {
    setFontSize: function (px) {
      document.documentElement.style.setProperty("--base", px + "px");
    },
    toggleToc: function () {
      document.body.classList.toggle("toc-collapsed");
      return !document.body.classList.contains("toc-collapsed");
    },
    scrollTo: function (y) { window.scrollTo(0, y); },
    getScroll: function () { return window.scrollY; },
    toast: toast,
    setTitle: function (t) { if (titleEl) titleEl.textContent = t; },
    setMeta: function (t) { if (metaEl) metaEl.textContent = t; }
  };
})();
