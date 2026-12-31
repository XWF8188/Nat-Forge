# 安全政策

## 报告漏洞

如果你发现 Nat-Forge 或 NatSSH 的安全问题（例如凭据处理、脚本下载校验相关），
请不要公开开议题，通过 GitHub 的私密漏洞报告
（仓库 Security → Report a vulnerability）联系维护者。

## 说明

- NatSSH 的服务器密码只保存在 iOS 钥匙串；Tunnel token 部署时弹窗输入，
  经 SSH 加密通道送达，不保存、不进日志。
- 安装脚本在你自己的 VPS 上执行，固定版本并校验 SHA256，脚本内容请自行审查。
