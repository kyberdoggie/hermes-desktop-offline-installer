<#
.SYNOPSIS
  Hermes Desktop 离线前置安装脚本
  预装所有离线依赖包后启动 Hermes-Setup.exe
#>

[CmdletBinding()]
param(
    [switch]$Check,
    [switch]$NoStart
)

$ErrorActionPreference = 'Continue'
$script:ExitCode = 0

try { [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false) } catch {}

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$HermesHome = Join-Path $env:LOCALAPPDATA 'hermes'
$HermesBin = Join-Path $HermesHome 'bin'
$HermesGitRoot = Join-Path $HermesHome 'git'
$HermesGitPath = Join-Path $HermesGitRoot 'bin'
$HermesNodePath = Join-Path $HermesHome 'node'
$HermesFfmpegPath = Join-Path $HermesHome 'ffmpeg'
$HermesAgentPath = Join-Path $HermesHome 'hermes-agent'

function Write-Section([string]$Text) {
    Write-Host "`n-------------------------------------------"
    Write-Host $Text
    Write-Host '-------------------------------------------'
}

function Test-File([string]$Name, [string]$Label, [switch]$Required) {
    $path = Join-Path $ScriptDir $Name
    if (Test-Path -LiteralPath $path) {
        Write-Host "  [OK] $Label`: $Name"
        return $true
    }
    $prefix = if ($Required) { '[FAIL]' } else { '[WARN]' }
    Write-Host "  $prefix 缺少 $Label`: $Name"
    return $false
}

