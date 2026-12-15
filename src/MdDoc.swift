import Foundation

/// 资源加载（bundle 优先，开发态回退到源码目录）
enum MdAssets {
    static func load(_ name: String, _ ext: String) -> String {
        if let url = Bundle.main.url(forResource: name, withExtension: ext),
           let s = try? String(contentsOf: url, encoding: .utf8) {
            return s
        }
        // 开发态由环境变量指定资源目录，避免把本机构建路径写进二进制
        if let dir = ProcessInfo.processInfo.environment["TENGWAR_RES"] {
            let dev = URL(fileURLWithPath: dir).appendingPathComponent("\(name).\(ext)")
            if let s = try? String(contentsOf: dev, encoding: .utf8) { return s }
        }
        return ""
    }
}

enum MdDoc {
    static func jsonLiteral(_ s: String) -> String {
        let data = (try? JSONEncoder().encode(s)) ?? Data("\"\"".utf8)
        return String(data: data, encoding: .utf8) ?? "\"\""
    }

    static func html(markdown: String, title: String, meta: String, base: URL?, snapshot: Bool = false, restoreY: Int = 0, startEditing: Bool = false, readOnly: Bool = false, untitled: Bool = false, format: String = "md") -> String {
        let css = MdAssets.load("style", "css")
        let js = MdAssets.load("renderer", "js")
        let dir = base?.deletingLastPathComponent() ?? URL(fileURLWithPath: NSHomeDirectory())
        // 没有图片语法时跳过整个内联扫描，纯文本文件显著更快
        let body: String
        if markdown.contains("![") || markdown.lowercased().contains("<img") {
            body = inlineLocalImages(markdown, base: dir)
        } else {
            body = markdown
        }
        return """
        <!doctype html>
        <html lang="zh-CN">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <meta name="color-scheme" content="light dark">
          <base href="\(dir.absoluteString)/">
          <title>\(escapeHTML(title))</title>
          <style>\(css)</style>
        </head>
        <body\(untitled ? " class=\"untitled\"" : "")>
          <div id="layout">
            <aside id="toc" class="glass">
              <div class="toc-head">目录</div>
              <nav id="tocList"></nav>
            </aside>
            <main id="content">
              <div id="toolbar" class="glass">
                <span class="ftitle" id="fileTitle"></span>
                <span class="fmeta" id="fileMeta"></span>
                <span class="fsection" id="curSection"></span>
                <span class="grow"></span>
                <button class="ibtn" data-act="find" title="查找（⌘F）">⌕</button>
                <button class="ibtn" data-act="edit" id="editBtn" title="编辑 / 预览（⌘E）">编辑</button>
                <select id="fmtSel" class="fmt" title="文档格式" \(untitled ? "" : "hidden")>
                  <option value="md"\(format == "md" ? " selected" : "")>Markdown</option>
                  <option value="txt"\(format == "txt" ? " selected" : "")>纯文本</option>
                  <option value="csv"\(format == "csv" ? " selected" : "")>CSV</option>
                  <option value="tsv"\(format == "tsv" ? " selected" : "")>TSV</option>
                  <option value="tgw"\(format == "tgw" ? " selected" : "")>TGW 加密</option>
                </select>
                <button class="ibtn" data-act="toc" title="目录（⌘⇧T）">☰</button>
                <button class="ibtn" data-act="fontDown" title="缩小（⌘−）">A－</button>
                <button class="ibtn" data-act="fontUp" title="放大（⌘+）">A＋</button>
                <button class="ibtn" data-act="reload" title="重新载入（⌘R）">⟳</button>
                <button class="ibtn" data-act="open" title="打开文件（⌘O）">⋯</button>
              </div>
              <article id="doc"></article>
              <textarea id="editor" spellcheck="false" hidden></textarea>
            </main>
          </div>
          <div id="toast" class="glass"></div>
          <script>window.__MD__ = { src: \(jsonLiteral(body)), raw: \(jsonLiteral(markdown)), title: \(jsonLiteral(title)), meta: \(jsonLiteral(meta)), snapshot: \(snapshot ? "true" : "false"), restoreY: \(restoreY), startEditing: \(startEditing ? "true" : "false"), readOnly: \(readOnly ? "true" : "false"), untitled: \(untitled ? "true" : "false"), format: \(jsonLiteral(format)) };</script>
          <script>\(js)</script>
        </body>
        </html>
        """
    }

