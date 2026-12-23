<#
  Antigravity 本地快速切号工具 (纯离线 / 零联网 / DPAPI 加密存储)
  仅操作 Windows 凭据管理器中的 Antigravity 登录凭据，不调用任何 Google API。
#>
param(
    [string]$Switch,
    [string]$Save,
    [switch]$List,
    [switch]$NoRelaunch,
    [switch]$Force
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

Add-Type -AssemblyName System.Security

$BaseDir     = Join-Path $env:USERPROFILE ".agy-quick-switch"
$ProfilesDir = Join-Path $BaseDir "profiles"
$Targets     = @("gemini:antigravity", "gemini:antigravity-unified")
$ScopeFile   = Join-Path $env:APPDATA "Antigravity\credential-user-scope"
$AppExe      = Join-Path $env:LOCALAPPDATA "Programs\Antigravity\Antigravity.exe"

if (-not (Test-Path $ProfilesDir)) {
    New-Item -ItemType Directory -Path $ProfilesDir -Force | Out-Null
}

# Windows Credential Manager P/Invoke (C# 5 compatible for PowerShell 5.1)
if (-not ("AgyCredStore" -as [type])) {
    $csharp = @"
using System;
using System.Runtime.InteropServices;

public class AgyCredEntry {
    public string TargetName;
    public string UserName;
    public uint Persist;
    public string BlobBase64;
}

public static class AgyCredStore {
    private const uint CRED_TYPE_GENERIC = 1;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct CREDENTIAL {
        public uint Flags;
        public uint Type;
        public string TargetName;
        public string Comment;
        public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;
        public uint CredentialBlobSize;
        public IntPtr CredentialBlob;
        public uint Persist;
        public uint AttributeCount;
        public IntPtr Attributes;
        public string TargetAlias;
        public string UserName;
    }

    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CredRead(string target, uint type, uint flags, out IntPtr credentialPtr);

    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CredWrite(ref CREDENTIAL userCredential, uint flags);

    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CredDelete(string target, uint type, uint flags);

    [DllImport("advapi32.dll")]
    private static extern void CredFree(IntPtr cred);

    public static AgyCredEntry Read(string target) {
        IntPtr ptr;
        if (!CredRead(target, CRED_TYPE_GENERIC, 0, out ptr)) {
            return null;
        }
        try {
            CREDENTIAL c = (CREDENTIAL)Marshal.PtrToStructure(ptr, typeof(CREDENTIAL));
            byte[] blob = new byte[c.CredentialBlobSize];
            if (c.CredentialBlobSize > 0 && c.CredentialBlob != IntPtr.Zero) {
                Marshal.Copy(c.CredentialBlob, blob, 0, (int)c.CredentialBlobSize);
            }
            AgyCredEntry entry = new AgyCredEntry();
            entry.TargetName = c.TargetName;
            entry.UserName = c.UserName;
            entry.Persist = c.Persist;
            entry.BlobBase64 = Convert.ToBase64String(blob);
            return entry;
        } finally {
            CredFree(ptr);
        }
    }

    public static void Write(string target, string userName, uint persist, string blobBase64) {
        byte[] blob = Convert.FromBase64String(blobBase64 ?? "");
        IntPtr blobPtr = IntPtr.Zero;
        try {
            if (blob.Length > 0) {
                blobPtr = Marshal.AllocHGlobal(blob.Length);
                Marshal.Copy(blob, 0, blobPtr, blob.Length);
            }
            CREDENTIAL c = new CREDENTIAL();
            c.Type = CRED_TYPE_GENERIC;
            c.TargetName = target;
            c.UserName = userName;
            c.CredentialBlobSize = (uint)blob.Length;
            c.CredentialBlob = blobPtr;
            c.Persist = persist > 0 ? persist : 2;
            if (!CredWrite(ref c, 0)) {
                int err = Marshal.GetLastWin32Error();
                throw new InvalidOperationException("CredWrite failed for " + target + ", Win32 error=" + err);
            }
        } finally {
            if (blobPtr != IntPtr.Zero) {
                Marshal.FreeHGlobal(blobPtr);
            }
        }
    }

    public static void Delete(string target) {
        CredDelete(target, CRED_TYPE_GENERIC, 0);
    }
}
"@
    Add-Type -TypeDefinition $csharp
}

function Protect-Json([string]$json) {
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    return [System.Security.Cryptography.ProtectedData]::Protect(
        $bytes,
        $null,
        [System.Security.Cryptography.DataProtectionScope]::CurrentUser
    )
}

function Unprotect-Json([byte[]]$enc) {
    $bytes = [System.Security.Cryptography.ProtectedData]::Unprotect(
        $enc,
        $null,
        [System.Security.Cryptography.DataProtectionScope]::CurrentUser
    )
    return [System.Text.Encoding]::UTF8.GetString($bytes)
}

function Get-Sha256Hex([string]$text) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($text)
        $hash = $sha.ComputeHash($bytes)
        return ([System.BitConverter]::ToString($hash)).Replace("-", "").ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}

