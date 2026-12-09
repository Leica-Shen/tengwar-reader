# 安装 Tengwar Reader

两种方式：装现成包（推荐），或从源码构建。

## 方式一：下载发布包

1. 打开 <https://github.com/Leica-Shen/tengwar-reader/releases>，下载最新 `TengwarReader-vX.Y.Z-macos.zip`
   （仓库若还没有 Release，可先按方式二自行构建，或在本地执行 `./make-release.sh` 生成 zip 上传）。
2. 解压得到 `Tengwar Reader.app`，拖进「应用程序」文件夹。
3. 首次打开会提示「无法验证开发者」——这是 ad-hoc 签名、未做公证的正常现象：
   - 在「应用程序」里 **右键 → 打开**，确认一次即可；或
   - 终端执行：`xattr -dr com.apple.quarantine "/Applications/Tengwar Reader.app"`
4. 想让它接管 `.md` / `.xlsx` / `.csv` 的默认打开方式（在源码目录执行）：

   ```bash
   ./set-default.sh
   ```

> 发布包由 GitHub Actions 在 macOS 上构建，只含应用本体，不含任何用户数据。

## 方式二：从源码构建

要求：macOS 12 及以上 + Xcode 命令行工具（`xcode-select --install`），无第三方依赖。

```bash
git clone https://github.com/Leica-Shen/tengwar-reader.git
cd tengwar-reader
chmod +x build.sh install.sh set-default.sh
./build.sh      # 编译并 ad-hoc 签名 → build/Tengwar Reader.app
./install.sh    # 安装到 ~/Applications（/Applications 无写权限时自动退让）
./set-default.sh   # 可选：设为 .md / .xlsx / .csv 默认打开程序
```

也可以下载 ZIP 后解压，在解压目录里执行同样三条命令。

## 卸载

```bash
rm -rf "$HOME/Applications/Tengwar Reader.app"   # 或 /Applications/…
```

默认打开方式可在「访达 → 显示简介 → 打开方式 → 全部更改」里改回。

## 常见问题

| 现象 | 原因与处理 |
| --- | --- |
| 提示「已损坏，无法打开」 | 下载隔离属性所致，执行上面的 `xattr` 命令 |
| `swiftc: command not found` | 未装命令行工具，`xcode-select --install` |
| 双击 md 仍用别的应用打开 | 跑 `./set-default.sh`，或右键「显示简介」里改「打开方式」 |
| 首次启动有 1 秒左右动画 | 开启动画，点按任意处可跳过 |
