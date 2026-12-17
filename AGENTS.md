# AGENTS.md

## ⚠️ 硬性限制：`any-listen/` 为只读参考代码

`any-listen/` 是一个 **git submodule**（参考代码），仅作底层实现的参考用途：

- **不要对它做任何改变**：不修改、不新增、不删除、不重构其任何文件。
- **不要对 submodule 内部做任何 git 操作**：不 `git add`/`git commit`、不改动其工作区内容或分支；submodule **指针**的更新只允许按下方「🔄 Submodule 更新跟进流程」在主仓库侧进行。
- **它的作用只是参考**：本项目 `iMusic/` 内的 AnyListen 系列解析层、资源动作契约、数据模型等「严格对齐」`@any-listen/` 时，只允许**读取**它的源码作为参照，任何改动都必须落在本项目自己的文件里。

违反此限制的变更一律不予接受。

---

## 🚫 不做向后兼容，只用最新 macOS API

本项目只面向最新 macOS，**不保留任何向后兼容代码**：

- **不写可用性分支**：禁止 `if #available` / `@available` / `ProcessInfo.operatingSystemVersion` 之类的版本判断与降级路径。
- **不用已弃用 API**：不使用旧版替代品（如 `foregroundColor`、`NavigationView`、旧式 `onChange(of:perform:)`、`cornerRadius`、`accentColor` 等），一律直接使用当前最新 API。
- **不加兼容层**：不为旧系统、旧数据格式或旧行为保留 shim、polyfill、双实现；需要变更时直接替换。
- **部署目标即最新**：`MACOSX_DEPLOYMENT_TARGET` 保持最新 macOS 版本，不为了多版本支持而下调。
- 注意：网络源/播放地址的降级链、无障碍偏好回退属于业务逻辑，不在此限制范围内。

---

## 📁 官方扩展 submodule（`extensions/`）

`extensions/` 下是 any-listen 生态的 3 个官方扩展，作为 **git submodule** 直接纳入本项目，
供 iMusic 解析层/脚本引擎对照与联调。同样**只读、不改**（与 `any-listen/` 同等约束）：

| 目录 | 仓库 | 在 iMusic 中的定位 |
|---|---|---|
| `extensions/gdstudio` | Morpheus799/gdstudio-repo | GD音悦台：`AnyListenGD`/`musicUrl` 兜底的同源实现（music-api.gdstudio.xyz 端点/降级链/封面/歌词）|
| `extensions/online-metadata` | any-listen-extension-online-metadata | 在线元数据增强（曲目/专辑补充信息）|
| `extensions/lx-api-source-loader` | any-listen-extension-lx-api-source-loader | LX 自定义源脚本加载器（对标 iMusic `UserApiEngine`）|

> 运行时在线播放：`online-metadata` 与 `lx-api-source-loader` 联合使用达成完全效果，GD音悦台为功能增强。
> 这些扩展的运行态安装在 any-listen 的 `packages/web-server/data/app/extension/ext/`（由扩展商店运行时拉取），
> 此处作为 submodule 保留其**源码**以便 iMusic 侧参照，不承担运行时的安装职责。

---

## 🔄 Submodule 更新跟进流程

submodule 内部内容始终只读（同上）；submodule **指针**按以下流程在主仓库侧维护：

1. **拉取**：在各 submodule 内 `git fetch --all --tags`，对比当前检出与远端最新（release tag / main）。
2. **审查**：逐条读增量提交与 diff，判断是否涉及 iMusic 对齐层（解析层、资源动作契约、数据模型、扩展宿主 API）。
3. **同步**：有涉及 → 先在本项目自己的文件里完成 Swift 参照同步并验证；无涉及 → 在提交信息中明确记录「无需同步」及理由。
4. **提交指针**：同步完成（或确认无需同步）后，主仓库 `git add <submodule路径>` 提交指针更新；提交信息需附每笔增量的审查结论。