    /// 把本地相对图片内联为 data URI，避免 WKWebView 的 file 访问限制
    static func inlineLocalImages(_ markdown: String, base: URL) -> String {
        let pattern = "!\\[[^\\]]*\\]\\(\\s*([^)\\s]+)\\s*\\)"
        guard let re = try? NSRegularExpression(pattern: pattern) else { return markdown }

        var result = markdown
        let ns = markdown as NSString
        let matches = re.matches(in: markdown, range: NSRange(location: 0, length: ns.length))
        for m in matches.reversed() {
            let src = ns.substring(with: m.range(at: 1))
            guard !src.hasPrefix("http://"), !src.hasPrefix("https://"),
                  !src.hasPrefix("data:"), !src.hasPrefix("file://") else { continue }
            let decoded = src.removingPercentEncoding ?? src
            let fileURL = base.appendingPathComponent(decoded).standardizedFileURL
            guard let data = try? Data(contentsOf: fileURL), data.count < 2 * 1024 * 1024 else { continue }
            let mime: String
            switch fileURL.pathExtension.lowercased() {
            case "png": mime = "image/png"
            case "jpg", "jpeg": mime = "image/jpeg"
            case "gif": mime = "image/gif"
            case "webp": mime = "image/webp"
            case "svg": mime = "image/svg+xml"
            case "pdf": mime = "application/pdf"
            default: continue
            }
            let uri = "data:\(mime);base64,\(data.base64EncodedString())"
            let full = ns.substring(with: m.range(at: 0))
            let replaced = full.replacingOccurrences(of: src, with: uri)
            if let r = Range(m.range(at: 0), in: result) {
                result.replaceSubrange(r, with: replaced)
            }
        }
        return result
    }


