# 发布安全约定

公开仓库仅包含本项目源码、已标注来源的角色素材与原创应用图标、作者提供的展示照片、文档和构建工作流。不得提交模型密钥、登录令牌、会话数据、本机配置、日志、数据库或运行环境。

- 历史作者 / 提交者使用 GitHub noreply 邮箱，避免公开本机电脑名称。
- ZIP 使用显式文件列表、Unicode 名称和 Unix 权限打包，不复制扩展属性或 `__MACOSX` / AppleDouble 文件。
- macOS 可能为本机文件和 DMG 文件系统自动生成 `com.apple.provenance` 标记。这不是登录或 API 凭据；ZIP 不携带此类文件系统附属元数据。
- App 运行只链接 macOS 系统库；用户安装时不需要 Python、Node、Homebrew 或 Xcode。源码构建 / 打包需要 Xcode Command Line Tools 和 Python 3 标准库；CI 使用 GitHub 官方 Actions。
- 工作流中的 `${{ github.token }}` 是 GitHub 在运行时注入的临时令牌表达式，不是仓库中的密钥值。
- 发布前扫描全部公开分支和标签、安装包内容与图片元数据，确认只上传项目文件。实际凭据比对仅在本机内存中完成，不保存凭据原文。
