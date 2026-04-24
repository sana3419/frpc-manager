# frpc-manager

交互式 FRP 客户端管理工具，一键部署 frps/frpc，管理代理和 HTTPS 证书。

## 功能

- **代理管理**：添加/删除/查看 HTTP/TCP 代理
- **HTTPS 证书**：通过 certbot 为 HTTP 代理自动配置 Let's Encrypt 证书，支持新建代理时配置或为已有代理补配
- **一键部署**：远程部署 frps + nginx + certbot，本地部署 frpc，均自动配置 systemd 服务
- **服务器管理**：远程查看/重启 frps、nginx，管理证书和配置
- **服务器迁移**：更换服务器时自动更新本地配置并可选部署新服务器
- **SSH 密码支持**：配置 SSH 密码后所有远程操作自动通过 sshpass 执行

## 架构

```
客户端 (frpc)                          服务器 (frps + nginx)
┌──────────────┐     frp tunnel     ┌──────────────────────┐
│ localPort    │ ◄──────────────► │ nginx (80/443)       │
│ (HTTP/TCP)   │                    │   ├─ certbot (HTTPS) │
│              │                    │   └─ frps (8080)     │
└──────────────┘                    └──────────────────────┘
```

## 安装

```bash
git clone https://github.com/sana3419/frpc-manager.git
cd frpc-manager
chmod +x install.sh
sudo ./install.sh
```

## 使用

```bash
frpc-manager
```

菜单：

```
===== FRP 代理管理 =====
  服务器: x.x.x.x
=========================
1)  添加 HTTP 代理
2)  添加 TCP 代理
3)  查看配置
4)  列出代理
5)  删除代理
6)  重启 frpc
7)  服务器管理
8)  更换/迁移服务器
9)  一键部署新服务器
10) 一键部署本地 frpc
11) 配置 HTTPS 证书
0)  退出
```

### 快速开始

1. 首次运行会提示配置服务器信息（IP、用户名、FRP 密码、SSH 密码）
2. 选 `9` 一键部署服务器端（frps + nginx + certbot）
3. 选 `10` 一键部署本地 frpc
4. 选 `1` 添加 HTTP 代理，输入域名后可自动配置 HTTPS
5. 选 `11` 为已有代理补配 HTTPS 证书

## 依赖

- `sshpass` — SSH 密码登录
- `python3` — 配置文件解析
- `wget` — 下载 frp

## 文件说明

| 文件 | 说明 |
|------|------|
| `frpc-manager.sh` | 主脚本 |
| `install.sh` | 安装脚本 |

运行后生成的配置文件：

| 路径 | 说明 |
|------|------|
| `/etc/frp/frpc.toml` | frpc 代理配置 |
| `/etc/frp/server.conf` | 服务器连接信息 |

## License

MIT