    /// 电子表格视图（xlsx）
    static func spreadsheet(sheets: [Sheet], title: String, meta: String, base: URL?, restoreY: Int = 0, rawText: String? = nil, readOnly: Bool = false) -> String {
        let css = MdAssets.load("style", "css")
        var sections = ""
        for (index, sheet) in sheets.enumerated() {
            var rowsHTML = ""
            for (r, row) in sheet.rows.enumerated() {
                rowsHTML += "<tr>"
                rowsHTML += "<td class=\"rownum\">\(r + 1)</td>"
                for cell in row {
                    let cls = r == 0 ? "th" : ""
                    rowsHTML += "<td class=\"\(cls)\">\(escapeHTML(cell))</td>"
                }
                rowsHTML += "</tr>"
            }
            sections += """
            <section class="sheet\(index == 0 ? " active" : "")" data-name="\(escapeHTML(sheet.name))">
              <div class="tablewrap"><table class="xlsx-table">\(rowsHTML)</table></div>
            </section>
            """
        }

        let tabScript = """
        (function(){
          var tabs = document.getElementById('sheetTabs');
          var secs = document.querySelectorAll('.sheet');
          secs.forEach(function(sec, i){
            var b = document.createElement('button');
            b.className = 'sheettab' + (i === 0 ? ' active' : '');
            b.textContent = sec.getAttribute('data-name');
            b.addEventListener('click', function(){
              secs.forEach(function(x){ x.classList.remove('active'); });
              tabs.querySelectorAll('.sheettab').forEach(function(x){ x.classList.remove('active'); });
              sec.classList.add('active'); b.classList.add('active');
              window.scrollTo(0, 0);
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mdviewer) {
                window.webkit.messageHandlers.mdviewer.postMessage({type:'action', name:'tab'});
              }
            });
            tabs.appendChild(b);
          });
          var toastEl = document.getElementById('toast');
          var t = null;
          function toast(text){
            if(!toastEl) return;
            toastEl.textContent = text; toastEl.classList.add('show');
            clearTimeout(t); t = setTimeout(function(){ toastEl.classList.remove('show'); }, 1700);
          }
          var rawText = \(jsonLiteral(rawText ?? ""));
          var editable = \(rawText != nil ? "true" : "false") && !\(readOnly ? "true" : "false");
          var editorEl = document.getElementById('editor');
          var editBtn = document.getElementById('editBtn');
          var editing = false;
          if (editBtn) {
            editBtn.addEventListener('click', function () {
              editing = !editing;
              if (editing) {
                editorEl.value = rawText;
                editorEl.hidden = false;
                document.getElementById('doc').style.display = 'none';
                editBtn.textContent = '预览';
                editBtn.title = '预览';
                editorEl.focus();
              } else {
                editing = false;
                editorEl.hidden = true;
                document.getElementById('doc').style.display = '';
                editBtn.textContent = '编辑';
                editBtn.title = '编辑';
              }
            });
          }
          document.addEventListener('keydown', function (e) {
            if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 's') {
              e.preventDefault();
              if (editing) window.webkit.messageHandlers.mdviewer.postMessage({type:'save', text: editorEl.value});
            }
          });
          var titleEl = document.getElementById('fileTitle');
          var metaEl = document.getElementById('fileMeta');
          if (titleEl) titleEl.textContent = \(jsonLiteral(title));
          if (metaEl) metaEl.textContent = \(jsonLiteral(meta));
          document.querySelectorAll('#toolbar button[data-act]').forEach(function(btn){
            btn.addEventListener('click', function(){
              window.webkit.messageHandlers.mdviewer.postMessage({type:'action', name: btn.getAttribute('data-act')});
            });
          });
          window.__md = {
            setFontSize: function(px){ document.documentElement.style.setProperty('--base', px + 'px'); },
            toggleToc: function(){ return false; },
            scrollTo: function(y){ window.scrollTo(0, y); },
            getScroll: function(){ return window.scrollY; },
            toast: toast,
            setTitle: function(t){ if(titleEl) titleEl.textContent = t; },
            setMeta: function(t){ if(metaEl) metaEl.textContent = t; }
          };
          if (\(restoreY) > 0) requestAnimationFrame(function(){ window.scrollTo(0, \(restoreY)); });
        })();
        """

        return """
        <!doctype html>
        <html lang="zh-CN">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <meta name="color-scheme" content="light dark">
          <base href="\(base?.absoluteString ?? "")/">
          <title>\(escapeHTML(title))</title>
          <style>\(css)</style>
        </head>
        <body class="sheetmode">
          <div id="layout">
            <main id="content">
              <div id="toolbar" class="glass">
                <span class="ftitle" id="fileTitle">\(escapeHTML(title))</span>
                <button class="ibtn" data-act="edit" id="editBtn" title="编辑 / 预览（⌘E）"\(rawText == nil || readOnly ? " hidden" : "")>编辑</button>
                <span class="fmeta" id="fileMeta">\(escapeHTML(meta))</span>
                <span class="grow"></span>
                <button class="ibtn" data-act="reload" title="重新载入（⌘R）">⟳</button>
                <button class="ibtn" data-act="open" title="打开文件（⌘O）">⋯</button>
              </div>
              <div id="sheetTabs" class="glass"></div>
              <article id="doc">\(sections)</article>
              <textarea id="editor" spellcheck="false" hidden></textarea>
            </main>
          </div>
          <div id="toast" class="glass"></div>
          <script>\(tabScript)</script>
        </body>
        </html>
        """
    }

