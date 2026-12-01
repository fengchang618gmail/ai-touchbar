# v1.0.0 发布验证

验证日期：2026-12-01。本机为 Apple Silicon / macOS 27；以下不等于 Intel 或 macOS 13 实机验证。

- 原生测试：30 项通过，覆盖 Hooks 合并、重复安装 / 移除、第三方配置保留、损坏 JSON 与符号链接保护、路径引号、Codex 日志增量读取和轮转、Claude token 去重及不完整流式记录、审批请求校验和首次决定生效。
- 构建：Universal Mach-O，包含 arm64 和 x86_64，部署目标 macOS 13。Intel 仅完成交叉编译，未进行实机运行测试。
- 登录项：以独立 QA Bundle ID 在当前 Mac 实测注册后为 enabled，注销后为 notRegistered；未执行真实注销 / 重启测试。默认注册逻辑调用相同的原生 SMAppService API。
- 包体：DMG 完整性、App ad-hoc 签名、ZIP 完整性和下载附件 SHA-256 校验；无 Apple Developer ID 证书，未公证。
- 资产：三张用户提供的照片已缩小并清除 EXIF；随包角色和图标使用项目原创绘图源文件生成。
- 发布范围：只包含本项目源码、原创建模素材、展示照片、文档与工作流，不包含工作区凭据、会话日志或运行状态。
- 工作区配置同步检查和安全验证通过；未修改其他子项目以完成发布。

真实审批仍取决于客户端发出 PermissionRequest Hooks 以及用户信任设置。本次没有借助 UI 自动化重新操作真实客户端审批，也没有在每个 MacBook 型号上测试。Cowork 独立审批与账户 token / 额度不在支持范围内。
