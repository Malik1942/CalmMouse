# 1.4.2：适配 macOS 27.3 的权限改动

日期：2026-12-27。范围：授权检测、授权引导、event tap 启动。不加新功能。

## 问题

macOS 27.3 把“设备控制和数据访问”（27.0 之前叫“辅助功能”）拆成了“系统与App保护覆盖”和“辅助功能”（[Apple 发布说明](https://developer.apple.com/documentation/macos-release-notes/macos-27_3-release-notes)）。普通 app 归到前者，而且用户可以只授权给部分 app。已有的授权继续有效。

1.4.1 在 27.3 上有四处不对：

1. 用 `AXIsProcessTrusted()` 判断授权。27.3 SDK 的头文件写明，用户只允许控制一个 app 时它也可能返回 true。这时 CalmMouse 显示“已授权”，实际收不到鼠标事件。
2. event tap 创建失败后不再重试，返回值也没人看。
3. 引导让用户去“辅助功能”，27.3 上普通 app 不在那里。27.0 到 27.2 的名字也不对。
4. 授权后正在运行的进程收不到事件，要重新打开 app。LinearMouse（[#1573](https://github.com/linearmouse/linearmouse/pull/1573)）和 PermissionPilot（[#3](https://github.com/arpitagarwal1301/PermissionPilot/pull/3)）都为此加了自动重启，两者都在真实的 27.3 上测过。

PermissionPilot 在 27.3（26C62）上还测到两点：系统从不弹授权对话框；`CGRequestPostEventAccess()` 不显示任何东西，但会把 app 放进 **+** 菜单的“最近请求”（[源码](https://github.com/arpitagarwal1301/PermissionPilot/blob/903586d/Sources/PermissionPilotCore/PermissionProbe.swift)）。

[Issue #35](https://github.com/Malik1942/CalmMouse/issues/35) 的诊断信息（27.3 beta，已授权，event tap 停止）符合 1 和 2，但没有复现过。

## 方案

**授权分三档**（`MouseAccess`）：没有、只有部分 app、所有 app。27.3 起用 `kAXTrustedCheckTargetAllApplications` 问系统，常量在运行时查找，旧版 Xcode（CI）也能编译。旧系统只有“没有”和“所有 app”。

**event tap 的启动**（`TapSupervisor`，纯逻辑）：

- 只要 CalmMouse 开着、而授权不完整或 tap 没在运行，就每 1.5 秒检查一次。
- “部分 app”变成“所有 app”时，重建 tap。
- 27.3 起，运行中才拿到完整授权、而 `CGPreflightPostEventAccess()` 仍为 false 时，需要重新启动。tap 能创建成功但收不到事件，所以不能看 tap 是否在运行。启动时就有完整授权的，不会因此提示，避免反复重启。
- 有完整授权但连续 4 次启动失败，也需要重新启动。
- 小窗开着时自动重启，之后回到欢迎导览的授权页（或设置 › 通用），显示已经就绪。小窗没开时显示“重新启动 CalmMouse”按钮。
- 刚授权、还没确定能不能用时，界面保持原样，不提前显示“一切就绪”。
- “部分 app”时仍然尝试启动 tap，不比 1.4.1 更严格。

**引导**：

- macOS 自己的弹窗（“想使用辅助功能控制这台电脑”）不说理由，1.4.1 在首次启动的第一秒就弹出。现在等用户看完理由、点了按钮才出现；点它的“打开系统设置”后，小窗跟着出现。27.3 起没有这个弹窗，按钮直接打开列表。
- 欢迎导览的授权页只说为什么需要，再加一个按钮“打开系统设置”。理由按设备写：妙控鼠标、滚轮鼠标、手柄各一句。界面里不出现“辅助功能”这个名字。第一版把步骤都写在这一页，太难读，而且“系统设置”打开后会盖住它。
- 授权好以后，这一页直接说明 CalmMouse 在菜单栏里、设置在哪里，不再另设一页“完成了”。没接设备时它就是最后一页；接了设备时，最后一页是设备自己的那一步。
- 点按钮后，“系统设置”旁边出现一个小窗（`PermissionGuideWindow`），用图示标出要点的地方。它浮在最前、不遮挡“系统设置”里要点的地方（屏幕太窄时盖住左边的侧栏）；授权完成后自动关闭并回到原来的窗口，“系统设置”退出时也关闭。
- 步骤按情况走：26 到 27.2 打开一个开关；27.3 起四步，说明要点“覆盖系统保护”；只授权了部分 app 时两步，改成整台 Mac。
- 小窗不写列表的名称：按钮会直接打开那个列表。各版本的名称写在 README。
- 设置 › 通用和菜单里的按钮打开同一个小窗。
- 授权页、设置 › 通用和菜单里都能重新启动 CalmMouse。
- “重置授权…”同时清除 PostEvent 和 ListenEvent 记录。Mos 有用户的旧记录让 tap 一直被拒，清掉后恢复（[Mos #1107](https://github.com/Caldis/Mos/issues/1107)）。

**诊断**：反馈模板和 `--status` 区分“部分 app”和“所有 app”。

## 不做

- 只在允许的 app 里工作（Rectangle 的做法）。CalmMouse 要处理每个 app 里的滚动。
- 向 Apple 申请辅助技术 entitlement。细节还没公布，CalmMouse 也不一定符合。

## 验收

- 所有测试通过，新逻辑先有失败的测试。
- 授权页和小窗的每种状态都截图看过，英文、简体、繁体、深色模式都放得下。
- 这台 Mac（26.6.2）上行为不变。
- 在 26.6.2 上用模拟的 27.3 状态走通三条流程：首次授权、从部分 app 改成全部、没开小窗时授权。真实的系统界面和授权行为仍要在 27.3 上确认。
- **发布前必须在 27.3 上实测**：全新安装、只选部分 app、从部分改成全部、从 1.4.1 更新。小窗里的按钮文字也要和 27.3 实际显示的核对。