    /// TGWP 加密图片画廊
    static func gallery(items: [(name: String, mime: String, data: Data)], note: String,
                        created: Date, title: String) -> String {
        let css = MdAssets.load("style", "css")
        var cards = ""
        for item in items {
            let b64 = item.data.base64EncodedString()
            cards += """
            <figure class="g-item">
              <img src="data:\(item.mime);base64,\(b64)" alt="\(escapeHTML(item.name))">
              <figcaption>\(escapeHTML(item.name))</figcaption>
            </figure>
            """
        }
        let dateText = created.timeIntervalSince1970 > 0 ? ISO8601DateFormatter().string(from: created) : "—"
        let script = """
        (function(){
          var lb = document.getElementById('lightbox');
          var lbImg = lb.querySelector('img');
          document.querySelectorAll('.g-item img').forEach(function(img){
            img.addEventListener('click', function(){
              lbImg.src = img.src; lb.classList.add('show');
            });
          });
          lb.addEventListener('click', function(){ lb.classList.remove('show'); });
          document.addEventListener('keydown', function(e){ if(e.key === 'Escape') lb.classList.remove('show'); });
          var toastEl = document.getElementById('toast');
          window.__md = {
            setFontSize: function(px){ document.documentElement.style.setProperty('--base', px + 'px'); },
            toggleToc: function(){ return false; }, scrollTo: function(y){ window.scrollTo(0,y); },
            getScroll: function(){ return window.scrollY; },
            toast: function(t){ if(!toastEl) return; toastEl.textContent = t; toastEl.classList.add('show'); setTimeout(function(){ toastEl.classList.remove('show'); }, 1700); },
            setTitle: function(){}, setMeta: function(){}
          };
        })();
        """
        return """
        <!doctype html>
        <html lang="zh-CN">
        <head>
          <meta charset="utf-8">
          <meta name="color-scheme" content="light dark">
          <title>\(escapeHTML(title))</title>
          <style>\(css)
          .gallery { max-width: 64rem; margin: 48px auto; padding: 0 24px; }
          .gallery h1 { font-size: 1.3rem; margin: 0 0 6px; }
          .gallery .sub { color: var(--fg-soft); font-size: .8rem; margin-bottom: 20px; }
          .gallery-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(260px, 1fr)); gap: 16px; }
          .g-item { margin: 0; border-radius: 14px; overflow: hidden; background: var(--glass-fill);
                    border: 1px solid var(--glass-stroke); box-shadow: 0 8px 24px rgba(16,22,40,.08);
                    transition: transform .22s cubic-bezier(.22,.9,.3,1), box-shadow .22s ease; }
          .g-item:hover { transform: translateY(-2px); box-shadow: 0 14px 32px rgba(16,22,40,.14); }
          .g-item img { display: block; width: 100%; height: 190px; object-fit: cover; cursor: zoom-in; background: rgba(127,127,127,.08); }
          .g-item figcaption { padding: 8px 12px; font-size: .78rem; color: var(--fg-soft); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
          #lightbox { position: fixed; inset: 0; display: flex; align-items: center; justify-content: center;
                      background: rgba(10,12,16,.72); opacity: 0; pointer-events: none; transition: opacity .24s ease; z-index: 200; }
          #lightbox.show { opacity: 1; pointer-events: auto; cursor: zoom-out; }
          #lightbox img { max-width: 92vw; max-height: 90vh; border-radius: 12px; box-shadow: 0 30px 80px rgba(0,0,0,.5); }
          </style>
        </head>
        <body>
          <div class="gallery">
            <h1>\(escapeHTML(title))</h1>
            <div class="sub">TGWP 图片档案 · \(items.count) 张 · \(escapeHTML(dateText))\(note.isEmpty ? "" : " · " + escapeHTML(note))</div>
            <div class="gallery-grid">\(cards)</div>
          </div>
          <div id="lightbox"><img alt=""></div>
          <div id="toast" class="glass"></div>
          <script>\(script)</script>
        </body>
        </html>
        """
    }

