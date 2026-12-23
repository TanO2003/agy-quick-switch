# agy-quick-switch

一个轻量、**纯离线**的 Windows Antigravity 本地快速切号脚本。

只做一件事：**替你快速切换本地已登录的 Antigravity 账号凭据，免去反复登出登入。**

## 特点

- **零联网**：不调用任何 Google 接口、不查额度、不中转任何请求
- **安全存储**：账号凭据快照通过 Windows **DPAPI**（绑定当前系统用户）加密保存在 `%USERPROFILE%\.agy-quick-switch\profiles\`
- **仅操作官方本地凭据**：Windows 凭据管理器中的 `gemini:antigravity`、`gemini:antigravity-unified` 及 `%APPDATA%\Antigravity\credential-user-scope`
- **保留启动参数**：切号重启时自动保留 `Antigravity.exe` 原有启动参数（兼容 `agy-beautify` 所需的 `--remote-debugging-port=0 --remote-debugging-address=127.0.0.1`）
- **零外部依赖**：仅使用 Windows 自带的 PowerShell 5.1

## 安装与使用

1. 下载 Release 中的 `agy-quick-switch.zip` 并**完整解压**。
2. 双击运行 **`安装桌面快捷方式.bat`**（会自动把脚本复制到 `%USERPROFILE%\.agy-quick-switch\` 并在桌面创建 **`Antigravity 切号`** 快捷方式）。
3. 首次保存账号：
   - 登录账号 1 → 双击桌面 **`Antigravity 切号`** → 按 **`S`** → 输入名称（如 `账号1`）。
   - 登出并登录账号 2 → 再打开快捷方式 → 按 **`S`** → 输入名称（如 `账号2`）。
4. 以后切号：
   - 双击 **`Antigravity 切号`** → 输入编号并回车即可自动关闭、替换凭据并重启 Antigravity。
   - 在菜单中按 **`K`** 可为指定账号生成桌面直达快捷方式（例如 `切到 账号1.lnk`）。

## 命令行参数

```powershell
# 列出已保存配置
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.agy-quick-switch\agy-quick-switch.ps1" -List

# 保存当前账号
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.agy-quick-switch\agy-quick-switch.ps1" -Save "账号1"

# 直接切换账号（-Force 跳过确认，-NoRelaunch 不自动重启）
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.agy-quick-switch\agy-quick-switch.ps1" -Switch "账号1" -Force
```

## 注意事项

- 切号时会关闭并重启 `Antigravity` / `agy` 进程，运行中的任务会中断，请先保存工作。
- 切完拉起 Antigravity 后，命令行窗口可直接关闭。
- 请勿分享自己的 `%USERPROFILE%\.agy-quick-switch\profiles\` 目录。
- 仅支持 Windows 10 / 11。