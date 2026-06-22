# OpenPBS 23.06.06 Ubuntu 24.04 单节点离线安装

这是经过 Ubuntu 24.04.3 实机验证的 OpenPBS 23.06.06 单节点安装方案，包含离线源码包、自动安装脚本、IP 更新脚本和中文教程。

## 文件说明

- `install-openpbs-23.06.06.sh`：自动安装、配置并提交测试作业。
- `openpbs-23.06.06-source.tar.gz`：OpenPBS 官方 `v23.06.06` 标签的干净源码包。
- `openpbs-23.06.06-source.tar.gz.sha256`：离线源码包校验值。
- `update-openpbs-ip.sh`：服务器 IP 变化后自动更新主机名解析并重启 PBS。
- `OpenPBS-Ubuntu-24.04-single-node.md`：详细中文安装和故障排查教程。

## 快速安装

把仓库中的全部文件放到 Ubuntu 普通用户的家目录，然后执行：

```bash
cd ~
chmod +x install-openpbs-23.06.06.sh
./install-openpbs-23.06.06.sh
```

脚本优先使用已有的 `~/openpbs-23.06.06` 源码目录。目录不存在时自动校验并解压离线包；两者都不存在时才尝试从 GitHub 下载源码。

## 更换 IP

```bash
cd ~
chmod +x update-openpbs-ip.sh
./update-openpbs-ip.sh
```

## 验证环境

- Ubuntu 24.04.3
- Python 3.12
- PostgreSQL 16
- OpenPBS 23.06.06
- Server、Scheduler、Comm 和 MOM 位于同一节点

详细步骤和注意事项请阅读 [完整中文教程](OpenPBS-Ubuntu-24.04-single-node.md)。

OpenPBS 源码来自 [openpbs/openpbs](https://github.com/openpbs/openpbs)，并遵循其原始许可证。