    /// TGW 多文件档案包首页
    static func vaultIndex(items: [[String: Any]], note: String, created: Date, title: String) -> String {
        let css = MdAssets.load("style", "css")
        var rows = ""
        for (i, item) in items.enumerated() {
            let name = escapeHTML(item["name"] as? String ?? "")
            let size = item["size"] as? Int ?? 0
            let sha = escapeHTML(item["sha"] as? String ?? "")
            let ro = item["ro"] as? Bool ?? false
            let nd = item["nd"] as? Bool ?? false
            let badge = (ro ? "<span class='vault-flag'>只读</span>" : "") + (nd ? "<span class='vault-flag'>不可删</span>" : "")
            let sizeText = size < 1024 ? "\(size) B" : String(format: "%.1f KB", Double(size) / 1024)
            rows += """
            <li class="vault-row" data-index="\(i)">
              <span class="vault-idx">\(i + 1)</span>
              <span class="vault-name">\(name)</span>
              <span class="vault-meta">\(sizeText) · \(sha)\(badge)</span>
            </li>
            """
        }
        let dateText = created.timeIntervalSince1970 > 0
            ? ISO8601DateFormatter().string(from: created) : "—"
        let script = """
        (function(){
          document.querySelectorAll('.vault-row').forEach(function(row){
            row.addEventListener('click', function(){
              window.webkit.messageHandlers.mdviewer.postMessage({type:'choose', index: parseInt(row.dataset.index, 10)});
            });
          });
          var toastEl = document.getElementById('toast');
          window.__md = {
            setFontSize: function(px){ document.documentElement.style.setProperty('--base', px + 'px'); },
            toggleToc: function(){ return false; }, scrollTo: function(y){ window.scrollTo(0,y); },
            getScroll: function(){ return window.scrollY; },
            toast: function(t){ if(!toastEl) return; toastEl.textContent = t; toastEl.classList.add('show'); setTimeout(function(){ toastEl.classList.remove('show'); }, 1700); },
            setTitle: function(){}, setMeta: function(){}
          };
        })();
        """
        return """
        <!doctype html>
        <html lang="zh-CN">
        <head>
          <meta charset="utf-8">
          <meta name="color-scheme" content="light dark">
          <title>\(escapeHTML(title))</title>
          <style>\(css)
          .vault { max-width: 40rem; margin: 60px auto; padding: 0 24px; }
          .vault h1 { font-size: 1.35rem; margin: 0 0 6px; }
          .vault .sub { color: var(--fg-soft); font-size: .8rem; margin-bottom: 18px; }
          .vault-list { list-style: none; padding: 0; margin: 0; }
          .vault-row { display: flex; align-items: center; gap: 12px; padding: 11px 14px; border-radius: 12px;
                       background: var(--glass-fill); border: 1px solid var(--glass-stroke); margin-bottom: 8px;
                       cursor: default; transition: transform .18s ease, background .18s ease; }
          .vault-row:hover { background: var(--hover); transform: translateY(-1px); }
          .vault-idx { width: 1.6em; text-align: right; color: var(--fg-faint); font-variant-numeric: tabular-nums; }
          .vault-name { flex: 1; font-weight: 600; }
          .vault-meta { color: var(--fg-faint); font-size: .75rem; font-variant-numeric: tabular-nums; }
          .vault-flag { margin-left: 6px; padding: 1px 6px; border-radius: 6px; font-size: .68rem;
                        color: var(--accent); background: color-mix(in srgb, var(--accent) 14%, transparent); }
          </style>
        </head>
        <body>
          <div class="vault">
            <h1>\(escapeHTML(title))</h1>
            <div class="sub">TGW 档案包 · \(items.count) 个文件 · \(escapeHTML(dateText))\(note.isEmpty ? "" : " · " + escapeHTML(note))</div>
            <ul class="vault-list">\(rows)</ul>
          </div>
          <div id="toast" class="glass"></div>
          <script>\(script)</script>
        </body>
        </html>
        """
    }

