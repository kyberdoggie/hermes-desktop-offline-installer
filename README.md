# Hermes Desktop Offline Installer Toolkit

Offline deployment of Hermes Agent Desktop on Windows machines with no or slow internet access.

---

## Repository Contents

This repository contains **scripts only** — no binaries, no caches. Users must download dependencies themselves and follow the workflow below.

| File | Purpose | Run On |
|------|---------|--------|
| `download-wheels.ps1 / .cmd` | Pre-download Python dependencies to local uv cache | **Windows machine with internet** |
| `download-npm-cache.ps1 / .cmd` | Pre-download npm packages + Electron binary | **Windows machine with internet** |
| `hermes-desktop-offline-install.ps1 / .cmd` | Offline Hermes installation on target machine | **Windows target machine (offline)** |

---

## Full Workflow

### Step 1: Set up working directory

On an **internet-connected packaging machine**, create the following directory structure:

```
D:\hermes_offline\
│
├── download-wheels.cmd              ← from this repo
├── download-wheels.ps1              ← from this repo
├── download-npm-cache.cmd           ← from this repo
├── download-npm-cache.ps1           ← from this repo
├── hermes-desktop-offline-install.cmd  ← from this repo
├── hermes-desktop-offline-install.ps1  ← from this repo
│
├── Hermes-Setup.exe                 ← download manually
├── hermes-agent-main/               ← download and extract
│   ├── pyproject.toml
│   ├── uv.lock
│   ├── scripts/install.ps1
│   ├── apps/desktop/package.json
│   └── ...
│
├── wheels/                          ← created by download-wheels.cmd
├── npm-cache/                       ← created by download-npm-cache.cmd
├── electron-cache/                  ← created by download-npm-cache.cmd
│
├── PortableGit-2.54.0-64-bit.7z.exe
├── python-3.11.9-amd64.exe
├── node-v22.23.0-win-x64.zip
├── uv-x86_64-pc-windows-msvc.zip
├── ripgrep-15.1.0-x86_64-pc-windows-msvc.zip
├── ffmpeg-*-essentials_build.7z
└── vs_BuildTools.exe                ← optional
```

### Step 2: Download dependencies

Place all files in `D:\hermes_offline\`:

| File | Download URL | Notes |
|------|-------------|-------|
| `Hermes-Setup.exe` | https://github.com/NousResearch/hermes-agent/releases | Hermes desktop installer bootstrap |
| `hermes-agent-main/` | https://github.com/NousResearch/hermes-agent/archive/refs/heads/main.zip | Extract and rename to `hermes-agent-main` |
| `PortableGit-2.54.0-64-bit.7z.exe` | https://github.com/git-for-windows/git/releases | Portable Git for Windows |
| `python-3.11.9-amd64.exe` | https://www.python.org/downloads/release/python-3119/ | Python 3.11.9 installer |
| `node-v22.23.0-win-x64.zip` | https://nodejs.org/en/download/ | Node.js v22 portable |
| `uv-x86_64-pc-windows-msvc.zip` | https://github.com/astral-sh/uv/releases | uv package manager |
| `ripgrep-15.1.0-x86_64-pc-windows-msvc.zip` | https://github.com/BurntSushi/ripgrep/releases | ripgrep search tool |
| `ffmpeg-*-essentials_build.7z` | https://github.com/BtbN/FFmpeg-Builds/releases | FFmpeg for TTS/media |
| `vs_BuildTools.exe` | https://visualstudio.microsoft.com/downloads/#build-tools-for-visual-studio-2022 | Optional: C extension build tools |

> **For users in China**: Recommended mirrors are pre-configured in the `.ps1` scripts:
> - PyPI mirror: `https://pypi.tuna.tsinghua.edu.cn/simple`
> - npm mirror: `https://registry.npmmirror.com`
> - Electron mirror: `https://npmmirror.com/mirrors/electron/`

### Step 3: Pre-download caches (on internet machine)

Run the following **on the connected packaging machine**:

**① Download Python dependency cache**
```
Double-click download-wheels.cmd
```
- Uses `uv sync` to download all Python dependencies into `wheels/uv-cache/`
- Output: ~16,500 files, ~500 MB
- Time: 5-15 min (depends on network speed)

**② Download npm + Electron cache**
```
Double-click download-npm-cache.cmd
```
- Uses `npm ci` to download npm packages and Electron binary
- Output: `npm-cache/` (~2,400 files, 200 MB) + `electron-cache/` (1 file, 132 MB)
- Time: 5-10 min

