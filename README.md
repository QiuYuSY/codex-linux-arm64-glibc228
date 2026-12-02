# Codex Desktop for Linux ARM64 (glibc 2.28+) + Official Chrome Plugin & MCP

将 OpenAI 官方最新 Linux ARM64 版 **ChatGPT / Codex 桌面版**（`chatgpt_arm64.deb`）重新打包，使其能够在 **Linux ARM64 + glibc 2.28** 环境（Debian 10 / RHEL 8 / Rocky 8 / AlmaLinux 8 / CentOS 8 / 统信 UOS 20 / 银河麒麟 V10 / Jetson L4T 等）直接运行，并自动配置官方 **Chrome 浏览器插件（Native Messaging Host）**、**内置 Browser/Codex 插件** 与 **MCP**。

## 为什么官方包在 glibc 2.28 上装不上 / 跑不起？

对官方 `chatgpt_arm64.deb`（v26.1120.50957）全部 33 个 ELF 的符号版本审计结果：

- 所有 33 个 ELF（含 `ChatGPT` Electron 主程序、`node`、`codex` 静态二进制、`extension-host`、`rg` 等）本身要求的 **`GLIBC` 最高均为 `2.28`**，不需要替换系统 glibc！
- 真正导致 glibc 2.28 系统报错的是以下三组系统库缺口与 `.deb` 依赖声明：
  1. `libstdc++.so.6` 需 `GLIBCXX_3.4.26`（GCC 9+，而 glibc 2.28 发行版自带 GCC 8 仅到 `GLIBCXX_3.4.25`）
  2. `libcrypto.so.3`（OpenSSL 3.0+，glibc 2.28 系统自带 OpenSSL 1.1.1）
  3. `libtss2-esys.so.0` / `libtss2-mu.so.0` / `libtss2-tcti-device.so.0`（`remote-control-device-key.node` 依赖）
  4. 原 `.deb` 的 `Depends:` 强依赖 `libssl3`、`libstdc++6 (>= 9)`、`libgcc-s1`、`libtss2-*`，以及高版本 AppArmor 4.0 规则。

## 本仓库打包方案

1. **在真实 glibc 2.28 ARM64 容器（`almalinux:8`）内构建 `compat-lib/`**：
   - 从 `conda-forge` 提取基于 glibc 2.17 sysroot 编译的 `libstdc++.so.6`（GCC 14，`GLIBCXX_3.4.33`）、`libgcc_s.so.1`、`libcrypto.so.3` / `libssl.so.3`（OpenSSL 3.5）。
   - 在 `almalinux:8`（glibc 2.28）内从源码编译 `tpm2-tss 4.0.1`（`libtss2-esys.so.0`、`libtss2-mu.so.0`、`libtss2-tcti-device.so.0`）。
   - 全量校验所有 `.so` 最高 `GLIBC <= 2.28`。
2. **无损注入，保留官方插件 RSA 签名**：
   - **不修改** 323 MB `ChatGPT` 主程序二进制，**不修改** `resources/plugins/openai-bundled/` 及其 `resources/plugin-signatures/` 签名。
   - 通过包装脚本 `codex-launcher` 注入 `compat-lib/`，并自动检测旧内核 `unprivileged_userns_clone=0` 自动附加 `--no-sandbox`。
3. **自动配置官方 Chrome 插件与 MCP**：
   - 幂等写入 `~/.codex/config.toml`，启用官方内置插件：
     - `chrome@openai-bundled`（通过内置 `node_repl` MCP + Native Host 控制真实 Chrome）
     - `browser@openai-bundled`（应用内浏览器）
     - `codex-app-tools@openai-bundled`（`codex_app` MCP）
     - `unified-computer-use@openai-bundled`（`cua_repl` MCP）
   - 自动向 Chrome / Chromium / Edge / Brave / Opera / Vivaldi 写入 `NativeMessagingHosts/com.openai.codexextension.json`，指向官方 ARM64 `extension-host`（AppImage 模式下自动复制到 `~/.local/share/codex-desktop/extension-host` 防止临时挂载点失效）。
   - 可选附加官方 Google `chrome-devtools-mcp`（传入 `--with-devtools-mcp`）。