    /// JSON 视图页：复用同一套工具栏 / 提示 / 字体 API
    static func jsonPage(body: String, title: String, meta: String, restoreY: Int = 0) -> String {
        let css = MdAssets.load("style", "css")
        let script = """
        (function(){
          var toastEl = document.getElementById('toast');
          var timer = null;
          function toast(text){
            if(!toastEl) return;
            toastEl.textContent = text; toastEl.classList.add('show');
            clearTimeout(timer); timer = setTimeout(function(){ toastEl.classList.remove('show'); }, 1700);
          }
          document.querySelectorAll('#toolbar button[data-act]').forEach(function(btn){
            btn.addEventListener('click', function(){
              window.webkit.messageHandlers.mdviewer.postMessage({type:'action', name: btn.getAttribute('data-act')});
            });
          });
          window.__md = {
            setFontSize: function(px){ document.documentElement.style.setProperty('--base', px + 'px'); },
            toggleToc: function(){ return false; },
            scrollTo: function(y){ window.scrollTo(0, y); },
            getScroll: function(){ return window.scrollY; },
            toast: toast,
            setTitle: function(t){ document.getElementById('fileTitle').textContent = t; },
            setMeta: function(t){ document.getElementById('fileMeta').textContent = t; }
          };
        })();
        """
        return """
        <!doctype html>
        <html lang="zh-CN">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <meta name="color-scheme" content="light dark">
          <title>\(escapeHTML(title))</title>
          <style>\(css)</style>
        </head>
        <body class="sheetmode jsonmode">
          <div id="layout">
            <main id="content">
              <div id="toolbar" class="glass">
                <span class="ftitle" id="fileTitle">\(escapeHTML(title))</span>
                <span class="fmeta" id="fileMeta">\(escapeHTML(meta))</span>
                <span class="grow"></span>
                <button class="ibtn" data-act="reload" title="重新载入（⌘R）">⟳</button>
                <button class="ibtn" data-act="open" title="打开文件（⌘O）">⋯</button>
              </div>
              <article id="doc" class="json-doc">\(body)</article>
            </main>
          </div>
          <div id="toast" class="glass"></div>
          <script>\(script)</script>
        </body>
        </html>
        """
    }

    static func welcome() -> String {
        let css = MdAssets.load("style", "css")
        return """
        <!doctype html>
        <html lang="zh-CN">
        <head>
          <meta charset="utf-8">
          <meta name="color-scheme" content="light dark">
          <title>Tengwar Reader</title>
          <style>\(css)
          body { display: flex; align-items: center; justify-content: center; height: 100vh; }
          .hello { text-align: center; max-width: 30rem; padding: 0 24px; }
          .hello h1 { font-size: 1.6rem; font-weight: 650; margin: 0 0 12px; letter-spacing: -0.02em; }
          .hello p { color: var(--fg-soft); line-height: 1.9; margin: 6px 0; font-size: 0.95rem; }
          .hello kbd { font-family: "SF Mono", Menlo, monospace; font-size: 0.85em; padding: 2px 6px;
                       border: 1px solid var(--line); border-radius: 5px; background: var(--code-bg); }
          </style>
        </head>
        <body>
          <div class="hello">
            <h1>Tengwar Reader</h1>
            <p>把 <code>.md</code> 文件拖到窗口里，或按 <kbd>⌘O</kbd> 打开。</p>
            <p>在 Finder 里双击 Markdown 文件也会用它打开。</p>
          </div>
        </body>
        </html>
        """
    }

    static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// 文本读取：UTF-8 优先，回退 GB18030 / Latin1
enum TextLoader {
    static func read(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let s = String(data: data, encoding: .utf8) { return s }
        let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let s = String(data: data, encoding: String.Encoding(rawValue: gb)) { return s }
        if let s = String(data: data, encoding: .isoLatin1) { return s }
        return nil
    }

    static func stats(_ text: String) -> (chars: Int, lines: Int) {
        let chars = text.count
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
        return (chars, lines)
    }
}
