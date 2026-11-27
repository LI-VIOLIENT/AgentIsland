# Agent Island

[English](./README.md) | 简体中文

> **开源致谢与来源声明**  
> 本项目是基于开源项目 **[Cindy (`makecindy/cindy`)](https://github.com/makecindy/cindy)**（Apache-2.0，Copyright 2026 XD Inc.）进行的**个人复刻、抽取与适配调整**，其中的 `NotchShape` 轮廓逻辑源自 **Code Island**（MIT，Copyright (c) 2026 wxtsky）。  
> 我们并没有从零设计灵动岛界面、角色皮肤与提示音效，而是将 Cindy 原生 macOS 灵动岛组件与素材抽取出来，结合个人日常使用习惯调整为纯本地、只读监听的多 AI Coding Agent 状态中心。

---

## 相对 Cindy 的复刻与调整

Cindy 原版包含完整的 Electron 桌面助手与基于 Hook 的审批交互；**Agent Island** 仅保留灵动岛视觉与提示体验，并将其调整为**不侵入原有工作流的纯只读状态监控器**：

- **严格只读监听（Zero-Hook）**
  - 绝不向 `~/.claude/hooks.json`、`~/.codex/hooks.json`、`~/.claude/settings.json` 或 Antigravity 配置写入任何 hook。
  - 不拦截工具调用、不接管命令确认弹窗，完整保留各 Agent 原有的 `auto-approve` / `always allow` 配置。
- **纯原生 macOS 应用（无 Electron）**
  - 完全使用 **SwiftUI + AppKit** 实现，可一键打包签名并安装到 `/Applications/AgentIsland.app`（支持启动台与 Spotlight 启动），日常常驻占用轻量。
- **三端本地 Agent 兼容**
  - **Antigravity (`agy`)**、**Codex CLI / Codex Desktop**、**Claude Code**。
- **聚焦当前待办的会话生命周期**
  - 仅展示正在运行、未查看的已完成任务，以及 4 小时内的近期报错；查看完成后自动收起隐藏，直到该会话产生新活动再浮现；支持左/右滑动或点击 `×` 手动忽略。
- **「跳到对话」直达宿主窗口**
  - 支持 Codex Desktop `codex://threads/<id>` 深链直达、CLI 终端标签页定位或 `claude --resume` / `codex resume` 恢复、以及唤起 Antigravity 宿主窗口。
- **上下文 Token 占用与自定义变色阈值**
  - 实时追踪最近一轮对话的上下文占用（支持识别 `/compact` 压缩后的回落）；灵动岛列表行仅展示按阈值着色的迷你进度条（悬停可看具体 Token 数），详情页与菜单栏显示完整用量；可在设置中按 **绝对 Token 数** 自定义橙/红变色阈值（默认 `120k` / `200k`，支持快捷预设、滑块与直接输入）。
- **菜单栏常驻、皮肤音效与多屏适配**
  - 顶部菜单栏弹窗（支持「活跃 / 待看」与「近期历史」切换）、轻提醒模式、macOS 通知中心提醒、完整保留 Cindy 10 套角色皮肤与 8 套提示音效，并支持硬件刘海屏、外接显示器及系统灵动岛自动避让。

---

## 只读数据源

| Agent | 本地只读监听路径 |
| :--- | :--- |
| **Antigravity (`agy`)** | `~/.gemini/antigravity/conversation_summaries.db`（`SQLITE_OPEN_READONLY` + immutable 回退）、`annotations/*.pbtxt`、`brain/*/transcript.jsonl` |
| **Codex CLI / Codex Desktop** | `~/.codex/state_5.sqlite`（只读 + WAL 指纹检测）、`~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` |
| **Claude Code** | `~/.claude/projects/*/*.jsonl`（支持默认过滤 Cindy 内部 bot 工作区会话） |

---

## 环境要求与快速开始

- **macOS 14.0+**
- **Xcode / Swift 5.10+**

```bash
# 1. 运行单元测试
swift test

# 2. 编译、生成图标、签名并安装到 /Applications/AgentIsland.app
chmod +x scripts/build-app.sh
./scripts/build-app.sh --install

# 3. 或手动打开
open /Applications/AgentIsland.app
```

也可以通过只读 CLI 参数快速检查本地抓取到的会话（不启动界面）：

```bash
swift run AgentIsland --dump-sessions
```

---

## 目录结构

```text
AgentIsland/
├── Package.swift
├── scripts/
│   ├── build-app.sh              # Release 构建、图标生成、签名与安装脚本
│   └── generate-icon.swift
├── Sources/AgentIsland/
│   ├── App/                      # AppDelegate、菜单栏、偏好设置与独立详情窗口、通知服务
│   ├── Island/                   # 灵动岛面板、几何布局、状态协调器、视图与 Cindy 角色/音效
│   ├── Models/                   # 会话数据模型、ContextUsage、AppSettings
│   ├── Monitors/                 # 三端只读监听器（agy / Codex / Claude）、SQLite/Tail 读取、跳到对话
│   └── Resources/                # Cindy 角色素材、提示音与动画 GIF
├── Tests/AgentIslandTests/       # 监听器、生命周期、布局几何与 Token 阈值单元测试
├── LICENSE
├── NOTICE
└── THIRD_PARTY_NOTICES.md
```

---

## 致谢与开源协议

- **灵动岛 UI、角色动画、提示音效与屏幕几何逻辑**：复刻并调整自 **[makecindy/cindy](https://github.com/makecindy/cindy)**（Copyright 2026 XD Inc.，Apache License 2.0）
- **`NotchShape` 异形轮廓**：源自 **Code Island**（Copyright (c) 2026 wxtsky，MIT License）
- 完整版权与第三方声明请见 [LICENSE](./LICENSE)、[NOTICE](./NOTICE) 与 [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md)。