**③ Prepare node_modules**
```
cd hermes-agent-main
npm ci
```
- Installs npm dependencies into `hermes-agent-main/node_modules/`
- Output: ~1.2 GB
- Time: 3-5 min

### Step 4: Offline install on target machine

Copy the entire `D:\hermes_offline\` directory to the target machine (USB drive, network share, external SSD), then:

```
Double-click hermes-desktop-offline-install.cmd
```

The script automatically handles:

| # | Action | Source | Description |
|---|--------|--------|-------------|
| 1 | Unblock downloaded files | — | Unblock-File to avoid Windows security prompts |
| 2 | Install Git | PortableGit*.7z.exe | Extract to %LOCALAPPDATA%\hermes\git\ |
| 3 | Deploy hermes-agent source | hermes-agent-main/ | Copy to %LOCALAPPDATA%\hermes\hermes-agent\ |
| 4 | Patch install.ps1 | — | Modify 6 stages for offline operation |
| 5 | Install uv | uv-*.zip | Extract to %LOCALAPPDATA%\hermes\bin\ |
| 6 | Install Python 3.11 | python-3.11.9-amd64.exe | Silent install |
| 7 | Install Node.js | node-v22*.zip | Extract to %LOCALAPPDATA%\hermes\node\ |
| 8 | Install ripgrep | ripgrep-*.zip | Extract to %LOCALAPPDATA%\hermes\bin\ |
| 9 | Install ffmpeg | ffmpeg*.7z | Extract to %LOCALAPPDATA%\hermes\ffmpeg\ |
| 10 | Copy Python cache | wheels/uv-cache/ | → %LOCALAPPDATA%\hermes\wheels\uv-cache\ |
| 11 | Copy npm/Electron cache | npm-cache/ + electron-cache/ | → %LOCALAPPDATA%\hermes\ |
| 12 | Copy node_modules | hermes-agent-main/node_modules/ | → %LOCALAPPDATA%\hermes\hermes-agent\ |
| 13 | Configure PATH | — | Add to user environment variables |
| 14 | Launch Hermes-Setup.exe | — | Guided final installation |

> **Fully offline** — no network access required during installation.

### Step 5: Post-installation

- **CLI mode**: Open a new command prompt and run `hermes`
- **Desktop app**: Double-click `%LOCALAPPDATA%\hermes\hermes-agent\apps\desktop\release\win-unpacked\Hermes.exe`

---

## Directory Structure After Installation

```
%LOCALAPPDATA%\hermes\
├── bin\              ← uv.exe, rg.exe (tools)
├── git\              ← PortableGit
├── node\             ← Node.js
├── ffmpeg\           ← ffmpeg.exe, ffprobe.exe
├── hermes-agent\     ← Hermes source + venv + node_modules + built Hermes.exe
├── wheels\uv-cache\  ← Python dependency cache
├── npm-cache\        ← npm package cache
└── electron-cache\   ← Electron binary cache
```

---

## Troubleshooting

**Q: Python dependency install fails (setuptools not found)**
A: After running `download-wheels.cmd`, check that `wheels/setuptools-82.0.1-py3-none-any.whl` exists. If not, download it manually and place it in `wheels/`. The offline install script uses `--find-links` to locate it.

**Q: npm ci hangs / doesn't finish**
A: Ensure `hermes-agent-main/node_modules/` has a `.package-lock.json` file (indicating a complete install). The offline installer detects this and skips `npm ci` entirely.

**Q: Desktop build fails**
A: Verify that `electron-cache/` contains the correct Electron version zip. The version must match the `electron` dependency in `hermes-agent-main/apps/desktop/package.json`.

**Q: How to update Hermes version**
A: Download the new hermes-agent source, replace `hermes-agent-main/`, re-run `download-*.cmd` to refresh caches, then re-deploy to the target machine.

**Q: How to change mirror URLs**
A: Edit the mirror variables at the top of `download-wheels.ps1` and `download-npm-cache.ps1`.

---

## License

MIT

---

---

# Hermes Desktop 离线安装工具包

在无网络/弱网络环境的 Windows 机器上离线部署 Hermes Agent Desktop。

---

## 仓库内容

本仓库仅包含脚本，**不含任何二进制文件和缓存**。用户需自行下载依赖后按流程操作。

| 文件 | 用途 | 运行环境 |
|------|------|---------|
| `download-wheels.ps1 / .cmd` | 预下载 Python 依赖到本地 uv 缓存 | **有网络的 Windows 机器** |
| `download-npm-cache.ps1 / .cmd` | 预下载 npm 包 + Electron 到本地缓存 | **有网络的 Windows 机器** |
| `hermes-desktop-offline-install.ps1 / .cmd` | 在离线目标机上完成 Hermes 安装 | **无网络的 Windows 目标机** |

---

## 完整使用流程

### 第一步：准备工作目录

在**有网络的打包机**上创建如下目录结构：

```
D:\hermes_offline\
│
├── download-wheels.cmd              ← 从本仓库复制
├── download-wheels.ps1              ← 从本仓库复制
├── download-npm-cache.cmd           ← 从本仓库复制
├── download-npm-cache.ps1           ← 从本仓库复制
├── hermes-desktop-offline-install.cmd  ← 从本仓库复制
├── hermes-desktop-offline-install.ps1  ← 从本仓库复制
│
├── Hermes-Setup.exe                 ← 用户自行下载
├── hermes-agent-main/               ← 用户自行下载并解压
│   ├── pyproject.toml
│   ├── uv.lock
│   ├── scripts/install.ps1
│   ├── apps/desktop/package.json
│   └── ...
│
├── wheels/                          ← download-wheels.cmd 运行时自动创建
├── npm-cache/                       ← download-npm-cache.cmd 运行时自动创建
├── electron-cache/                  ← download-npm-cache.cmd 运行时自动创建
│
├── PortableGit-2.54.0-64-bit.7z.exe
├── python-3.11.9-amd64.exe
├── node-v22.23.0-win-x64.zip
├── uv-x86_64-pc-windows-msvc.zip
├── ripgrep-15.1.0-x86_64-pc-windows-msvc.zip
├── ffmpeg-*-essentials_build.7z
└── vs_BuildTools.exe                ← 可选
```

### 第二步：自行下载以下依赖

所有文件放在 `D:\hermes_offline\` 根目录下：

| 文件 | 下载地址 | 说明 |
|------|---------|------|
| `Hermes-Setup.exe` | https://github.com/NousResearch/hermes-agent/releases | Hermes 桌面安装引导程序 |
| `hermes-agent-main/` | https://github.com/NousResearch/hermes-agent/archive/refs/heads/main.zip | 下载后解压并改名为 `hermes-agent-main` |
| `PortableGit-2.54.0-64-bit.7z.exe` | https://github.com/git-for-windows/git/releases | 便携版 Git |
| `python-3.11.9-amd64.exe` | https://www.python.org/downloads/release/python-3119/ | Python 3.11 安装包 |
| `node-v22.23.0-win-x64.zip` | https://nodejs.org/en/download/ | Node.js v22 便携版 |
| `uv-x86_64-pc-windows-msvc.zip` | https://github.com/astral-sh/uv/releases | uv 包管理器 |
| `ripgrep-15.1.0-x86_64-pc-windows-msvc.zip` | https://github.com/BurntSushi/ripgrep/releases | ripgrep 搜索工具 |
| `ffmpeg-*-essentials_build.7z` | https://github.com/BtbN/FFmpeg-Builds/releases | ffmpeg 转码工具 |
| `vs_BuildTools.exe` | https://visualstudio.microsoft.com/downloads/#build-tools-for-visual-studio-2022 | 可选：C 扩展编译工具 |

> **中国用户建议使用镜像加速**（脚本中已预配置）：
> - PyPI 镜像：`https://pypi.tuna.tsinghua.edu.cn/simple`
> - npm 镜像：`https://registry.npmmirror.com`
> - Electron 镜像：`https://npmmirror.com/mirrors/electron/`

