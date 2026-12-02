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