function Find-7Zip([switch]$Quiet) {
    $candidates = @(
        (Join-Path $ScriptDir '7z.exe'),
        (Join-Path $ScriptDir '7za.exe'),
        (Join-Path $HermesGitRoot 'usr\bin\7z.exe'),
        (Join-Path $HermesGitRoot 'mingw64\bin\7z.exe'),
        'C:\Program Files\7-Zip\7z.exe',
        'C:\Program Files (x86)\7-Zip\7z.exe'
    )
    foreach ($c in $candidates) { if (Test-Path -LiteralPath $c) { return $c } }
    $cmd = Get-Command 7z.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $cmd = Get-Command 7za.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Unblock-OfflineFiles {
    Write-Section '[阶段 0] 解除下载文件安全锁'
    Get-ChildItem -LiteralPath $ScriptDir -File -ErrorAction SilentlyContinue | ForEach-Object {
        try { Unblock-File -LiteralPath $_.FullName -ErrorAction SilentlyContinue } catch {}
    }
    Write-Host '  [OK] Unblock-File 完成'
}

function Invoke-Preflight {
    Write-Section '[预检] 离线包检查'
    $script:PrecheckFailed = $false
    if (-not (Test-File 'Hermes-Setup.exe' 'Hermes 桌面安装器' -Required)) { $script:PrecheckFailed = $true }
    if (-not (Test-File 'PortableGit-2.54.0-64-bit.7z.exe' '便携 Git' -Required)) { $script:PrecheckFailed = $true }
    if (-not (Test-File 'uv-x86_64-pc-windows-msvc.zip' 'uv' -Required)) { $script:PrecheckFailed = $true }
    if (-not (Test-File 'node-v22.23.0-win-x64.zip' 'Node.js v22' -Required)) { $script:PrecheckFailed = $true }
    if (-not (Test-File 'ripgrep-15.1.0-x86_64-pc-windows-msvc.zip' 'ripgrep' -Required)) { $script:PrecheckFailed = $true }

    $script:PythonInstaller = Get-ChildItem -LiteralPath $ScriptDir -Filter 'python-3.11.*-amd64.exe' -File -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
    if ($script:PythonInstaller) {
        Write-Host "  [OK] Python 3.11 安装包: $($script:PythonInstaller.Name)"
    } else {
        $otherPython = Get-ChildItem -LiteralPath $ScriptDir -Filter 'python-3.*-amd64.exe' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -First 1
        if ($otherPython) { Write-Host "  [WARN] 发现 $($otherPython.Name)，但 Hermes 官方安装脚本要求 Python 3.11；请补充 python-3.11.x-amd64.exe" }
        else { Write-Host '  [WARN] 未找到 python-3.11.x-amd64.exe，离线环境无法创建 Hermes Python 3.11 venv' }
    }

    $script:Ffmpeg7z = Get-ChildItem -LiteralPath $ScriptDir -Filter 'ffmpeg-*-essentials_build.7z' -File -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
    if ($script:Ffmpeg7z) { Write-Host "  [OK] ffmpeg 包: $($script:Ffmpeg7z.Name)" } else { Write-Host '  [WARN] 未找到 ffmpeg 7z 包，TTS 转码可能受影响' }

    $script:HermesAgentZip = $null
    $zipCandidates = @(
        (Join-Path $ScriptDir 'hermes-agent-main.zip'),
        (Join-Path $ScriptDir 'hermes-agent.zip')
    )
    foreach ($zc in $zipCandidates) {
        if (Test-Path -LiteralPath $zc) { $script:HermesAgentZip = Get-Item -LiteralPath $zc; break }
    }
    if (-not $script:HermesAgentZip) {
        $script:HermesAgentZip = Get-ChildItem -LiteralPath $ScriptDir -Filter 'hermes-agent*.zip' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -First 1
    }
    if (Test-Path -LiteralPath (Join-Path $ScriptDir 'hermes-agent')) {
        Write-Host "  [OK] 发现 hermes-agent 目录: $(Join-Path $ScriptDir 'hermes-agent')"
    } elseif (Test-Path -LiteralPath (Join-Path $ScriptDir 'hermes-agent-main')) {
        Write-Host "  [OK] 发现已解压 hermes-agent-main 目录: $(Join-Path $ScriptDir 'hermes-agent-main')"
    } elseif ($script:HermesAgentZip) {
        Write-Host "  [OK] 发现 hermes-agent 仓库快照: $($script:HermesAgentZip.Name)"
    } else {
        Write-Host '  [WARN] 未发现 hermes-agent 仓库快照，安装器可能联网获取'
    }

    $extractedFfmpeg = Find-ExtractedFfmpeg
    $sevenZip = Find-7Zip -Quiet
    if ($extractedFfmpeg) {
        Write-Host "  [OK] 已发现手动解压的 ffmpeg: $($extractedFfmpeg.FullName)"
    } elseif ($script:Ffmpeg7z -and -not $sevenZip) {
        Write-Host '  [WARN] 未找到 7z.exe，无法解压 .7z 格式的 ffmpeg'
    } elseif ($script:Ffmpeg7z) {
        Write-Host "  [OK] 7z 解压器: $sevenZip"
    }
}

function Ensure-Dir([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -ItemType Directory -Path $Path -Force | Out-Null }
}

function Expand-HermesAgentZipSlim([string]$ZipPath, [string]$Destination) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    Remove-Item -LiteralPath $Destination -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    $skipPrefixes = @('website/','docs/','tests/','.github/','optional-skills/','skills/','web/','packaging/homebrew/')
    $copied = 0
    $skipped = 0
    $zip = [IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        $root = $null
        $first = $zip.Entries | Where-Object { $_.FullName -and $_.FullName.Contains('/') } | Select-Object -First 1
        if ($first) { $root = ($first.FullName -split '/')[0] + '/' }
        foreach ($entry in $zip.Entries) {
            if ([string]::IsNullOrWhiteSpace($entry.FullName) -or $entry.FullName.EndsWith('/')) { continue }
            $rel = $entry.FullName
            if ($root -and $rel.StartsWith($root)) { $rel = $rel.Substring($root.Length) }
            if ([string]::IsNullOrWhiteSpace($rel)) { continue }
            $relNorm = $rel.Replace('\','/')
            $shouldSkip = $false
            foreach ($prefix in $skipPrefixes) {
                if ($relNorm.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { $shouldSkip = $true; break }
            }
            if ($shouldSkip) { $skipped++; continue }
            $dest = Join-Path $Destination ($relNorm.Replace('/', [IO.Path]::DirectorySeparatorChar))
            $parent = Split-Path -Parent $dest
            if ($parent -and -not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dest, $true)
            $copied++
        }
    } finally {
        $zip.Dispose()
    }
    Write-Host "  [OK] hermes-agent zip 精简解压完成：复制 $copied 个文件，跳过 $skipped 个非安装文件"
}

function Test-HermesAgentSkipPath([string]$RelativePath) {
    $rel = $RelativePath.Replace('\','/')
    $skipPrefixes = @('website/','docs/','tests/','.github/','optional-skills/','skills/','web/','packaging/homebrew/')
    foreach ($prefix in $skipPrefixes) {
        if ($rel.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Copy-HermesAgentDirectorySlim([string]$Source, [string]$Destination) {
    Remove-Item -LiteralPath $Destination -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    $sourceRoot = (Resolve-Path -LiteralPath $Source).Path.TrimEnd('\')
    $copied = 0
    $skipped = 0
    Get-ChildItem -LiteralPath $sourceRoot -Recurse -File -Force | ForEach-Object {
        $rel = $_.FullName.Substring($sourceRoot.Length).TrimStart('\')
        if (Test-HermesAgentSkipPath $rel) { $script:__HermesCopySkipped++; return }
        $dest = Join-Path $Destination $rel
        $parent = Split-Path -Parent $dest
        if ($parent -and -not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        Copy-Item -LiteralPath $_.FullName -Destination $dest -Force
        $script:__HermesCopyCopied++
    }
    $copied = [int]$script:__HermesCopyCopied
    $skipped = [int]$script:__HermesCopySkipped
    Remove-Variable -Name __HermesCopyCopied,__HermesCopySkipped -Scope Script -ErrorAction SilentlyContinue
    Write-Host "  [OK] hermes-agent 目录精简复制完成：复制 $copied 个文件，跳过 $skipped 个非安装文件"
}

function Copy-DirectoryContents([string]$Source, [string]$Destination) {
    Remove-Item -LiteralPath $Destination -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    Get-ChildItem -LiteralPath $Source -Force | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination $Destination -Recurse -Force
    }
}
function Expand-ZipSingleRoot([string]$ZipPath, [string]$Destination) {
    $tmp = Join-Path $env:TEMP ([IO.Path]::GetFileNameWithoutExtension($ZipPath) + '-' + [guid]::NewGuid().ToString('N'))
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $Destination -Recurse -Force -ErrorAction SilentlyContinue
    Expand-Archive -LiteralPath $ZipPath -DestinationPath $tmp -Force
    $roots = @(Get-ChildItem -LiteralPath $tmp -Directory)
    if ($roots.Count -eq 1) { Move-Item -LiteralPath $roots[0].FullName -Destination $Destination -Force }
    else {
        New-Item -ItemType Directory -Path $Destination -Force | Out-Null
        Get-ChildItem -LiteralPath $tmp | Move-Item -Destination $Destination -Force
    }
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
function Install-Git {
    Write-Section '[阶段 1/8] PortableGit'
    $gitExe = Join-Path $HermesGitPath 'git.exe'
    if (Test-Path -LiteralPath $gitExe) { Write-Host "  [SKIP] 已安装: $HermesGitRoot"; return }
    $installer = Join-Path $ScriptDir 'PortableGit-2.54.0-64-bit.7z.exe'
    if (-not (Test-Path -LiteralPath $installer)) { Write-Host '  [FAIL] 找不到 PortableGit 包'; return }
    Write-Host '  正在解压 ...'
    $p = Start-Process -FilePath $installer -ArgumentList @("-o$HermesGitRoot", '-y') -Wait -PassThru -NoNewWindow
    if ((Test-Path -LiteralPath $gitExe) -and $p.ExitCode -eq 0) { Write-Host '  [OK] PortableGit 安装完成' } else { Write-Host "  [WARN] 可能未完整解压 exit=$($p.ExitCode)" }
}

function Install-HermesAgent {
    Write-Section '[阶段 2/8] hermes-agent 仓库'
    $readme = Join-Path $HermesAgentPath 'README.md'
    $installScript = Join-Path $HermesAgentPath 'scripts\install.ps1'
    if ((Test-Path -LiteralPath $readme) -and (Test-Path -LiteralPath $installScript)) {
        Write-Host "  [SKIP] 已存在: $HermesAgentPath"
    } elseif (Test-Path -LiteralPath (Join-Path $ScriptDir 'hermes-agent')) {
        Write-Host '  正在复制 hermes-agent 目录快照 ...'
        Copy-HermesAgentDirectorySlim -Source (Join-Path $ScriptDir 'hermes-agent') -Destination $HermesAgentPath
    } elseif (Test-Path -LiteralPath (Join-Path $ScriptDir 'hermes-agent-main')) {
        Write-Host '  正在复制已解压 hermes-agent-main 目录 ...'
        Copy-HermesAgentDirectorySlim -Source (Join-Path $ScriptDir 'hermes-agent-main') -Destination $HermesAgentPath
    } elseif ($script:HermesAgentZip) {
        Write-Host "  正在精简解压: $($script:HermesAgentZip.Name)"
        Expand-HermesAgentZipSlim -ZipPath $script:HermesAgentZip.FullName -Destination $HermesAgentPath
    } else {
        Write-Host '  [WARN] 未提供 hermes-agent 快照，安装器可能需要联网'
        return
    }

    if ((Test-Path -LiteralPath $readme) -and (Test-Path -LiteralPath $installScript)) {
        Write-Host "  [OK] hermes-agent 已就绪: $HermesAgentPath"
        [Environment]::SetEnvironmentVariable('HERMES_SETUP_DEV_REPO_ROOT', $HermesAgentPath, 'User')
        $env:HERMES_SETUP_DEV_REPO_ROOT = $HermesAgentPath
        Write-Host '  [OK] 已设置 HERMES_SETUP_DEV_REPO_ROOT'
        Ensure-HermesAgentGitRepo
        Patch-OfflineInstallScript
    } else {
        Write-Host '  [FAIL] hermes-agent 快照结构异常：缺少 README.md 或 scripts\install.ps1'
        $script:ExitCode = 1
    }
}
function Ensure-HermesAgentGitRepo {
    $git = Join-Path $HermesGitPath 'git.exe'
    if (-not (Test-Path -LiteralPath $git)) { $git = 'git' }
    if (-not (Test-Path -LiteralPath $HermesAgentPath)) { return }
    Push-Location $HermesAgentPath
    try {
        $isRepo = $false
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try { & $git rev-parse --is-inside-work-tree *> $null } finally { $ErrorActionPreference = $prevEap }
        if ($LASTEXITCODE -eq 0) { $isRepo = $true }
        if (-not $isRepo) {
            Write-Host '  [INFO] 正在初始化本地 git repo（避免安装器联网 clone）...'
            & $git init -b main 2>$null
            & $git config core.autocrlf false 2>$null
            & $git config user.email 'offline-hermes@local' 2>$null
            & $git config user.name 'Offline Installer' 2>$null
            & $git add -A 2>$null
            & $git commit -m 'offline snapshot' 2>$null
        }
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try { $origin = & $git remote get-url origin 2>$null } finally { $ErrorActionPreference = $prevEap }
        if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($origin)) {
            & $git remote add origin $HermesAgentPath 2>$null
        } else {
            & $git remote set-url origin $HermesAgentPath 2>$null
        }
        Write-Host '  [OK] 本地 git repo 已就绪'
    } finally {
        Pop-Location
    }
}

function Patch-OfflineInstallScript {
    $target = Join-Path $HermesAgentPath 'scripts\install.ps1'
    if (-not (Test-Path -LiteralPath $target)) {
        Write-Host '  [FAIL] 找不到 hermes-agent\scripts\install.ps1，无法 patch 离线安装逻辑'
        $script:ExitCode = 1
        return
    }

    Write-Host '  [INFO] 正在 patch install.ps1（离线兼容模式）...'
    $content = Get-Content -LiteralPath $target -Raw -Encoding UTF8

    $offlineDepsFunctionLines = @(
        'function Install-Dependencies-Offline {',
        '    Write-Info "Offline: installing Python dependencies from local uv cache only..."',
        '    Push-Location $InstallDir',
        '    try {',
        '        Resolve-UvCmd',
        '        $env:UV_CACHE_DIR = "$HermesHome\wheels\uv-cache"',
        '        $env:UV_OFFLINE = "1"',
        '        Remove-Item Env:UV_INDEX_URL -ErrorAction SilentlyContinue',
        '        Remove-Item Env:UV_EXTRA_INDEX_URL -ErrorAction SilentlyContinue',
        '        $env:UV_PROJECT_ENVIRONMENT = "$InstallDir\venv"',
        '        if (-not $NoVenv) {',
        '            $venvDir = Join-Path $InstallDir "venv"',
        '            if (Test-Path $venvDir) { Remove-Item -LiteralPath $venvDir -Recurse -Force -ErrorAction SilentlyContinue }',
        '            Invoke-NativeWithRelaxedErrorAction { & $UvCmd venv venv --python $PythonVersion }',
        '            if ($LASTEXITCODE -ne 0) { throw "Offline venv creation failed for Python $PythonVersion. Ensure the required Python is available to uv on the offline machine." }',
        '            $env:VIRTUAL_ENV = "$InstallDir\venv"',
        '            $venvPythonExe = Join-Path $InstallDir "venv\Scripts\python.exe"',
        '            if (Test-Path $venvPythonExe) { $env:UV_PYTHON = $venvPythonExe }',
        '        }',
        '        if (-not (Test-Path "uv.lock")) { throw "Offline dependency install requires uv.lock" }',
        '        # Install setuptools in venv first (build-system.requires for hermes-agent)',
        '        # Use --find-links to locate the bundled setuptools wheel in wheels/',
        '        $setupWhl = Join-Path $HermesHome "wheels\setuptools-82.0.1-py3-none-any.whl"',
        '        if (Test-Path $setupWhl) {',
        '            Invoke-NativeWithRelaxedErrorAction { & $UvCmd pip install "setuptools>=77.0,<83" --offline --no-build-isolation --find-links (Split-Path $setupWhl) }',
        '        } else {',
        '            Write-Warn "setuptools wheel not found at $setupWhl, trying from cache..."',
        '            Invoke-NativeWithRelaxedErrorAction { & $UvCmd pip install "setuptools>=77.0,<83" --offline --no-build-isolation }',
        '        }',
        '        # --no-build-isolation: use venv setuptools, not isolated build env',
        '        Invoke-NativeWithRelaxedErrorAction { & $UvCmd sync --offline --extra all --locked --no-build-isolation }',
        '        if ($LASTEXITCODE -ne 0) {',
        '            throw "Offline uv sync failed (exit $LASTEXITCODE). Local uv cache is incomplete or does not match uv.lock. Rebuild/copy wheels\uv-cache from an online machine."',
        '        }',
        '        Write-Success "Offline Python dependencies installed via uv.lock"',
        '        $script:InstalledTier = "offline uv.lock"',
        '    } finally {',
        '        Pop-Location',
        '    }',
        '}',
        ''
    )
    $offlineDepsFunction = ($offlineDepsFunctionLines -join "`r`n")
    if ($content -match 'function\s+Install-Dependencies-Offline') {
        $content = [regex]::Replace($content, '(?s)function\s+Install-Dependencies-Offline\s*\{.*?\r?\n\}\r?\n(?=\s*function\s+Install-Dependencies\s*\{)', ($offlineDepsFunction + "`r`n"), 1)
    } else {
        $content = $content -replace 'function Install-Dependencies \{', ($offlineDepsFunction + "`r`nfunction Install-Dependencies {")
    }

    $oldOfflineStage = 'function Stage-Dependencies     { $env:UV_CACHE_DIR = "$HermesHome\wheels\uv-cache"; $env:UV_OFFLINE = "1"; Resolve-UvCmd; Install-Dependencies }'
    if ($content.Contains($oldOfflineStage)) {
        $content = $content.Replace($oldOfflineStage, 'function Stage-Dependencies     { Install-Dependencies-Offline }')
    }

    $patches = @(
        @{ Name = 'Stage-Repository'; Old = 'function Stage-Repository       { Install-Repository }'; New = 'function Stage-Repository       { Write-Info "Offline: repo pre-installed, skipping"; return $true }'; MustContain = 'Offline: repo pre-installed' },
        @{ Name = 'Stage-SystemPackages'; Old = 'function Stage-SystemPackages   { Install-SystemPackages }'; New = 'function Stage-SystemPackages   { Write-Info "Offline: rg/ffmpeg pre-installed, skipping"; return $true }'; MustContain = 'Offline: rg/ffmpeg pre-installed' },
        @{ Name = 'Stage-Dependencies'; Old = 'function Stage-Dependencies     { Resolve-UvCmd; Install-Dependencies }'; New = 'function Stage-Dependencies     { Install-Dependencies-Offline }'; MustContain = '{ Install-Dependencies-Offline }' },
        @{ Name = 'Stage-NodeDeps'; Old = 'function Stage-NodeDeps         { Install-NodeDeps }'; New = 'function Stage-NodeDeps         { Write-Info "Offline: skipping node-deps (desktop stage handles cached npm install)"; return $true }'; MustContain = 'Offline: skipping node-deps' },
        @{ Name = 'Stage-Desktop'; Old = 'function Stage-Desktop          { Install-Desktop }'; New = 'function Stage-Desktop          { $env:npm_config_cache = "$HermesHome\npm-cache"; $env:npm_config_prefer_offline = "true"; $env:npm_config_registry = "https://registry.npmmirror.com"; $env:ELECTRON_CACHE = "$HermesHome\electron-cache"; $env:ELECTRON_MIRROR = "https://npmmirror.com/mirrors/electron/"; Install-Desktop }'; MustContain = 'npm_config_registry' },
        @{ Name = 'Stage-PlatformSdks'; Old = 'function Stage-PlatformSdks     { Resolve-UvCmd; Install-PlatformSdks }'; New = 'function Stage-PlatformSdks     { Write-Info "Offline: skipping platform SDKs"; return $true }'; MustContain = 'Offline: skipping platform SDKs' }
    )

    # 升级已 patch 的 Stage-Desktop（去掉激进的 offline=true，改为 mirror+prefer-offline）
    $desktopUpgrades = @(
        @{ Old = 'function Stage-Desktop          { $env:npm_config_cache = "$HermesHome\npm-cache"; $env:npm_config_offline = "true"; $env:npm_config_prefer_offline = "true"; $env:ELECTRON_CACHE = "$HermesHome\electron-cache"; Install-Desktop }'
           New = 'function Stage-Desktop          { $env:npm_config_cache = "$HermesHome\npm-cache"; $env:npm_config_prefer_offline = "true"; $env:npm_config_registry = "https://registry.npmmirror.com"; $env:ELECTRON_CACHE = "$HermesHome\electron-cache"; $env:ELECTRON_MIRROR = "https://npmmirror.com/mirrors/electron/"; Install-Desktop }'
           MustContain = 'ELECTRON_MIRROR' }
    )
    foreach ($upgrade in $desktopUpgrades) {
        if ($content.Contains($upgrade.Old)) {
            $content = $content.Replace($upgrade.Old, $upgrade.New)
            Write-Host '  [OK] 升级 Stage-Desktop：使用镜像源 + prefer-offline'
        }
    }

    # 添加 node_modules 检查 -> 跳过 npm ci（已被离线拷贝）
    $npmCiOfflineOld = @"
        & `$npmExe ci 2>&1 | ForEach-Object { "`$_" } | Tee-Object -Variable npmOut
        `$code = `$LASTEXITCODE
        if (`$code -ne 0) {
            Write-Info "  npm ci failed (exit `$code) -- retrying with npm install..."
            & `$npmExe install 2>&1 | ForEach-Object { "`$_" } | Tee-Object -Variable npmOut
            `$code = `$LASTEXITCODE
        }
"@
    $npmCiOfflineNew = @"
        # Offline: node_modules pre-cached, skip npm ci entirely
        if (Test-Path "`$InstallDir\node_modules\.package-lock.json") {
            Write-Info "Offline: node_modules from cache, skipping npm ci & npm install"
            `$npmOut = @()
            `$code = 0
        } else {
            & `$npmExe ci 2>&1 | ForEach-Object { "`$_" } | Tee-Object -Variable npmOut
            `$code = `$LASTEXITCODE
            if (`$code -ne 0) {
                Write-Info "  npm ci failed (exit `$code) -- retrying with npm install..."
                & `$npmExe install 2>&1 | ForEach-Object { "`$_" } | Tee-Object -Variable npmOut
                `$code = `$LASTEXITCODE
            }
        }
"@
    if ($content.Contains($npmCiOfflineOld)) {
        $content = $content.Replace($npmCiOfflineOld, $npmCiOfflineNew)
        Write-Host '  [OK] Install-Desktop npm ci 已 patch（跳过 npm ci 如果 node_modules 已存在）'
    }

    $patched = 0
    foreach ($p in $patches) {
        if ($content.Contains($p.MustContain)) {
            Write-Host "  [SKIP] $($p.Name) 已是离线模式"
            continue
        }
        if ($content.Contains($p.Old)) {
            $content = $content.Replace($p.Old, $p.New)
            $patched++
            Write-Host "  [OK] 已 patch $($p.Name)"
        } else {
            Write-Host "  [FAIL] 未找到 $($p.Name) 的官方 stage 定义，可能仓库版本变化"
            $script:ExitCode = 1
        }
    }

    [IO.File]::WriteAllText($target, $content, [Text.UTF8Encoding]::new($true))
    $verify = Get-Content -LiteralPath $target -Raw -Encoding UTF8
    foreach ($p in $patches) {
        if (-not $verify.Contains($p.MustContain)) {
            Write-Host "  [FAIL] $($p.Name) patch 后验证失败"
            $script:ExitCode = 1
        }
    }
    if ($verify -notmatch 'function\s+Install-Dependencies-Offline') {
        Write-Host '  [FAIL] Install-Dependencies-Offline 注入失败'
        $script:ExitCode = 1
    }
    if ($script:ExitCode -eq 0) {
        Write-Host "  [OK] install.ps1 离线 patch 验证通过（本次新增 $patched 个 patch）"
    }
}

function Install-Uv {
    Write-Section '[阶段 3/8] uv'
    Ensure-Dir $HermesBin
    $uv = Join-Path $HermesBin 'uv.exe'
    if (Test-Path -LiteralPath $uv) { Write-Host "  [SKIP] 已安装: $uv"; return }
    $tmp = Join-Path $env:TEMP ('hermes-uv-' + [guid]::NewGuid().ToString('N'))
    Expand-Archive -LiteralPath (Join-Path $ScriptDir 'uv-x86_64-pc-windows-msvc.zip') -DestinationPath $tmp -Force
    $uvExe = Get-ChildItem -LiteralPath $tmp -Recurse -Filter 'uv.exe' | Select-Object -First 1
    if (-not $uvExe) { Write-Host '  [FAIL] uv.exe 未在 zip 中找到'; return }
    Copy-Item -LiteralPath $uvExe.FullName -Destination $uv -Force
    $uvxExe = Get-ChildItem -LiteralPath $tmp -Recurse -Filter 'uvx.exe' | Select-Object -First 1
    if ($uvxExe) { Copy-Item -LiteralPath $uvxExe.FullName -Destination (Join-Path $HermesBin 'uvx.exe') -Force }
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host '  [OK] uv 安装完成'
}

function Install-Python {
    Write-Section '[阶段 4/8] Python 3.11'
    $env:Path = "$HermesBin;$env:Path"
    $pythonVersion = $null
    try {
        $pythonOutput = & py -3.11 --version 2>&1
        if ($LASTEXITCODE -eq 0 -and $pythonOutput -match 'Python\s+3\.11\.') { $pythonVersion = ($pythonOutput | Select-Object -First 1) }
    } catch {}
    if ($pythonVersion) { Write-Host "  [SKIP] 已检测到 Python 3.11: $pythonVersion"; return }
    if (-not $script:PythonInstaller) { Write-Host '  [WARN] 未提供 Python 3.11 安装包，跳过；Hermes 依赖阶段会失败'; return }
    Write-Host "  正在静默安装: $($script:PythonInstaller.Name)"
    Start-Process -FilePath $script:PythonInstaller.FullName -ArgumentList @('/quiet','PrependPath=1','InstallAllUsers=0','Include_launcher=1') -Wait -NoNewWindow
    Write-Host '  [OK] Python 3.11 安装命令已执行'
}

function Install-Node {
    Write-Section '[阶段 5/8] Node.js v22'
    $node = Join-Path $HermesNodePath 'node.exe'
    if (Test-Path -LiteralPath $node) { Write-Host "  [SKIP] 已安装: $HermesNodePath"; return }
    Expand-ZipSingleRoot -ZipPath (Join-Path $ScriptDir 'node-v22.23.0-win-x64.zip') -Destination $HermesNodePath
    if (Test-Path -LiteralPath $node) { Write-Host '  [OK] Node.js 安装完成' } else { Write-Host '  [FAIL] Node.js 安装失败' }
}

function Install-Ripgrep {
    Write-Section '[阶段 6/8] ripgrep'
    Ensure-Dir $HermesBin
    $rg = Join-Path $HermesBin 'rg.exe'
    if (Test-Path -LiteralPath $rg) { Write-Host "  [SKIP] 已安装: $rg"; return }
    $tmp = Join-Path $env:TEMP ('hermes-rg-' + [guid]::NewGuid().ToString('N'))
    Expand-Archive -LiteralPath (Join-Path $ScriptDir 'ripgrep-15.1.0-x86_64-pc-windows-msvc.zip') -DestinationPath $tmp -Force
    $rgExe = Get-ChildItem -LiteralPath $tmp -Recurse -Filter 'rg.exe' | Select-Object -First 1
    if (-not $rgExe) { Write-Host '  [FAIL] rg.exe 未找到'; return }
    Copy-Item -LiteralPath $rgExe.FullName -Destination $rg -Force
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host '  [OK] ripgrep 安装完成'
}

function Find-ExtractedFfmpeg {
    $dirs = Get-ChildItem -LiteralPath $ScriptDir -Directory -Filter 'ffmpeg-*' -ErrorAction SilentlyContinue
    foreach ($dir in $dirs) {
        $exe = Get-ChildItem -LiteralPath $dir.FullName -Recurse -Filter 'ffmpeg.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($exe) { return $exe }
    }
    return $null
}

function Install-Ffmpeg {
    Write-Section '[阶段 7/8] ffmpeg'
    $ffmpeg = Join-Path $HermesFfmpegPath 'ffmpeg.exe'
    if (Test-Path -LiteralPath $ffmpeg) { Write-Host "  [SKIP] 已安装: $HermesFfmpegPath"; return }
    $extracted = Find-ExtractedFfmpeg
    if ($extracted) {
        Ensure-Dir $HermesFfmpegPath
        Copy-Item -LiteralPath $extracted.FullName -Destination $ffmpeg -Force
        $probe = Get-ChildItem -LiteralPath (Split-Path -Parent $extracted.FullName) -Filter 'ffprobe.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($probe) { Copy-Item -LiteralPath $probe.FullName -Destination (Join-Path $HermesFfmpegPath 'ffprobe.exe') -Force }
        Write-Host "  [OK] 已从手动解压目录复制 ffmpeg"
        return
    }
    if (-not $script:Ffmpeg7z) { Write-Host '  [WARN] 未提供 ffmpeg 包，跳过'; return }
    $sevenZip = Find-7Zip
    if (-not $sevenZip) {
        Write-Host '  [WARN] 未找到 7z.exe，无法解压 .7z ffmpeg 包'
        return
    }
    $tmp = Join-Path $env:TEMP ('hermes-ffmpeg-' + [guid]::NewGuid().ToString('N'))
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    & $sevenZip x $script:Ffmpeg7z.FullName "-o$tmp" -y 2>$null | Out-Null
    $bin = Get-ChildItem -LiteralPath $tmp -Recurse -Filter 'ffmpeg.exe' | Select-Object -First 1
    if ($bin) {
        Ensure-Dir $HermesFfmpegPath
        Copy-Item -LiteralPath $bin.FullName -Destination $ffmpeg -Force
        $probe = Get-ChildItem -LiteralPath $tmp -Recurse -Filter 'ffprobe.exe' | Select-Object -First 1
        if ($probe) { Copy-Item -LiteralPath $probe.FullName -Destination (Join-Path $HermesFfmpegPath 'ffprobe.exe') -Force }
        Write-Host '  [OK] ffmpeg 安装完成'
    } else { Write-Host '  [WARN] ffmpeg 解压后未找到 ffmpeg.exe' }
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

function Update-Path {
    Write-Section '[阶段 8/8] 配置用户 PATH'
    $wanted = @($HermesGitPath, $HermesNodePath, $HermesBin, $HermesFfmpegPath) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }
    $env:Path = (($wanted + @($env:Path)) -join ';')
    $current = [Environment]::GetEnvironmentVariable('Path','User')
    $parts = @()
    if ($current) { $parts = @($current -split ';' | Where-Object { $_ }) }
    for ($i = $wanted.Count - 1; $i -ge 0; $i--) {
        $p = $wanted[$i]
        if ($parts -inotcontains $p) { $parts = @($p) + $parts }
    }
    [Environment]::SetEnvironmentVariable('Path', ($parts -join ';'), 'User')
    Write-Host '  [OK] Hermes 依赖路径已写入用户 PATH'
}

function Copy-OfflineWheels {
    $src = Join-Path $ScriptDir 'wheels'
    if (-not (Test-Path -LiteralPath $src)) { Write-Host '  [WARN] 未找到 wheels\ 目录，Python 依赖将无法离线安装'; return }
    $srcUv = Join-Path $src 'uv-cache'
    if (-not (Test-Path -LiteralPath $srcUv)) { Write-Host '  [WARN] 未找到 wheels\uv-cache，Python 依赖将无法离线安装'; return }

    # 使用 robocopy 替代 Copy-Item -Recurse
    # robocopy 能处理深层目录（uv cache hash 路径>260字符）、支持长路径、更可靠
    $dst = Join-Path $HermesHome 'wheels'
    Ensure-Dir $dst
    Write-Host '  正在合并刷新 wheels/uv-cache 缓存（robocopy）...'
    # robocopy /MIR 镜像目录，/R:3 重试3次，/W:5 等待5秒，/NDL /NFL /NJH /NJS 减少输出
    $srcFull = $srcUv
    $dstUvFull = Join-Path $dst 'uv-cache'
    $robocopyArgs = @($srcFull, $dstUvFull, '/MIR', '/R:3', '/W:5', '/NDL', '/NFL', '/NJH', '/NJS')
    $rc = Start-Process -FilePath 'robocopy.exe' -ArgumentList $robocopyArgs -Wait -NoNewWindow -PassThru
    if ($rc.ExitCode -ge 8) {
        Write-Host "  [WARN] robocopy 可能出错 (exit: $($rc.ExitCode))"
    } else {
        Write-Host '  [OK] robocopy 完成'
    }

    if (Test-Path -LiteralPath $dstUvFull) {
        $cacheFiles = (Get-ChildItem -LiteralPath $dstUvFull -Recurse -File -ErrorAction SilentlyContinue | Measure-Object).Count
        $cacheSize = (Get-ChildItem -LiteralPath $dstUvFull -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        Write-Host ('  [OK] wheels 缓存已就绪: {0} 文件, {1:N1} MB' -f $cacheFiles, ($cacheSize / 1MB))
    }

    # 拷贝 setuptools whl（构建 hermes-agent 源码需要）
    $setupWhl = Join-Path $src 'setuptools-82.0.1-py3-none-any.whl'
    if (Test-Path -LiteralPath $setupWhl) {
        Copy-Item -LiteralPath $setupWhl -Destination $dst -Force
        Write-Host '  [OK] setuptools whl 已就绪'
    } else {
        Write-Host '  [WARN] 未找到 setuptools whl，离线构建可能需要联网'
    }
}

function Copy-OfflineNpmCache {
    $srcNpm = Join-Path $ScriptDir 'npm-cache'
    $srcElec = Join-Path $ScriptDir 'electron-cache'
    $hasNpm = Test-Path -LiteralPath $srcNpm
    $hasElec = Test-Path -LiteralPath $srcElec
    if (-not $hasNpm -and -not $hasElec) { Write-Host '  [WARN] 未找到 npm-cache / electron-cache 目录，桌面构建将联网或跳过'; return }
    if ($hasNpm) {
        $dstNpm = Join-Path $HermesHome 'npm-cache'
        Write-Host '  正在刷新 npm 缓存（robocopy）...'
        Ensure-Dir $dstNpm
        $srcNpmFull = $srcNpm
        $rc = Start-Process -FilePath 'robocopy.exe' -ArgumentList @($srcNpmFull, $dstNpm, '/MIR', '/R:3', '/W:5', '/NDL', '/NFL', '/NJH', '/NJS') -Wait -NoNewWindow -PassThru
        if ($rc.ExitCode -ge 8) { Write-Host "  [WARN] robocopy npm-cache 可能出错 (exit: $($rc.ExitCode))" }
        else { Write-Host '  [OK] npm 缓存已就绪' }
    }
    if ($hasElec) {
        $dstElec = Join-Path $HermesHome 'electron-cache'
        Write-Host '  正在刷新 Electron 缓存（robocopy）...'
        Ensure-Dir $dstElec
        $srcElecFull = $srcElec
        $rc = Start-Process -FilePath 'robocopy.exe' -ArgumentList @($srcElecFull, $dstElec, '/MIR', '/R:3', '/W:5', '/NDL', '/NFL', '/NJH', '/NJS') -Wait -NoNewWindow -PassThru
        if ($rc.ExitCode -ge 8) { Write-Host "  [WARN] robocopy electron-cache 可能出错 (exit: $($rc.ExitCode))" }
        else { Write-Host '  [OK] Electron 缓存已就绪' }
    }
    Write-Host '  [OK] npm/Electron 缓存已就绪'
}

function Copy-NodeModules {
    # 预装的 node_modules（1.2GB）直接拷贝到目标目录，避免 npm ci 联网
    $srcNodeModules = Join-Path $ScriptDir 'hermes-agent-main\node_modules'
    $dstNodeModules = Join-Path $HermesAgentPath 'node_modules'
    if (-not (Test-Path -LiteralPath $srcNodeModules)) {
        Write-Host '  [WARN] 未找到 hermes-agent-main\node_modules，桌面构建将尝试 npm ci'
        return
    }
    Write-Host '  正在复制 node_modules（robocopy，1.2GB 左右，需要几分钟）...'
    Ensure-Dir $dstNodeModules
    $rc = Start-Process -FilePath 'robocopy.exe' -ArgumentList @($srcNodeModules, $dstNodeModules, '/MIR', '/R:3', '/W:5', '/NDL', '/NFL', '/NJH', '/NJS') -Wait -NoNewWindow -PassThru
    if ($rc.ExitCode -ge 8) { Write-Host "  [WARN] robocopy node_modules 可能出错 (exit: $($rc.ExitCode))" }
    else {
        $nmCount = (Get-ChildItem -LiteralPath $dstNodeModules -Recurse -File -ErrorAction SilentlyContinue | Measure-Object).Count
        $nmSize = (Get-ChildItem -LiteralPath $dstNodeModules -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        Write-Host ('  [OK] node_modules 已就绪: {0} 文件, {1:N1} MB' -f $nmCount, ($nmSize / 1MB))
    }
}

function Verify-Tools {
    Write-Section '[验证] 工具状态'
    foreach ($cmd in @('git','uv','node','rg')) {
        try { Write-Host "  $cmd`: $(& $cmd --version 2>$null | Select-Object -First 1)" } catch { Write-Host "  [WARN] $cmd 不可用" }
    }
    $ffmpeg = Join-Path $HermesFfmpegPath 'ffmpeg.exe'
    if (Test-Path -LiteralPath $ffmpeg) { Write-Host "  ffmpeg: $(& $ffmpeg -version 2>$null | Select-Object -First 1)" }
    else { Write-Host '  [WARN] ffmpeg 未安装' }
    if (Test-Path -LiteralPath (Join-Path $HermesAgentPath 'scripts\install.ps1')) { Write-Host "  hermes-agent: $HermesAgentPath" }
}

function Start-HermesSetup {
    $setup = Join-Path $ScriptDir 'Hermes-Setup.exe'
    if (-not (Test-Path -LiteralPath $setup)) { Write-Host '  [FAIL] 找不到 Hermes-Setup.exe'; return }
    if (Test-Path -LiteralPath (Join-Path $HermesAgentPath 'scripts\install.ps1')) {
        $env:HERMES_SETUP_DEV_REPO_ROOT = $HermesAgentPath
        [Environment]::SetEnvironmentVariable('HERMES_SETUP_DEV_REPO_ROOT', $HermesAgentPath, 'User')
    }
    Write-Host ''
    Write-Host '即将启动 Hermes-Setup.exe ...'
    Start-Process -FilePath $setup -WorkingDirectory $ScriptDir
    Write-Host 'Hermes-Setup.exe 已启动（如未弹出窗口，请在 D:\hermes_app\ 下手动双击）'
}

# ===== 主流程 =====
Write-Host '============================================'
Write-Host '  Hermes Desktop - 离线安装前置脚本'
Write-Host '============================================'
Write-Host "安装目标目录: $HermesHome"
Write-Host "离线包目录: $ScriptDir"
Write-Host "说明: 预置离线依赖后启动 Hermes-Setup.exe（已 patch 为离线兼容模式）"

try {
    Unblock-OfflineFiles
    Invoke-Preflight
    if ($Check) {
        Write-Host "`n[OK] 预检完成。/check 模式不会安装也不会启动 Hermes-Setup.exe"
        Read-Host '按 Enter 退出'
        exit 0
    }
    if ($script:PrecheckFailed) {
        Write-Host "`n[FAIL] 关键离线包缺失，已停止"
        $script:ExitCode = 1
        return
    }

    Ensure-Dir $HermesHome
    Ensure-Dir $HermesBin

    Install-Git
    Install-HermesAgent
    Install-Uv
    Install-Python
    Install-Node
    Install-Ripgrep
    Install-Ffmpeg
    Copy-OfflineWheels
    Copy-OfflineNpmCache
    Copy-NodeModules
    Update-Path
    Verify-Tools

    Write-Host "`n============================================"
    Write-Host '  前置依赖处理完成'
    Write-Host '============================================'

    if ($NoStart) {
        Write-Host '/no-start 模式：已跳过启动 Hermes-Setup.exe'
        Read-Host '按 Enter 退出'
        exit 0
    }

    Start-HermesSetup
} catch {
    Write-Host "`n[ERROR] 安装过程中出错: $_"
    $script:ExitCode = 1
}

Read-Host '按 Enter 退出'
exit $script:ExitCode