### 第三步：预下载依赖缓存

在**有网络的打包机**上依次运行：

**① 下载 Python 依赖缓存**
```
双击 download-wheels.cmd
```
- 使用 `uv sync` 从 PyPI 镜像下载所有 Python 依赖到 `wheels/uv-cache/`
- 输出约 16,500 个文件，约 500 MB
- 耗时：5-15 分钟（取决于网络速度）

**② 下载 npm + Electron 缓存**
```
双击 download-npm-cache.cmd
```
- 使用 `npm ci` 下载 npm 包 + Electron 二进制
- 输出 `npm-cache/`（约 2,400 文件，200 MB）+ `electron-cache/`（1 文件，132 MB）
- 耗时：5-10 分钟

**③ 准备 node_modules**
```
cd hermes-agent-main
npm ci
```
- 安装 npm 依赖到 `hermes-agent-main/node_modules/`
- 输出约 1.2 GB
- 耗时：3-5 分钟

### 第四步：在目标机离线安装

把整个 `D:\hermes_offline\` 目录复制到目标机（U盘/网络共享/移动硬盘），然后：

```
双击 hermes-desktop-offline-install.cmd
```

该脚本自动完成：

| # | 操作 | 来源 | 说明 |
|---|------|------|------|
| 1 | 解除下载文件安全锁 | — | Unblock-File，避免 Windows 安全提示 |
| 2 | 安装 Git | PortableGit*.7z.exe | 解压到 %LOCALAPPDATA%\hermes\git\ |
| 3 | 部署 hermes-agent 源码 | hermes-agent-main/ | 复制到 %LOCALAPPDATA%\hermes\hermes-agent\ |
| 4 | patch install.ps1 | — | 自动修改为离线模式 |
| 5 | 安装 uv | uv-*.zip | 解压到 %LOCALAPPDATA%\hermes\bin\ |
| 6 | 安装 Python 3.11 | python-3.11.9-amd64.exe | 静默安装 |
| 7 | 安装 Node.js | node-v22*.zip | 解压到 %LOCALAPPDATA%\hermes\node\ |
| 8 | 安装 ripgrep | ripgrep-*.zip | 解压到 %LOCALAPPDATA%\hermes\bin\ |
| 9 | 安装 ffmpeg | ffmpeg*.7z | 解压到 %LOCALAPPDATA%\hermes\ffmpeg\ |
| 10 | 复制 Python 缓存 | wheels/uv-cache/ | → %LOCALAPPDATA%\hermes\wheels\uv-cache\ |
| 11 | 复制 npm/Electron 缓存 | npm-cache/ + electron-cache/ | → %LOCALAPPDATA%\hermes\ |
| 12 | 复制 node_modules | hermes-agent-main/node_modules/ | → %LOCALAPPDATA%\hermes\hermes-agent\ |
| 13 | 配置 PATH | — | 写入用户环境变量 |
| 14 | 启动 Hermes-Setup.exe | — | 引导完成最终安装 |

> **全程不联网**。Hermes-Setup 运行后会自动使用本地缓存完成 Python 依赖安装和桌面端构建。

### 第五步：安装完成后

- **CLI 模式**：打开新的命令提示符，运行 `hermes`
- **桌面端**：双击 `%LOCALAPPDATA%\hermes\hermes-agent\apps\desktop\release\win-unpacked\Hermes.exe`

---

## 安装完成后的目录结构

```
%LOCALAPPDATA%\hermes\
├── bin\              ← uv.exe, rg.exe（工具）
├── git\              ← PortableGit
├── node\             ← Node.js
├── ffmpeg\           ← ffmpeg.exe, ffprobe.exe
├── hermes-agent\     ← 完整 Hermes 源码 + venv + node_modules + 已构建的 Hermes.exe
├── wheels\uv-cache\  ← Python 依赖缓存
├── npm-cache\        ← npm 包缓存
└── electron-cache\   ← Electron 二进制缓存
---

## 常见问题

**Q: Python 依赖安装失败（找不到 setuptools）**
A: `download-wheels.cmd` 完成后，检查 `wheels/` 下是否有 `setuptools-82.0.1-py3-none-any.whl`。如果没有，可手动下载放到 `wheels/` 目录。离线安装脚本会使用 `--find-links` 定位它。

**Q: npm ci 卡住不动**
A: 确保 `hermes-agent-main/node_modules/` 已完整生成（含 `.package-lock.json` 文件）。新版离线安装脚本会自动检测 node_modules 并跳过 npm ci。

**Q: 桌面版构建失败**
A: 确保 `electron-cache/` 目录包含对应版本的 Electron zip。版本号需与 `hermes-agent-main/apps/desktop/package.json` 中的 electron 声明一致。

**Q: 需要更新 Hermes 版本**
A: 下载新版 hermes-agent 源码替换 `hermes-agent-main/`，重新运行 `download-*.cmd` 刷新缓存，然后重新部署到目标机。

**Q: 如何修改镜像地址**
A: 编辑 `download-wheels.ps1` 和 `download-npm-cache.ps1` 顶部的镜像变量即可。

---

## 许可证

MIT
