# LocalPaste 架构与改动入口

Clipmori 是本机菜单栏应用。SwiftUI 负责显示，AppKit 接入菜单、历史面板和剪贴板。应用只有一个 SwiftData 写入者。数据流从采集进入历史库，用户选择粘贴时再从原始记录恢复剪贴板。生产代码没有远程 API、账户或后台同步。

```mermaid
flowchart LR
    App[LocalPasteApp / AppDelegate] --> Panel[PanelController]
    App --> Monitor[ClipboardMonitor]
    App --> Settings[SettingsView]
    Panel --> History[HistoryView / HistoryViewModel]
    Panel --> Paste[PasteCoordinator]
    History --> Store[ClipboardStore]
    Settings --> Store
    Monitor --> Store
    Settings --> Backup[备份导入导出]
    Backup --> Store
    Store --> DB[SwiftData]
    Store --> Index[ClipboardSummaryCache]
    App --> Persistence[ClipboardPersistence]
    Persistence --> DB
    History --> Preview[PreviewView / CardPreviewCache]
    Paste --> Board[NSPasteboard]
    Board --> Monitor
```

图中最后两条边是系统数据流。粘贴协调器通知采集器跳过自己写入的 changeCount。程序启动时，AppDelegate 组装服务。历史面板记录呼出时的目标应用，决定何时放弃焦点；PasteCoordinator 在写入前及延迟发送前再次核对目标。

| 改动对象 | 权威状态与边界 |
| --- | --- |
| 历史、收藏、分类 | ClipboardEntry、ClipCategory 保留 SwiftData 字段及外部附件。ClipboardStore 在主线程提交，刷新条目、分类、总字节及 revision。 |
| 原始内容 | StoredPasteboardPayload 按 item 保留 representations 的次序、类型、字节、字符串和文件引用。PayloadText 提取可搜索及可粘贴的文字。 |
| 搜索和预览 | 内存摘要供筛选与菜单可用性判断。磁盘摘要是可重建的派生数据。卡片缩略图有独立的像素及内存上限。 |
| 面板会话 | HistoryViewModel 持有查询、筛选、选择、预览和短期浏览位置。PanelController 管窗口、外部点击、键盘路由和目标应用。HorizontalWheelSupport 在视口内转换滚轮事件。 |
| 撤销 | ClipboardStore 仅在内存保存最近一次单条删除的快照，恢复时检查期限、现有分类和可用容量。 |
| 偏好 | UserDefaults 保存暂停、排除应用、容量、条数、快捷键和首次使用标记。系统拥有辅助功能授权、Carbon 热键注册和登录项实际状态。 |
| 备份 | ClipboardBackup 拥有 v1 文件格式、摘要校验和大小限制。预览引用 store revision，提交时复核本机变化与容量。 |
| 错误与诊断 | 数据库写入失败回滚并刷新。存储错误通过 store 或导入界面反馈。粘贴失败通过单次操作的回调反馈。摘要缓存失败后可从原始记录重建。启动建库失败会提示并退出。 |
| 外观 | AppBrand 管产品名称与图标，系统控件跟随 macOS 外观。历史面板、设置与欢迎窗口保留各自布局。 |
| 构建与交付 | project.yml 生成 Xcode 工程。run-regressions.sh 编译产品与冻结的旧库生成器，build-release.sh 生成双架构 App 和清单。DMG、签名和公证有独立脚本。output/portfolio 是展示素材与生成器。 |

## 需要一直兼容的契约

Bundle ID 为 `com.prince.LocalPaste`，可执行文件名为 `LocalPaste`。ClipboardPersistence 管应用专用目录、共享旧库识别和暂存迁移。旧模型夹具独立编译，需要保留旧字段与编码。导入带相同 ID 的条目时保留本机版本，分类可按名称合并。历史条数只计普通条目，容量计算覆盖收藏。文件类记录保存路径引用。自动粘贴需要系统辅助功能授权。

## 从任务找到代码

| 任务 | 修改入口 | 主要约束 |
| --- | --- | --- |
| 支持一种新的剪贴板表示 | ClipboardPayload 定义 PasteboardFormat，PasteboardCodec 读写 AppKit item，PayloadText 处理文字。 | 换格式后仍能恢复归档中未知 UTI 的原始字节。 |
| 修改保留条数或容量 | ClipboardStoragePolicy 提供边界与导入取整，ClipboardStore 执行淘汰。 | 采集同时限制原始采集量和实际编码字节数。导入检查总容量，保留可读取的历史大条目。 |
| 修改采集隐私 | CapturePreferences 管持久偏好与迁移，ClipboardMonitor 在读取和写入前核对来源。 | 暂停通知同步重置基线，系统切换期间放弃来源不明的变化。 |
| 修改搜索、卡片或面板快捷键 | HistoryViewModel 管筛选与缓存生命周期，HistoryCard 管卡片，PanelController 管窗口级路由。 | 输入法组字和原生编辑操作优先。卡片焦点由父视图传入。 |
| 调整备份 | ClipboardBackup 定义文件内容，ClipboardStore+Backup 生成导入计划，BackupSettingsView 呈现并确认。 | 确认的计划绑定目标库和原归档。确认后发生的历史变化会使旧计划失效。 |
| 调整授权、热键、登录项 | PastePermission、GlobalShortcutManager、LoginItemManager 分别接入系统。 | 生产实例由 AppDelegate 装配。自动回归用命名剪贴板及受控的前台、按键和授权回调。 |
| 修改构建与发行 | project.yml 管产品和 SDK 设置，scripts/build-release.sh 管双架构构建与产物记录。 | 构建输出、构建号、签名身份从 LOCALPASTE_BUILD_OUTPUT、LOCALPASTE_BUILD_NUMBER、LOCALPASTE_SIGNING_IDENTITY 读取。公证使用 Keychain profile。 |

### 依赖图与回归入口

运行 `scripts/check-architecture.sh --graph` 可生成当前源码的 Mermaid 图。节点按 Swift 文件命名，`ClipboardStore+Backup` 归入 `ClipboardStore`。图中的边来自源码里显式出现的顶层类型名称。上方的数据流图另画出系统剪贴板和回调连接。

`scripts/check-architecture.sh --compile` 会让 Swift 编译器逐个检查每个节点及其依赖源码，检查类型推断、跨文件函数和扩展成员的实际可用性。检查还限制原始写事务、SwiftData、热键、登录项和辅助功能 API 的调用位置。CI 经 `scripts/run-regressions.sh` 执行相同检查。

[架构决策](decisions.md) · [任务池与批次记录](progress.md) · [行为验证入口](../../Tests/README.md)
