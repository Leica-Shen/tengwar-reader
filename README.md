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
| `.xlsx` | Excel 工作簿只读预览（多工作表标签、冻结表头与行号、超宽表横向滚动） |
| `.csv` `.tsv` | 分隔符自动识别、BOM 剥离、列对齐 |
| `.tgw` | Tengwar 加密容器（AES-256-GCM，设备绑定 + 可选口令），打开时自动解密 |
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

## TGW1 加密格式

```
magic "TGW1" | ver u8 | flags u8 | iterations u32 BE | salt 16B | nonce 12B
| nameLen u16 BE | name | plainSize u64 BE | ciphertext || GCM tag(16B)
```

- 密钥：设备密钥（钥匙串随机 32B，`WhenUnlockedThisDeviceOnly`）+ 口令（PBKDF2-HMAC-SHA256，600,000 轮，16B 盐）→ HKDF-SHA256 → AES-256-GCM
- 认证：头部整段作为 AAD，任何一位改动都会导致解封失败
- 命令行：`TengwarReader --pack in.md --pass secret`、`--unpack in.tgw --pass secret`
- 注意：设备密钥存在本机钥匙串，文件换机/重装系统后不可解；口令不能脱离设备使用