function Get-CurrentSnapshotObject {
    $creds = @()
    foreach ($t in $Targets) {
        $e = [AgyCredStore]::Read($t)
        if ($null -ne $e) {
            $creds += [PSCustomObject]@{
                TargetName = $e.TargetName
                UserName   = $e.UserName
                Persist    = $e.Persist
                BlobBase64 = $e.BlobBase64
            }
        }
    }
    $scopeB64 = $null
    if (Test-Path $ScopeFile) {
        $scopeB64 = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($ScopeFile))
    }
    return [PSCustomObject]@{
        SavedAt     = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        Credentials = $creds
        ScopeBase64 = $scopeB64
    }
}

function Get-SnapshotFingerprint([object]$snap) {
    $parts = @()
    if ($null -ne $snap.Credentials) {
        foreach ($c in ($snap.Credentials | Sort-Object TargetName)) {
            $parts += "$($c.TargetName)=$($c.BlobBase64)"
        }
    }
    if ($parts.Count -eq 0) { return "" }
    return Get-Sha256Hex ($parts -join "|")
}

function Save-Profile([string]$name) {
    $clean = $name.Trim()
    if ([string]::IsNullOrWhiteSpace($clean)) {
        Write-Host "[错误] 配置名不能为空。" -ForegroundColor Red
        return
    }
    if ($clean -match '[\\/:*?"<>|]') {
        Write-Host "[错误] 配置名不能包含 \\ / : * ? "" < > |" -ForegroundColor Red
        return
    }

    $snap = Get-CurrentSnapshotObject
    if ($snap.Credentials.Count -eq 0) {
        Write-Host "[错误] 当前未在 Windows 凭据管理器中检测到 Antigravity 登录凭据，请先登录。" -ForegroundColor Red
        return
    }

    $fp = Get-SnapshotFingerprint $snap
    $metaPath = Join-Path $ProfilesDir "$clean.meta.json"
    $dataPath = Join-Path $ProfilesDir "$clean.dpapi"

    $json = $snap | ConvertTo-Json -Depth 6 -Compress
    $enc  = Protect-Json $json
    [System.IO.File]::WriteAllBytes($dataPath, $enc)

    $meta = [PSCustomObject]@{
        Name        = $clean
        SavedAt     = $snap.SavedAt
        Fingerprint = $fp
        CredCount   = $snap.Credentials.Count
    }
    [System.IO.File]::WriteAllText($metaPath, ($meta | ConvertTo-Json -Depth 3), (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "[完成] 已将当前登录账号保存为：$clean (DPAPI 加密)" -ForegroundColor Green
}

function Get-Profiles {
    $list = @()
    Get-ChildItem -Path $ProfilesDir -Filter "*.meta.json" -File -ErrorAction SilentlyContinue |
        Sort-Object Name |
        ForEach-Object {
            try {
                $m = Get-Content $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                $dp = Join-Path $ProfilesDir "$($m.Name).dpapi"
                if (Test-Path $dp) {
                    $list += $m
                }
            } catch {}
        }
    return $list
}

function Stop-AntigravityProcesses {
    $targets = Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $_.ProcessName -eq "Antigravity" -or $_.ProcessName -eq "agy"
    }
    if (-not $targets) { return }

    Write-Host "正在关闭 Antigravity / agy 进程..." -ForegroundColor Yellow
    foreach ($p in $targets) {
        if ($p.MainWindowHandle -ne [IntPtr]::Zero) {
            [void]$p.CloseMainWindow()
        }
    }
    Start-Sleep -Milliseconds 1500

    $remain = Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $_.ProcessName -eq "Antigravity" -or $_.ProcessName -eq "agy"
    }
    if ($remain) {
        $remain | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 800
    }
}

