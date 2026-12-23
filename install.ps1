$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$here      = Split-Path -Parent $MyInvocation.MyCommand.Path
$srcScript = Join-Path $here "agy-quick-switch.ps1"
if (-not (Test-Path $srcScript)) {
    Write-Host "[错误] 当前目录找不到 agy-quick-switch.ps1，请先完整解压 zip 后再运行。" -ForegroundColor Red
    Read-Host "按回车退出..."
    exit 1
}

$targetDir    = Join-Path $env:USERPROFILE ".agy-quick-switch"
$profilesDir  = Join-Path $targetDir "profiles"
$targetScript = Join-Path $targetDir "agy-quick-switch.ps1"
New-Item -ItemType Directory -Path $profilesDir -Force | Out-Null
Copy-Item -LiteralPath $srcScript -Destination $targetScript -Force

$desktop = [Environment]::GetFolderPath("Desktop")
$lnkPath = Join-Path $desktop "Antigravity 切号.lnk"
$appExe  = Join-Path $env:LOCALAPPDATA "Programs\Antigravity\Antigravity.exe"

$wsh = New-Object -ComObject WScript.Shell
$sc  = $wsh.CreateShortcut($lnkPath)
$sc.TargetPath       = "powershell.exe"
$sc.Arguments        = "-NoProfile -ExecutionPolicy Bypass -File `"$targetScript`""
$sc.WorkingDirectory = $targetDir
if (Test-Path $appExe) {
    $sc.IconLocation = "$appExe,0"
}
$sc.Save()

Write-Host "[完成] 已安装到: $targetDir" -ForegroundColor Green
Write-Host "[完成] 已创建桌面快捷方式: $lnkPath" -ForegroundColor Green
Write-Host ""
Write-Host "双击桌面上的「Antigravity 切号」即可开始使用。" -ForegroundColor Cyan
Read-Host "按回车退出..."