# 卡片角色素材

1.0.6 按作者提供的早期 Touch Bar 截图，恢复蓝色圆头机器人和橙色像素角色。`mascots/` 保存早期版本留存的 PNG 原文件，`Resources/` 中为随 App 打包的同一份素材。此次没有从截图裁图，也没有重新生成角色。

每个角色包含 `idle`（待命）、`working`（工作）、`approval`（等待审批）、`done`（完成）四种已有状态。恢复时保留原始像素和透明背景；状态选择由原有卡片逻辑负责，不增加动画定时器。

- **Claude 橙色角色**：对应 Claude Code 的 Clawd 形象。Anthropic 的[官方更新记录](https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md)明确使用 Clawd mascot 的名称。这里的历史 PNG 不声称是 Anthropic 官方发布的标准 Logo 文件。
- **蓝色机器人**：沿用早期项目留存素材，尚未核实最初作者及原始发布页，不将其标注为 OpenAI / GPT 官方 Logo 或项目原创作品。[OpenAI 官方品牌说明](https://openai.com/brand/)中的 Logo 标识与此机器人不同。

第三方角色、商标和这些 PNG 不纳入本项目代码的 MIT 授权；本项目不代表其权利人，不宣称官方合作或背书。应用图标 `AppIcon.icns` 仍为项目自己的双角色抽象图形。

从素材源重新导出打包文件：

```bash
xcrun swift scripts/sprites.swift Resources
```

导出仅复制 8 个状态 PNG，不改变像素。后续新增状态应延续这里的形象，并记录改动来源与用途。
