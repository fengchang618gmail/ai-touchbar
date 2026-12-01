# v1.0.6 功能预览来源

本目录同时保留新版原生界面预览与用户提供的早期实拍。新图复用生产源码中的 `AgentCard.render`、`AgentCard.showDecision`、名称简化和滚动逻辑；并非实体 Touch Bar 截屏。本次恢复了早期截图中的原有角色状态素材，并重新导出全部预览。首图中的 Claude 模型使用 `Sonnet 5 High` 展示示例；其余字段沿用先前本机显示快照。该模型文字不代表快照中的原始模型，也未修改 App 的模型读取逻辑。

| 文件 | 内容 | 数据来源 |
| --- | --- | --- |
| `status-v1.0.6.png` | 状态、今日 M 用量、`5h…% / 7d…%` 余量与模型 / High 等级 | 运行中 App 的显示字段快照；Claude 模型在文档渲染输入中替换为 `Sonnet 5 High` 示例 |
| `approval-waiting-v1.0.6.png` | 等待审批的双卡 | 明确标记「审批演示」的示例数据 |
| `approval-actions-v1.0.6.png` | 展开后的操作摘要与同意 / 拒绝控件 | 原生 `NSSegmentedControl` 与 `ApprovalRequest.demo`，不执行命令 |
| `model-scroll-v1.0.6.gif` | 超长模型名往返滚动 | 示例模型与示例用量，复用生产版动画时序 |
| `usage.jpg`、`approval-waiting.jpg`、`approval-actions.jpg` | 早期实体 Touch Bar 实拍 | 作者提供，展示旧版外观，不代表当前字段布局 |

新版静态图为 896 × 70，GIF 为相同尺寸，循环播放。只展示卡片区域，未模拟实体 Touch Bar 的系统边框。PNG 去掉 EXIF / 文本元数据，保留必要的色彩配置；GIF 仅保留动画所需属性。未提交本机状态 JSON、路径、会话标识或真实工具请求。

## 重新生成

需要 macOS 和 Xcode Command Line Tools，渲染使用系统 AppKit / ImageIO；不需要第三方渲染包。先生成一份本机临时状态文件：

```bash
work_dir=$(mktemp -d)
"$HOME/Applications/ai-touchbar.app/Contents/MacOS/CodexTouchBar" --bridge-status > "$work_dir/state.json"
./scripts/render-readme.sh "$work_dir/previews" "$work_dir/state.json"
```

输出三张 PNG、滚动 GIF 和用于编码的临时帧。当前首图的 Claude 模型为展示示例：生成文档预览前，仅在临时状态文件中将 `claude.model` 设为 `claude-sonnet-5`、`claude.modelEffort` 设为 `high`，不修改 App 数据。直接使用运行状态重跑时会显示实际日志上报的模型。选择最终四个文件更新本目录即可，临时 JSON 与帧目录不应提交。发布前查看所有图片，确认没有个人路径、凭据或不适合公开的自定义模型标识。

本次尝试系统 `screencapture -b` 得到全黑结果，因此没有将该结果作为有效截图使用。README 对新版图片明确标为原生渲染预览，对审批 / GIF 标为演示数据；原始实拍另列为历史参考。