function Switch-Profile([string]$name, [bool]$relaunch, [bool]$skipConfirm) {
    $dataPath = Join-Path $ProfilesDir "$name.dpapi"
    $metaPath = Join-Path $ProfilesDir "$name.meta.json"
    if (-not (Test-Path $dataPath)) {
        Write-Host "[错误] 找不到账号配置：$name" -ForegroundColor Red
        return
    }

    if (-not $skipConfirm) {
        $ans = Read-Host "即将切换到 [$name]，会关闭并重启 Antigravity。确认继续？(Y/n)"
        if ($ans -match '^[nN]') {
            Write-Host "已取消切换。" -ForegroundColor DarkGray
            return
        }
    }

    $enc = [System.IO.File]::ReadAllBytes($dataPath)
    $json = Unprotect-Json $enc
    $snap = $json | ConvertFrom-Json

    if (-not $snap.Credentials -or $snap.Credentials.Count -eq 0) {
        Write-Host "[错误] 配置 [$name] 中没有有效凭据。" -ForegroundColor Red
        return
    }

    # Capture original Antigravity launch args (e.g. --remote-debugging-port=0 for agy-beautify)
    $launchArgs = $null
    try {
        $mainProc = Get-CimInstance Win32_Process -Filter "Name='Antigravity.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -notmatch "--type=" -and $_.CommandLine -notmatch "sidecar_sdk" -and $_.CommandLine -notmatch "mcp/" } |
            Select-Object -First 1
        if ($mainProc -and $mainProc.CommandLine) {
            if ($mainProc.CommandLine -match '^"[^"]+"\s*(.*)$') {
                $launchArgs = $matches[1].Trim()
            } elseif ($mainProc.CommandLine -match '^\S+\s*(.*)$') {
                $launchArgs = $matches[1].Trim()
            }
        }
    } catch {}

    # Fallback: read Start Menu shortcut args if running process had none
    if ([string]::IsNullOrWhiteSpace($launchArgs)) {
        try {
            $lnkCandidates = @(
                (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\Antigravity.lnk"),
                (Join-Path ([Environment]::GetFolderPath("Desktop")) "Antigravity.lnk")
            )
            $wshTmp = New-Object -ComObject WScript.Shell
            foreach ($lc in $lnkCandidates) {
                if (Test-Path $lc) {
                    $scTmp = $wshTmp.CreateShortcut($lc)
                    if (-not [string]::IsNullOrWhiteSpace($scTmp.Arguments)) {
                        $launchArgs = $scTmp.Arguments.Trim()
                        break
                    }
                }
            }
        } catch {}
    }

    # Ensure agy-beautify debugging flags are preserved when the plugin is installed
    $beautifyDir = Join-Path $env:USERPROFILE ".gemini\config\plugins\agy-beautify"
    if ((Test-Path $beautifyDir) -and ($launchArgs -notmatch "--remote-debugging-port")) {
        $dbgFlags = "--remote-debugging-port=0 --remote-debugging-address=127.0.0.1"
        if ([string]::IsNullOrWhiteSpace($launchArgs)) {
            $launchArgs = $dbgFlags
        } else {
            $launchArgs = "$launchArgs $dbgFlags"
        }
    }

    Stop-AntigravityProcesses

    # Restore saved targets; remove target if missing from snapshot
    $savedNames = @($snap.Credentials | ForEach-Object { $_.TargetName })
    foreach ($t in $Targets) {
        if ($savedNames -notcontains $t) {
            [AgyCredStore]::Delete($t)
        }
    }
    foreach ($c in $snap.Credentials) {
        [AgyCredStore]::Write($c.TargetName, $c.UserName, [uint32]$c.Persist, $c.BlobBase64)
    }

    if ($snap.ScopeBase64) {
        $scopeDir = Split-Path $ScopeFile -Parent
        if (Test-Path $scopeDir) {
            [System.IO.File]::WriteAllBytes($ScopeFile, [Convert]::FromBase64String($snap.ScopeBase64))
        }
    }

    Write-Host "[完成] 凭据已切换到：$name" -ForegroundColor Green

    if ($relaunch) {
        if (Test-Path $AppExe) {
            if (-not [string]::IsNullOrWhiteSpace($launchArgs)) {
                Start-Process -FilePath $AppExe -ArgumentList $launchArgs | Out-Null
                Write-Host "已重新启动 Antigravity (附带参数: $launchArgs)。" -ForegroundColor Cyan
            } else {
                Start-Process -FilePath $AppExe | Out-Null
                Write-Host "已重新启动 Antigravity。" -ForegroundColor Cyan
            }
        } else {
            Write-Host "[提示] 未找到 Antigravity.exe ($AppExe)，请手动打开客户端。" -ForegroundColor Yellow
        }
    }
}

function Remove-Profile([string]$name) {
    $dataPath = Join-Path $ProfilesDir "$name.dpapi"
    $metaPath = Join-Path $ProfilesDir "$name.meta.json"
    Remove-Item -LiteralPath $dataPath -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $metaPath -Force -ErrorAction SilentlyContinue
    Write-Host "[完成] 已删除配置：$name" -ForegroundColor Yellow
}

function New-DirectShortcut([string]$name) {
    $desktop = [Environment]::GetFolderPath("Desktop")
    $lnkPath = Join-Path $desktop "切到 $name.lnk"
    $selfPath = Join-Path $BaseDir "agy-quick-switch.ps1"
    $wsh = New-Object -ComObject WScript.Shell
    $sc = $wsh.CreateShortcut($lnkPath)
    $sc.TargetPath = "powershell.exe"
    $sc.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$selfPath`" -Switch `"$name`""
    $sc.WorkingDirectory = $BaseDir
    if (Test-Path $AppExe) {
        $sc.IconLocation = "$AppExe,0"
    }
    $sc.Save()
    Write-Host "[完成] 已在桌面创建直达快捷方式：$lnkPath" -ForegroundColor Green
}

# --- Non-interactive CLI mode ---
if ($Save) {
    Save-Profile $Save
    exit 0
}
if ($Switch) {
    Switch-Profile $Switch (-not $NoRelaunch) ([bool]$Force)
    exit 0
}
if ($List) {
    $curFp = Get-SnapshotFingerprint (Get-CurrentSnapshotObject)
    $profiles = Get-Profiles
    if ($profiles.Count -eq 0) {
        Write-Host "暂无已保存账号配置。"
    } else {
        foreach ($p in $profiles) {
            $mark = if ($curFp -and $p.Fingerprint -eq $curFp) { " [当前]" } else { "" }
            Write-Host "- $($p.Name)$mark  (保存于 $($p.SavedAt))"
        }
    }
    exit 0
}

# --- Interactive menu mode ---
while ($true) {
    Clear-Host
    Write-Host "==========================================" -ForegroundColor Cyan
    Write-Host "   Antigravity 本地快速切号 (纯离线版)" -ForegroundColor Cyan
    Write-Host "==========================================" -ForegroundColor Cyan
    Write-Host "  仅在本地替换凭据，零联网 / 不查额度 / DPAPI 加密" -ForegroundColor DarkGray
    Write-Host ""

    $curFp = Get-SnapshotFingerprint (Get-CurrentSnapshotObject)
    $profiles = Get-Profiles

    if ($profiles.Count -eq 0) {
        Write-Host "  (尚未保存任何账号配置，请先按 S 保存当前账号)" -ForegroundColor Yellow
    } else {
        for ($i = 0; $i -lt $profiles.Count; $i++) {
            $p = $profiles[$i]
            $mark = if ($curFp -and $p.Fingerprint -eq $curFp) { "  [当前]" } else { "" }
            $color = if ($mark) { "Green" } else { "White" }
            Write-Host ("  [{0}] {1}{2}   (保存于 {3})" -f ($i + 1), $p.Name, $mark, $p.SavedAt) -ForegroundColor $color
        }
    }

    Write-Host ""
    Write-Host "  [S] 保存当前登录账号为配置"
    Write-Host "  [K] 为某个账号生成桌面直达快捷方式"
    Write-Host "  [D] 删除配置"
    Write-Host "  [Q] 退出"
    Write-Host ""

    $choice = (Read-Host "请输入编号或操作").Trim()
    if ([string]::IsNullOrWhiteSpace($choice)) { continue }

    if ($choice -match '^[qQ]$') {
        break
    } elseif ($choice -match '^[sS]$') {
        $name = Read-Host "输入配置名称 (如 账号1 / 工作号 / 备用号)"
        Save-Profile $name
        Read-Host "按回车继续..."
    } elseif ($choice -match '^[kK]$') {
        if ($profiles.Count -eq 0) {
            Write-Host "请先保存至少一个账号。" -ForegroundColor Yellow
        } else {
            $idx = Read-Host "输入要生成快捷方式的编号"
            if ($idx -match '^\d+$') {
                $n = [int]$idx
                if ($n -ge 1 -and $n -le $profiles.Count) {
                    New-DirectShortcut $profiles[$n - 1].Name
                } else {
                    Write-Host "编号超出范围。" -ForegroundColor Red
                }
            }
        }
        Read-Host "按回车继续..."
    } elseif ($choice -match '^[dD]$') {
        if ($profiles.Count -eq 0) {
            Write-Host "暂无配置可删除。" -ForegroundColor Yellow
        } else {
            $idx = Read-Host "输入要删除的编号"
            if ($idx -match '^\d+$') {
                $n = [int]$idx
                if ($n -ge 1 -and $n -le $profiles.Count) {
                    Remove-Profile $profiles[$n - 1].Name
                } else {
                    Write-Host "编号超出范围。" -ForegroundColor Red
                }
            }
        }
        Read-Host "按回车继续..."
    } elseif ($choice -match '^\d+$') {
        $n = [int]$choice
        if ($n -ge 1 -and $n -le $profiles.Count) {
            Switch-Profile $profiles[$n - 1].Name $true $false
            Read-Host "按回车继续..."
        } else {
            Write-Host "编号超出范围。" -ForegroundColor Red
            Start-Sleep -Seconds 1
        }
    }
}