# Tengwar Reader

本机原生 Markdown / Excel 阅读器，AppKit + WKWebView 自绘，无第三方依赖、不联网。

## 安装

从 [Releases](https://github.com/Leica-Shen/tengwar-reader/releases) 下载 `.dmg`，双击挂载后把图标拖进 Applications 即可。源码安装见 [INSTALL.md](INSTALL.md)，简短版：

```bash
./build.sh && ./install.sh && ./set-default.sh
```

## 安装位置

- 应用：`~/Applications/Tengwar Reader.app`
- 源码：`tools/TengwarReader/`
- Bundle ID：`app.tengwar.reader`

## 支持格式

| 扩展名 | 说明 |
| --- | --- |
| `.md` `.markdown` `.mdown` `.mkd` `.mkdn` `.mdwn` | Markdown 渲染（标题、列表、任务、引用、代码块、表格、图片、链接） |
| `.json` | JSON 只读视图（语法着色、层级折叠、节点计数） |
| `.xlsx` | Excel 工作簿只读预览（多工作表标签、冻结表头与行号、超宽表横向滚动） |
| `.csv` `.tsv` | 分隔符自动识别、BOM 剥离、列对齐 |
| `.tgw` | Tengwar 加密容器（AES-256-GCM，设备密钥，支持多文件档案包），打开时自动解密 |
| `.tgwp` | Tengwar 加密图片（png / jpg / jpeg / webp / svg），画廊浏览 |
| `.npy` | NumPy 数组预览（dtype / shape 显示，≥3 维自动切片分页） |

两种格式默认打开程序均已指向本应用（`LSSetDefaultRoleHandlerForContentType`）。

## 开启动画

启动时在玻璃幕上依次描出腾格瓦笔画、浮现 Apple 标志，再整层溶解露出正文；约 1.3 秒，点按任意处可跳过；开启「减弱动态效果」时自动退化为淡入。

## 交互与外观

- 液态玻璃：窗口底层 `NSVisualEffectView` 背景磨砂 + 页面内 `backdrop-filter` 玻璃面板
- 侧栏目录：滚动高亮、点击平滑跳转、`⌘⇧T` 折叠（带缓动）
- 悬浮工具条：目录、查找、字号、重新载入、打开文件
- 切换文件用旧页快照交叉淡入，避免白闪
- 阅读进度条、代码块复制、图片灯箱、轻提示（Toast）
- 深浅色跟随系统，可手动固定

## 定位

编辑器优先：启动直接进入新文档，可在工具栏选择格式（Markdown / 纯文本 / CSV / TSV / TGW 加密）。

## 编辑与新建

- `⌘N` 新建文档（空白编辑器），`⌘S` 保存（可选 md / csv / tsv 等格式）
- `⌘E` 在「源码编辑」与「渲染预览」间切换；`⌘S` 保存后自动刷新预览
- 打开 `.tgw` 编辑条目后保存，会自动重新打包并加密

## 快捷键

| 快捷键 | 功能 |
| --- | --- |
| `⌘O` | 打开文件 |
| `⌘R` | 重新载入 |
| `⌘F` | 查找（`⌘G` / `⌘⇧G` 上下一个） |
| `⌘⇧T` | 切换目录 |
| `⌘+` `⌘-` `⌘0` | 放大 / 缩小 / 实际大小 |
| `⌘⇧E` | 导出 PDF |
| `⌘⌥O` | 用默认程序打开 |
| `⌘⌥⇧R` | 在 Finder 中显示 |

## 内存策略

- WebKit 按需创建：空白欢迎页不启动 Web 进程
- 非持久化数据存储、关闭检查器与安全浏览告警、图片内联上限 8 MB
- 窗口关闭即释放 Web 视图；表格预览限 600 行 × 40 列

## 构建与安装

```bash
./build.sh     # 编译并 ad-hoc 签名，产物在 build/Tengwar Reader.app
./install.sh   # 安装到 ~/Applications（/Applications 无写权限时自动退让）
```

图标重绘：`tools/make_icon.py` → `tools/make_icns.py`。

分发打包：`./make-release.sh` 生成 `build/TengwarReader-<tag>-macos.zip`。

自检工具：

```bash
build/Tengwar Reader.app/Contents/MacOS/MDReader --snapshot input.md out.png 1000 1200 [--dark]
build/Tengwar Reader.app/Contents/MacOS/MDReader --eval input.md "JS 表达式"
```

## TGW 加密容器（v2）

```
magic "TGW2" | ver u8 | flags u8 | u32 | salt 16B | nonce 12B
| AES-256-GCM( "TGWM" | manifestLen u32 | manifestJSON | 文件数据拼接 ) ‖ tag 16B
```

- 密钥：设备密钥（Application Support 下 0600 文件，进程内缓存）经 HKDF-SHA256 导出 AES-256-GCM 密钥；**不使用钥匙串、不设口令**
- 头部作 AAD，任何位被改动都会导致解封失败
- 多文件档案包：清单记录每个文件的 name / size / sha256 / offset，界面列出条目点击进入，⌘[ 返回
- 逐条目权限：清单里 `ro`（只读）/ `nd`（不可删），加密时在对话框勾选，CLI 用 `--readonly` `--nodelete`
- 兼容 v1 单文件容器（v1 的口令文件不再支持）
