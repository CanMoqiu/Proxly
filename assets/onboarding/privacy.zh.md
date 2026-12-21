#### 应用如何使用信息

Proxly 无需注册或登录。项目维护者没有用于接收应用运行数据的服务器，Proxly 不内置广告、使用统计或自动崩溃上报功能。应用会为下列用途处理你提供的信息及设备返回的数据。

- **连接设备。** 设备名称、控制器地址和端口、所选代理后端及界面偏好保存在本机。控制器密钥、SSH 密码和已确认的主机指纹使用系统安全存储。Proxly 使用凭据向你配置的控制器或 SSH 设备认证。控制器 API 可使用局域网 HTTP，请在可信网络中连接。
- **监控和管理。** 应用按所用功能读取运行状态、流量及订阅用量、连接 IP 和域名、规则以及 YAML 配置。控制器返回的信息用于在应用中显示数据或执行你选择的操作。代理流量由你部署的环境处理。
- **文件和安装包。** 导入或上传时，应用处理你通过系统文件选择器选中的文件。上传的 YAML 发送给你选择的设备。导出文件由你保存到所选位置。iOS 下载的 IPA 可在「文件」中的 `Proxly/Downloads` 找到。Android 安装更新时，应用将 APK 交给系统安装器，系统可能要求你允许 Proxly 安装未知应用。

#### 哪些联网功能会联系第三方

- **演示数据。** 选择下载后，Proxly 从 GitHub 获取包含模拟脚本和示例数据的演示包。演示包缺失或校验失败时，重新打开演示可能再次下载。下载请求不包含设备凭据。演示包保存在本机，删除演示设备时一并移除。
- **应用和面板更新。** 检查版本会访问 GitHub。你可在「关于 Proxly」关闭自动检查，仍可手动检查。下载安装包时，如果有可信的 SHA-256 校验值，应用可能先尝试 `gh.llkk.cc`、`gh.ddlc.top` 或 `ghfast.top`，再尝试 GitHub 原站。这些请求会让接收方看到网络请求所用的 IP 地址、请求的资源和常规 HTTP 信息。更新和镜像请求不会包含你的控制器密钥、SSH 密码或 YAML 文件。 [GitHub 隐私声明](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement)
- **面板联网功能。** 内置 Zashboard 的出口 IP 显示、IP 地理查询、连通性测试或地理数据库下载运行时，面板或你配置的控制器可能访问相关服务。例如 IP 查询可能向 `ipip.net`、`ip.sb`、`ipwho.is` 或 `ipapi.is` 提交查询所需的 IP，地理数据库可由 jsDelivr 下载。第三方可能按自己的规则处理请求和网络日志。
- **外链和反馈。** 你打开外链或在 GitHub 提交问题时，目标网站按其规则处理访问和你主动提交的内容。公开反馈可能被他人看到。请先移除真实设备地址、令牌、密码及含敏感信息的截图。 [GitHub 隐私声明](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement) · [Proxly 问题反馈](https://github.com/CanMoqiu/Proxly/issues/new/choose)

#### 保存、删除和联系

已保存的设备和界面偏好会供后续使用。在设置中可以编辑设备信息、删除非当前设备，或通过高级选项清除 SSH 信任记录。你可以手动删除已导出的文件和下载的安装包。iOS 可在系统设置中关闭 Proxly 的局域网权限，关闭后应用将无法通过该权限访问局域网设备。路由器上的配置、日志和你提交到第三方的内容由对应设备或服务管理。

如需了解本政策，或就项目维护者实际收到的信息提出查阅、更正或删除请求，可以通过项目的问题反馈入口联系维护者 `CanMoqiu`。在公开页面中仅描述问题。涉及敏感信息时，先与维护者确认私密沟通渠道。 [Proxly 项目反馈](https://github.com/CanMoqiu/Proxly/issues/new/choose) · [私密安全漏洞报告](https://github.com/CanMoqiu/Proxly/security/advisories/new)
