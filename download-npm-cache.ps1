<#
.SYNOPSIS
  在有网络的机器上运行，预下载 npm 包和 Electron 二进制到缓存目录。
  离线安装时可恢复这些缓存，让 npm ci --offline 从本地安装。

用法:
  .\download-npm-cache.ps1
  .\download-npm-cache.ps1 -RepoPath D:\path\to\hermes-agent
#>

param(
    [string]$RepoPath = ""
)

$ErrorActionPreference = 'Continue'
$script:ExitCode = 0

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

Write-Host '============================================'
Write-Host '  Hermes Desktop - 下载 npm/Electron 缓存'
Write-Host '============================================'

try {
    # 确定仓库路径
    if (-not $RepoPath) {
        # 优先用 hermes-agent-main.zip（GitHub 源码快照），
        # 不要用 hermes-agent-2026.6.19.zip（可能是其他构件）
        $zipCandidates = @(
            (Join-Path $ScriptDir 'hermes-agent-main.zip'),
            (Join-Path $ScriptDir 'hermes-agent.zip')
        )
        $zip = $null
        foreach ($zc in $zipCandidates) {
            if (Test-Path -LiteralPath $zc) { $zip = Get-Item -LiteralPath $zc; break }
        }
        if (-not $zip) {
            # 兜底：任意 hermes-agent*.zip
            $zip = Get-ChildItem -LiteralPath $ScriptDir -Filter 'hermes-agent*.zip' -File -ErrorAction SilentlyContinue | Select-Object -First 1
        }
        if (-not $zip) { throw "找不到 hermes-agent 仓库或 zip 文件" }
        Write-Host "正在解压 $($zip.Name) ..."
        $extractDir = Join-Path $ScriptDir 'hermes-agent-main'
        Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue
        Expand-Archive -LiteralPath $zip.FullName -DestinationPath $ScriptDir -Force
        # Expand-Archive 会在 ScriptDir 下创建 zip 内部的根目录名
        # 找到它
        $extracted = Get-ChildItem -LiteralPath $ScriptDir -Directory -Filter 'hermes-agent*' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if (-not $extracted) { throw "解压后找不到目录" }
        $RepoPath = $extracted.FullName
        Write-Host "  目录: $RepoPath"
    }

    if (-not (Test-Path (Join-Path $RepoPath 'package-lock.json'))) { throw "$RepoPath 中未找到 package-lock.json" }
    if (-not (Test-Path (Join-Path $RepoPath 'apps\desktop\package.json'))) { throw "$RepoPath 中未找到 apps/desktop/package.json" }

    if (-not (Get-Command node -ErrorAction SilentlyContinue)) { throw "需要 Node.js，请先安装 https://nodejs.org" }
    if (-not (Get-Command npm -ErrorAction SilentlyContinue)) { throw "需要 npm" }

    $npmCacheDir = Join-Path $ScriptDir 'npm-cache'
    $electronCacheDir = Join-Path $ScriptDir 'electron-cache'

    Remove-Item -LiteralPath $npmCacheDir -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $electronCacheDir -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Path $npmCacheDir -Force | Out-Null
    New-Item -ItemType Directory -Path $electronCacheDir -Force | Out-Null

    # npm 镜像：中国用户用 npmmirror.com（淘宝镜像，最全最快）
    # npm 不支持多 registry 自动 fallback，只设一个主镜像
    # Electron 二进制也从镜像下载
    $prevNpmCache = $env:npm_config_cache
    $prevElectronCache = $env:ELECTRON_CACHE
    $prevNpmRegistry = $env:npm_config_registry
    $prevElectronMirror = $env:ELECTRON_MIRROR
    $env:npm_config_cache = $npmCacheDir
    $env:ELECTRON_CACHE = $electronCacheDir
    if (-not $env:npm_config_registry) {
        $env:npm_config_registry = "https://registry.npmmirror.com"
        $env:ELECTRON_MIRROR = "https://npmmirror.com/mirrors/electron/"
    }
    # 注意：少部分包（如企业级私有包）npmmirror 可能没有
    # 如果 npm ci 失败，可清掉环境变量重试 set npm_config_registry=
    # 或直接用官方源：set npm_config_registry=https://registry.npmjs.org

    Push-Location $RepoPath
    try {
        Write-Host "仓库: $RepoPath"
        Write-Host "npm 镜像: $($env:npm_config_registry)"
        Write-Host "npm 缓存: $npmCacheDir"
        Write-Host "Electron 缓存: $electronCacheDir"
        Write-Host "Electron 镜像: $($env:ELECTRON_MIRROR)"
        Write-Host ""
        Write-Host "--- 步骤 1/1: npm ci（下载所有 JS 包 + Electron） ---"
        Write-Host "这会下载 ~200-300MB 包（含 Electron ~150MB），可能需要 5-15 分钟。"
        Write-Host ""

        npm ci 2>&1
        if ($LASTEXITCODE -ne 0) { throw "npm ci 失败" }

        # 额外下载 Electron 二进制（npm postinstall 可能静默失败）
        Write-Host ""
        Write-Host "--- 下载 Electron 二进制 ---"
        $electronPkg = Join-Path $RepoPath 'node_modules\electron'
        $electronVer = $null
        $pkgJson = Join-Path $electronPkg 'package.json'
        if (Test-Path $pkgJson) {
            $electronVer = (Get-Content $pkgJson -Raw | ConvertFrom-Json).version
        }
        if ($electronVer) {
            Write-Host "  Electron v$electronVer"
            Push-Location $electronPkg
            $verDir = Join-Path $electronCacheDir $electronVer
            New-Item -ItemType Directory -Path $verDir -Force | Out-Null
            $arch = if ([Environment]::Is64BitOperatingSystem) { 'x64' } else { 'ia32' }
            $zipName = "electron-v$electronVer-win32-$arch.zip"
            $zipPath = Join-Path $verDir $zipName

            # 方案 1: 已有 dist/ → 直接打包成 cache
            if (Test-Path 'dist\electron.exe') {
                Write-Host "  从已有 dist/ 打包到缓存..."
                Compress-Archive -Path 'dist\*' -DestinationPath $zipPath -Force
                if ((Get-Item $zipPath).Length -gt 1MB) {
                    Write-Host "  [OK] 已从 dist/ 创建 Electron 缓存: $zipName"
                    Pop-Location
                    return
                }
            }

            # 方案 2: 运行 install.js
            if (Test-Path 'install.js') {
                Remove-Item -LiteralPath 'dist' -Recurse -Force -ErrorAction SilentlyContinue
                Write-Host "  运行 install.js 下载..."
                & node install.js 2>&1
                if ($LASTEXITCODE -eq 0 -and (Test-Path $zipPath)) {
                    Write-Host "  [OK] Electron 二进制已下载到缓存"
                    Pop-Location
                    return
                }
            }

            # 方案 3: 直接 HTTP 下载
            Write-Host "  直接 HTTP 下载..."
            $url = "$env:ELECTRON_MIRROR$electronVer/$zipName"
            Write-Host "  URL: $url"
            try {
                Invoke-WebRequest -Uri $url -OutFile $zipPath -UseBasicParsing -TimeoutSec 300
                if ((Get-Item $zipPath).Length -gt 1MB) { Write-Host "  [OK] 下载完成" }
                else { throw "文件过小" }
            } catch {
                Write-Host "  [WARN] 所有下载方式均失败: $_"
                Write-Host "  [INFO] 可手动下载放到 $verDir 目录"
                Write-Host "  下载链接: https://github.com/electron/electron/releases/download/v$electronVer/$zipName"
            }
            Pop-Location
        } else {
            Write-Host '  [WARN] 无法获取 Electron 版本'
        }

        $npmSize = (Get-ChildItem -LiteralPath $npmCacheDir -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        $elecSize = (Get-ChildItem -LiteralPath $electronCacheDir -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        $npmFileCount = (Get-ChildItem -LiteralPath $npmCacheDir -Recurse -File -ErrorAction SilentlyContinue).Count
        $elecFileCount = (Get-ChildItem -LiteralPath $electronCacheDir -Recurse -File -ErrorAction SilentlyContinue).Count

        Write-Host ""
        Write-Host "============================================"
        Write-Host "  完成"
        Write-Host "============================================"
        Write-Host "  npm 缓存: {0:N1} MB（{1} 文件）" -f ($npmSize / 1MB), $npmFileCount
        Write-Host "  Electron 缓存: {0:N1} MB（{1} 文件）" -f ($elecSize / 1MB), $elecFileCount
        Write-Host ""
        Write-Host "把这两个目录拷贝到离线安装包:"
        Write-Host "  $npmCacheDir"
        Write-Host "  $electronCacheDir"
    } finally {
        Pop-Location
        $env:npm_config_cache = $prevNpmCache
        $env:ELECTRON_CACHE = $prevElectronCache
        if ($prevNpmRegistry) { $env:npm_config_registry = $prevNpmRegistry } else { Remove-Item Env:\npm_config_registry -ErrorAction SilentlyContinue }
        if ($prevElectronMirror) { $env:ELECTRON_MIRROR = $prevElectronMirror } else { Remove-Item Env:\ELECTRON_MIRROR -ErrorAction SilentlyContinue }
    }
} catch {
    Write-Host "`n[ERROR] $_"
    $script:ExitCode = 1
}

Read-Host "按 Enter 退出"
exit $script:ExitCode
