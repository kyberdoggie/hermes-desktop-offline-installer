<#
.SYNOPSIS
  在有网络的机器上运行，下载 hermes-agent 所有 Python 依赖的 whl 文件
  到 wheels\ 目录。随后可将 wheels\ 拷贝到离线安装包中使用。

用法:
  .\download-wheels.ps1
  .\download-wheels.ps1 -RepoPath D:\path\to\hermes-agent
#>

param(
    [string]$RepoPath = ""
)

$ErrorActionPreference = 'Continue'
$script:ExitCode = 0

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

Write-Host '============================================'
Write-Host '  Hermes Desktop - 下载 Python 依赖缓存'
Write-Host '============================================'

try {
    # 确定仓库路径
    if (-not $RepoPath) {
        # 优先用 hermes-agent-main.zip（GitHub 源码快照）
        $zipCandidates = @(
            (Join-Path $ScriptDir 'hermes-agent-main.zip'),
            (Join-Path $ScriptDir 'hermes-agent.zip')
        )
        $zip = $null
        foreach ($zc in $zipCandidates) {
            if (Test-Path -LiteralPath $zc) { $zip = Get-Item -LiteralPath $zc; break }
        }
        if (-not $zip) {
            $zip = Get-ChildItem -LiteralPath $ScriptDir -Filter 'hermes-agent*.zip' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -First 1
        }
        if (-not $zip) { throw "找不到 hermes-agent 仓库或 zip 文件" }
        Write-Host "正在解压 $($zip.Name) ..."
        Expand-Archive -LiteralPath $zip.FullName -DestinationPath $ScriptDir -Force
        $extracted = Get-ChildItem -LiteralPath $ScriptDir -Directory -Filter 'hermes-agent*' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if (-not $extracted) { throw "解压后找不到目录" }
        $RepoPath = $extracted.FullName
        Write-Host "  目录: $RepoPath"
    }

    if (-not (Test-Path (Join-Path $RepoPath 'uv.lock'))) { throw "$RepoPath 中未找到 uv.lock" }
    if (-not (Test-Path (Join-Path $RepoPath 'pyproject.toml'))) { throw "$RepoPath 中未找到 pyproject.toml" }

    Write-Host "仓库路径: $RepoPath"
    Write-Host ""

    # 检查 uv
    if (-not (Get-Command uv -ErrorAction SilentlyContinue)) {
        Write-Host "未找到 uv，正在安装..."
        if ($env:OS -eq 'Windows_NT') {
            powershell -NoProfile -ExecutionPolicy Bypass -Command "iex (irm https://releases.astral.sh/uv/install.ps1)"
        } else {
            curl -LsSf https://releases.astral.sh/uv/install.sh | sh
        }
    }
    if (-not (Get-Command uv -ErrorAction SilentlyContinue)) { throw "uv 安装失败" }

    $wheelsDir = Join-Path $ScriptDir 'wheels'
    Remove-Item -LiteralPath $wheelsDir -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Path $wheelsDir -Force | Out-Null

    Push-Location $RepoPath
    try {
        Write-Host ""
        Write-Host "--- 步骤 1/2: uv export → requirements.txt ---"
        $reqFile = Join-Path $wheelsDir 'requirements.txt'
        uv export --extra all --locked --no-dev --no-header -o $reqFile
        if ($LASTEXITCODE -ne 0) { throw "uv export 失败" }
        Write-Host "  [OK] 已导出到 $reqFile"

        Write-Host ""
        Write-Host "--- 步骤 2/2: uv sync（下载所有 Python 依赖） ---"
        Write-Host "正在下载依赖包（~50-80MB，uv 自动处理编译）..."
        # pip download 遇到需要编译的 sdist 会失败（缺 VC Build Tools）
        # uv 自带编译隔离，能处理所有情况
        # 超时延长到 300s
        # PyPI 源必须与 uv.lock 中的官方 files.pythonhosted.org URL 保持一致；不要用镜像生成离线 cache
        $prevTimeout = $env:UV_HTTP_TIMEOUT
        $prevIndexUrl = $env:UV_INDEX_URL
        $prevExtraUrl = $env:UV_EXTRA_INDEX_URL
        # 国内使用清华镜像做为主索引，pypi.org 做备索引（镜像缺少的包从官方下载）
        $env:UV_INDEX_URL = "https://pypi.tuna.tsinghua.edu.cn/simple"
        $env:UV_EXTRA_INDEX_URL = "https://pypi.org/simple"
        $env:UV_HTTP_TIMEOUT = "600"
        Write-Host "  主索引: $($env:UV_INDEX_URL)"
        Write-Host "  备索引: $($env:UV_EXTRA_INDEX_URL)"
        Write-Host "  超时: $($env:UV_HTTP_TIMEOUT)s"
        $script:uvSyncFailed = $false
        Push-Location $RepoPath
        try {
            $prevProjectEnv = $env:UV_PROJECT_ENVIRONMENT
            $tmpVenv = Join-Path $env:TEMP ('hermes-venv-' + [guid]::NewGuid().ToString('N'))
            $env:UV_PROJECT_ENVIRONMENT = $tmpVenv
            # 使用系统 uv cache（已有大量缓存），不创建 tmp cache
            # 不使用 --locked（lockfile 中 URL 指向 files.pythonhosted.org，国内 DNS 被屏蔽）
            # --python 3.11 确保下载 cp311 兼容的 wheel
            uv sync --extra all --python 3.11 --no-dev 2>&1
            $syncOk = $LASTEXITCODE
            $env:UV_PROJECT_ENVIRONMENT = $prevProjectEnv
            Pop-Location
            if ($syncOk -ne 0) { $script:uvSyncFailed = $true; throw "uv sync --locked 失败" }
            # 从系统 uv cache 复制到 wheels/uv-cache
            $uvCache = (& uv cache dir 2>&1 | Select-Object -First 1).Trim()
            if (-not $uvCache) { $uvCache = "$env:LOCALAPPDATA\uv\cache" }
            Write-Host "  系统 uv 缓存路径: $uvCache"
            $wheelsCacheDir = Join-Path $wheelsDir 'uv-cache'
            Remove-Item -LiteralPath $wheelsCacheDir -Recurse -Force -ErrorAction SilentlyContinue
            Write-Host "  正在复制系统 uv 缓存（含所有已下载的包）..."
            Copy-Item -LiteralPath $uvCache -Destination $wheelsCacheDir -Recurse -Force
            $cacheSize = (Get-ChildItem -LiteralPath $wheelsCacheDir -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
            $cacheFiles = (Get-ChildItem -LiteralPath $wheelsCacheDir -Recurse -File -ErrorAction SilentlyContinue).Count
            Write-Host "  缓存已复制: {0:N1} MB（{1} 文件）" -f ($cacheSize / 1MB), $cacheFiles
        # 清理缓存中的残留临时目录
        $leftoverTmps = Get-ChildItem -LiteralPath $wheelsCacheDir -Directory -Filter ".tmp*" -ErrorAction SilentlyContinue
        $leftoverTmps | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        if ($leftoverTmps) { Write-Host "  已清理 $($leftoverTmps.Count) 个残留临时目录" }
        } finally {
            if ($tmpVenv) { Remove-Item -LiteralPath $tmpVenv -Recurse -Force -ErrorAction SilentlyContinue }
        }
        if (-not (Test-Path -LiteralPath (Join-Path $wheelsDir 'uv-cache'))) { throw "未生成 uv-cache 目录" }

        $totalSize = (Get-ChildItem -LiteralPath $wheelsDir -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        $cacheFiles = (Get-ChildItem -LiteralPath (Join-Path $wheelsDir 'uv-cache') -Recurse -File -ErrorAction SilentlyContinue).Count

        Write-Host ""
        Write-Host "============================================"
        Write-Host "  完成"
        Write-Host "============================================"
        Write-Host "  缓存文件数: $cacheFiles 个"
        $sizeFormatted = "{0:N1}" -f ($totalSize / 1MB)
        Write-Host "  总大小: $sizeFormatted MB"
        Write-Host ""
        Write-Host "把 wheels\ 整个目录拷贝到离线安装包的 D:\hermes_app\ 下即可。"
    } finally {
        Pop-Location
    }
} catch {
    Write-Host "`n[ERROR] $_"
    $script:ExitCode = 1
}

Read-Host "按 Enter 退出"
exit $script:ExitCode