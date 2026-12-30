# Codex Context Monitor — PowerTools 风格状态栏

简体中文 · [English](README.en.md)

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Platform: Windows 10/11](https://img.shields.io/badge/Platform-Windows%2010%2F11-0078D6.svg)](#环境要求与快速部署)
[![Python: 3.8+ stdlib only](https://img.shields.io/badge/Python-3.8%2B%20stdlib%20only-3776AB.svg)](#环境要求与快速部署)
[![Privacy: Local-First (Offline Mode)](https://img.shields.io/badge/Privacy-Local--First%20(Offline%20Mode)-2EA043.svg)](#安全隐私与防误报说明)

适用于 **Windows 版 Codex 桌面端**的轻量级悬浮状态监控工具。以贴近原生的透明状态条实时展示**上下文窗口占用、会话吞吐速率与账户剩余额度**，点击展开 **Antigravity PowerTools 风格**的详情卡片。

**零客户端注入 · 本地优先（可关闭额度联网同步） · 纯文本透明源码 · 零第三方 Python 依赖**

---

## 界面预览

以下截图均由真实程序使用**脱敏示例数据**渲染生成：

### 内联状态栏（完整模式 & 窄窗图标模式）

![完整状态栏](docs/images/preview-bar.png)

![窄窗紧凑图标模式](docs/images/preview-bar-compact.png)

### 三张可切换详情卡片

| 上下文窗口构成 | 会话统计与吞吐双曲线 | 交互式悬停准星读数 | 账户额度与限流 |
| :---: | :---: | :---: | :---: |
| ![上下文窗口卡片](docs/images/preview-context.png) | ![会话统计卡片](docs/images/preview-stats.png) | ![悬停滑移准星](docs/images/preview-stats-hover.png) | ![账户额度卡片](docs/images/preview-quota.png) |

---

## 核心功能

- **三项状态胶囊**：实时显示上下文圆环百分比、最近输出速率（`tok/s`）与 5 小时/7 天账户剩余额度百分比（按剩余比例自动切换绿/金/红配色）。
- **可交互详情卡片**
  - **上下文窗口**：6 段分类堆叠进度条（消息 / 系统提示 / 系统工具 / 子智能体 / 技能 / 插件 / 剩余空间），带 `›` 的分类可展开子明细；底部显示缓存复用上下文与本步新增输入，有派生子智能体线程时自动显示。
  - **会话统计**：轮次/步数、实际模型、累计 Token、API 参考费用、平均/峰值/最近速度、近 14 次吞吐与缓存双曲线图（支持**鼠标悬停滑移准星 + 磨砂浮窗读数 + 底部步骤 `输出 / TTFT` 联动**、展开动画与生成中绿点脉冲），以及模型用时、工具用时、首 Token 延迟。
  - **账户额度**：按 `window_minutes` 动态识别周期标题与重置格式（兼容 Plus 双窗口 5h/7d、Pro 仅 7d 周限额无论位于 `primary` 或 `secondary`、其他自定义周期及无额度自动隐藏）。提供**右上角矢量刷新按钮**与日期感知时间戳，并支持空闲自动刷新（默认每 15 分钟，右键可切 **5 分钟 / 15 分钟 / 30 分钟 / 1 小时 / 关闭**）以应对服务端全局额度重置。
- **原生级贴靠与交互**
  - 基于 Win32 `GW_OWNER` 层级归属与 `WinEventHook`，实时跟随移动、缩放、最大化/还原、侧边栏展开收起及输入框增高。
  - **Z 序自愈 + 最小化保护**：解决跨进程 Owned 窗口在任务栏最小化/还原后偶发被宿主盖住的问题；处于隐藏态超过 1.5 秒会自动做干净复查，防止“假死隐藏”。
  - **流畅弹窗交互**：支持连续点击同一胶囊关闭弹窗；打开详情后鼠标移到另外两个胶囊时悬停高亮自然跟随；点击外部区域、`Esc` 或切换窗口自动关闭。
- **智能布局与自动避让**
  - 随 Codex 页面缩放（`Ctrl+` / `Ctrl-`）和 `~/.codex/config.toml` 的 `sansFontSize` / 自定义主题字体自动同步大小与字体。
  - 窗口缩窄时自动切换：`full` → `tight` → `icons` → `hidden`（极窄直接隐藏，不遮挡原生图标）。
  - 在 Dot（`/dots/...`）、设置、语音等无本地会话页自动隐藏并暂停扫描；**ChatGPT 模式**下动态测量左侧按钮/项目标签真实右边界并留出间距，避免遮挡长标签。
- **超轻量开机自启 & 互守自恢复**
  - 纯 Python 标准库无窗口监听进程 `app/watcher.pyw` 常驻后台等待 Codex 启动与退出；进程意外退出时支持轻量级互相恢复。

---

## 数据来源与实测准确度说明

本工具只读本机 Codex 已生成的本地会话 `.jsonl`、`state_5.sqlite`、`config.toml` 与桌面端路由日志。为保证透明可信，下表区分了**官方直读精确值**与**本地估算/校准值**：

| 指标 | 数据来源 | 准确度 / 口径说明 |
| --- | --- | --- |
| **总上下文占比**（如 `42.5%`） | `token_usage_record` / `token_count` 的 `total_tokens ÷ context_window` | **精确（官方接口值）**，缓存 Token 仍计入上下文窗口 |
| **缓存复用与命中率** | `cached_input_tokens ÷ input_tokens` | **精确（官方接口值）** |
| **累计 Token / 轮次 / 步数 / 实际模型** | 会话全量 `token_usage_record` 与 `turn_context` 去重汇总 | **精确（官方接口值）**，与 Codex 账本一致 |
| **5h / 7d 账户剩余额度** | 本地 `token_count.rate_limits`（每 60s 跨会话尾扫）+ 可选调用官方本地 `codex.exe app-server`（`account/rateLimits/read`） | **精确（官方回报值）**；空闲自动刷新（默认 15m，可设为 5m / 30m / 1h 或关闭）、Codex 重启/过期时同步，**0 Token 消耗、不建对话、本工具不读取登录凭据** |
| **6 项上下文分类明细** | 本地事件文本按 ASCII/CJK 比例估算，再等比校准至官方 `total_tokens` | **合计误差 = 0**；单类为合理估算值；遇到上下文压缩（compaction）时按 `replacement_history` 自动重置重建 |
| **速率（`tok/s`）与 TTFT** | `item_completed` 时间戳与 `token_usage_record` 的 `output_tokens` | **按步估算值**（含思考输出，随每一步完成更新，约 `3–15 s/步`，非逐 Token 瞬时解码速率） |
| **API 参考费用（USD）** | 内置 `app/pricing.json`（核对于 `2026-12-27`） | **估算值**，支持缓存读/写与 `>272K` 长上下文费率；缺失档位默认 Standard，不等同于订阅账单或实际扣款 |

### 实测性能与响应速度（Windows 11，16 核）

- **后台待机监听**（`watcher.pyw`）：**`0.00%` CPU**，约 **`16.8–17.0 MB`** 内存。
- **运行中稳态占用**（三进程合计）：总 CPU **`0.03%–0.16%`**，总内存约 **`200–237 MB`**（`Overlay.ps1` 约 `150–190 MB`、`monitor.py` 约 `24–31 MB`、`watcher.pyw` 约 `17 MB`）。
- **大会话解析耗时**：`129 MB` 超长 `.jsonl` 会话冷启动解析约 **`0.7 s`**（通过字节前缀正则跳过大体积无用 `response_item`）。
- **刷新与响应**：生成中每 `0.25 s`（空闲 `0.4 s`）检测文件变更；无变化时跳过读盘与重绘。语音/设置页隐藏约 **`80–120 ms`**；Z 序倒置自愈 **`< 450 ms`**；悬浮条被意外结束后约 **`2–6 s`** 自动恢复。

---

## 环境要求与快速部署

- **系统**：Windows 10 / 11（64 位）
- **客户端**：Windows 版 Codex 桌面端（`ChatGPT.exe` / `Codex.exe`）
- **运行环境**：Python 3.8+（仅使用标准库，**无需执行 `pip install`**）

### 新电脑 2 步上手（推荐）

1. 前往本仓库 [Releases](../../releases) 下载最新的 **`CodexContextMonitor-Portable.zip`**，解压到任意目录（例如 `D:\CodexContextMonitor`）。
2. 双击 **`开启开机自启.cmd`**（一键注册当前用户开机自启并立即启动），或仅双击 **`启动监控.cmd`** 手动体验。

> 未安装 Python 3 时，启动脚本会弹出清晰的安装引导（自动探测随包 `python\`、`settings.json`、`py -3`、`PATH` 及常见 Anaconda/Miniconda/uv 目录，跳过 Microsoft Store 空壳）。

### 常用脚本说明

| 脚本 | 作用 |
| --- | --- |
| `启动监控.cmd` | 启动轻量后台监听 `app/watcher.pyw`，打开 Codex 自动显示状态栏 |
| `退出监控.cmd` | 仅结束本次会话监控进程，不会退出 Codex，也不会删除开机自启项 |
| `开启开机自启.cmd` | 注册 `HKCU\...\Run\CodexContextMonitor`（无需管理员权限）并立即启动 |
| `关闭开机自启.cmd` | 移除当前用户开机自启项 |
| `打包分享版.cmd` | 生成干净的 `release/CodexContextMonitor-Portable.zip`（自动排除个人数据并校验无硬编码路径） |

点击额度卡片底部的 **「设置」** 按钮（或右键点击悬浮条）即可打开现代化偏好设置面板，随时切换：**自动贴靠** / **水平居中（手动拖动）** / **浅色与深色主题** / **缩放（100%/125%/150%）** / **立即刷新额度与空闲自动刷新（5m / 15m / 30m / 1h / 关闭）** / **开机自动监听**，设置保存在本地 `data/placement.json`。

---

## 安全、隐私与防误报说明

- **100% 透明可读源码**：仅包含 `.cmd`、`.py`、`.pyw`、`.ps1`、`.xaml`、`.json`，**无预编译 `.exe`、无 `.lnk`、无 `.vbs`**。
- **避免杀软误报**：不使用易触发启发式拦截的 `-WindowStyle Hidden` 参数，仅通过标准 `CREATE_NO_WINDOW` 启动；不使用 `SetWindowsHookEx` 全局键鼠钩子。
- **本地优先、透明可控**：聊天、上下文、速率与费用统计 **100% 本地只读**，不上传任何对话内容或遥测数据。仅在启用**账户额度空闲自动刷新**（默认每 15 分钟）或手动点击**右上角刷新按钮**时，调用官方本地 `codex.exe app-server` 的只读接口 `account/rateLimits/read`（**0 Token、不新建会话、本程序绝不读取 `auth.json` 等凭据**）。可在右键菜单将「额度空闲自动刷新」设为 **关闭**，进入纯离线本地日志模式。
- **不修改客户端**：不对 Codex MSIX 程序包做任何注入、补丁或写入。
- **自动解除下载锁定**：从浏览器下载解压后，启动脚本会自动清理 `Zone.Identifier` 锁定标记。
- **开源仓库卫生**：`.gitignore` 已严格排除 `data/`、`release/`、`backups/`、`source/` 与 `__pycache__/`，所有预览图均为合成脱敏数据。

---

## 已知限制

- 无法在悬浮条中直接切换 Codex 的模型（不篡改/不注入客户端）；在 Codex 原生下拉框切换后，状态栏会自动同步。
- 额度面板仅展示 OpenAI 本地日志提供的共享 **5 小时 / 7 天**窗口，不支持按模型拆分独立配额（源数据未提供）。
- Codex 普通对话为单一主上下文窗口；若未来产生派生子智能体线程（`attached_thread_parent_id`），卡片底部会自动展示。

---

## 参考与致谢

本项目在开发与迭代过程中参考并致谢以下开源项目与设计：

- **[Cand1ePower/codex-context-monitor](https://github.com/Cand1ePower/codex-context-monitor)**：奠定了核心架构、本地日志与 SQLite 跟踪、API 计费模型及 WPF 透明悬浮条基础。
- **[dongyue-19/codex-statusbar](https://github.com/dongyue-19/codex-statusbar)**：参考了 Codex 本地 `rate_limits` 额度与会话状态数据的读取思路。
- **Antigravity PowerTools**：参考了整体视觉体系与交互设计（三项内联状态胶囊、6 段上下文分布、可交互双曲线吞吐图与额度卡片）。

---

## 开源协议

基于 [MIT License](LICENSE) 开源。欢迎提交 Issue 或 Pull Request 交流改进。