4. **同步拉取并重打包官方 Chrome 扩展**：
   - 从 Google 更新接口拉取最新官方 CRX（ID：`hehggadaopoacecdllhhajmbjkdcmajg`）。
   - 自动提取 CRX3 中的原 RSA 公钥注入 `manifest.json` 生成 `*-unpacked.zip`，解决离线"加载已解压的扩展程序"时 ID 变化导致插件显示 `Disconnected` 的问题。

## 使用 GitHub Actions 自动打包

1. 新建一个 GitHub 仓库（公开仓库可免费使用原生 ARM64 Runner `ubuntu-24.04-arm`，全程约 5~8 分钟；私有仓库触发时可将 `runner` 选为 `ubuntu-latest`，会自动启用 QEMU ARM64）。
2. 将本目录推送到仓库：
   ```bash
   cd codex-linux-arm64-glibc228
   git init -b main
   git add .
   git commit -m "Add Linux ARM64 glibc 2.28 Codex Desktop repackager"
   git remote add origin https://github.com/<你的用户名>/<你的仓库名>.git
   git push -u origin main
   ```
3. 在 GitHub 仓库的 **Actions** → **Build Codex Desktop (Linux ARM64 glibc 2.28 + Chrome Plugin & MCP)** → 点击 **Run workflow**。
4. 构建完成后，在 **Releases** 或 **Artifacts** 下载产物：
   - `codex-desktop-<ver>-linux-arm64-glibc228.tar.gz`（推荐，通用免 root 安装）
   - `codex-desktop-<ver>-linux-arm64-glibc228.AppImage`（单文件便携版）
   - `codex-desktop-<ver>-arm64-glibc228.deb`（Debian 10 / UOS / 麒麟 V10 兼容 deb）
   - `codex-chrome-extension-<ext_ver>.crx` 与 `codex-chrome-extension-<ext_ver>-unpacked.zip`

## 在 Linux ARM64 (glibc 2.28) 上安装与使用

### 方式一：便携版 `.tar.gz`（推荐，支持所有 glibc 2.28+ 发行版）
```bash
tar -xzf codex-desktop-*-linux-arm64-glibc228.tar.gz
cd codex-desktop-*-linux-arm64-glibc228
# 用户级安装（默认 ~/.local/opt/codex-desktop），如需同时添加 Google 官方 chrome-devtools-mcp 加 --with-devtools-mcp
./install.sh --with-devtools-mcp
# 启动桌面版
codex-desktop
# 自检依赖、Native Messaging Host 与内置 CLI
codex-desktop --doctor
```

### 方式二：`.AppImage`
```bash
chmod +x codex-desktop-*-linux-arm64-glibc228.AppImage
./codex-desktop-*-linux-arm64-glibc228.AppImage
```

### 方式三：兼容 `.deb`（Debian 10 / UOS / 麒麟 V10）
```bash
sudo apt install ./codex-desktop-*-arm64-glibc228.deb
# 初始化当前用户的官方 Chrome Native Host 与插件配置
chatgpt --setup-chrome --with-devtools-mcp
chatgpt
```

## 安装官方 Chrome 插件（与 Codex 桌面版联动）

1. 解压 `codex-chrome-extension-*-unpacked.zip` 到一个固定目录（不要删除该目录）。
2. 在 Chrome / Chromium 打开 `chrome://extensions/`，开启右上角 **开发者模式（Developer mode）**。
3. 点击 **加载已解压的扩展程序（Load unpacked）**，选择刚才解压的目录。
4. 确认扩展卡片上的 **ID 精确为 `hehggadaopoacecdllhhajmbjkdcmajg`**（已内置官方公钥固定 ID）。
5. 如需支持本地文件上传，点击扩展 **详情（Details）** → 开启 **允许访问文件网址（Allow access to file URLs）**。
6. 启动 `codex-desktop`，重启 Chrome 后即可在 Codex 中直接通过 `@Chrome` 控制已登录的浏览器标签页。

## 常用环境变量

- `CODEX_USE_WAYLAND=1`：在 Wayland 桌面启用原生 Wayland 模式
- `CODEX_DISABLE_SANDBOX=1`：强制附加 `--no-sandbox`（旧内核 `unprivileged_userns_clone=0` 时已自动开启）
- `CODEX_NO_COMPAT_LIB=1`：禁用内置 `compat-lib`（在较新发行版上可用来回退系统库）
