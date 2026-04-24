#!/bin/bash

CONFIG="/etc/frp/frpc.toml"
SETTINGS="/etc/frp/server.conf"
FRP_VERSION="0.68.0"
HEADER_END_MARKER="# === PROXIES ==="

# 颜色
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

ok()   { echo -e "${GREEN}✅ $1${NC}"; }
fail() { echo -e "${RED}❌ $1${NC}"; }
info() { echo -e "${YELLOW}🔧 $1${NC}"; }

# 加载服务器配置
load_settings() {
    if [ -f "$SETTINGS" ]; then
        source "$SETTINGS"
    else
        SERVER_IP=""
        SERVER_USER="root"
        SERVER_TOKEN=""
    fi
}

# 保存服务器配置
save_settings() {
    cat > "$SETTINGS" << EOF
SERVER_IP="$SERVER_IP"
SERVER_USER="$SERVER_USER"
SERVER_TOKEN="$SERVER_TOKEN"
SERVER_PASS="$SERVER_PASS"
EOF
}

# 远程执行命令（自动处理密码）
remote_exec() {
    if [ -n "$SERVER_PASS" ]; then
        sshpass -p "$SERVER_PASS" ssh -o StrictHostKeyChecking=no "$SERVER_USER@$SERVER_IP" "$@"
    else
        ssh "$SERVER_USER@$SERVER_IP" "$@"
    fi
}

# 远程上传文件
remote_scp() {
    if [ -n "$SERVER_PASS" ]; then
        sshpass -p "$SERVER_PASS" scp -o StrictHostKeyChecking=no "$@"
    else
        scp "$@"
    fi
}

# 检查服务器配置
check_server() {
    if [ -z "$SERVER_IP" ]; then
        echo "尚未配置服务器，请先进行服务器设置。"
        setup_server_config
    fi
}

# 检测本地架构
detect_arch() {
    local arch=$(uname -m)
    case $arch in
        x86_64)  echo "amd64" ;;
        aarch64) echo "arm64" ;;
        armv7l)  echo "arm" ;;
        *)       echo "amd64" ;;
    esac
}

# 配置服务器信息
setup_server_config() {
    echo ""
    echo "===== 服务器配置 ====="
    read -p "服务器公网 IP: " SERVER_IP
    read -p "服务器用户名 (默认 root): " input_user
    SERVER_USER="${input_user:-root}"
    read -p "FRP 认证密码: " SERVER_TOKEN
    read -sp "服务器 SSH 密码 (留空则用密钥): " SERVER_PASS
    echo ""

    save_settings
    ok "服务器配置已保存"
    echo "  IP: $SERVER_IP"
    echo "  用户: $SERVER_USER"
}

# 一键部署服务器
deploy_server() {
    check_server
    echo ""
    info "开始一键部署服务器 frps + nginx + certbot..."
    echo ""

    # 1. 下载 frp
    local arch="amd64"
    local filename="frp_${FRP_VERSION}_linux_${arch}.tar.gz"
    local url="https://github.com/fatedier/frp/releases/download/v${FRP_VERSION}/${filename}"
    local mirror_url="https://mirror.ghproxy.com/${url}"

    if [ ! -f "/tmp/$filename" ]; then
        info "下载 frp v${FRP_VERSION}..."
        wget -q --show-progress -O "/tmp/$filename" "$mirror_url" 2>/dev/null
        if [ $? -ne 0 ]; then
            info "镜像下载失败，尝试 GitHub 直连..."
            wget -q --show-progress -O "/tmp/$filename" "$url"
            if [ $? -ne 0 ]; then
                fail "下载失败，请手动下载 frp 到 /tmp/$filename"
                return 1
            fi
        fi
        ok "下载完成"
    else
        ok "本地已有 $filename，跳过下载"
    fi

    # 2. 上传到服务器
    info "上传 frp 到服务器..."
    remote_scp "/tmp/$filename" "$SERVER_USER@$SERVER_IP:/tmp/"
    if [ $? -ne 0 ]; then
        fail "上传失败，请检查服务器连接"
        return 1
    fi
    ok "上传完成"

    # 3. 远程安装配置
    info "远程安装 frps + nginx + certbot..."
    remote_exec bash -s "$FRP_VERSION" "$arch" "$SERVER_TOKEN" << 'REMOTE_SCRIPT'
set -e
FRP_VERSION=$1
ARCH=$2
TOKEN=$3

# 解压安装 frps
cd /tmp
tar -xzf frp_${FRP_VERSION}_linux_${ARCH}.tar.gz
cp frp_${FRP_VERSION}_linux_${ARCH}/frps /usr/local/bin/
mkdir -p /etc/frp

# 停掉可能占用 80 端口的旧 frps
systemctl stop frps 2>/dev/null || true

# frps 配置（用 8080，nginx 占 80）
cat > /etc/frp/frps.toml << EOF
bindPort = 7000
vhostHTTPPort = 8080
auth.token = "$TOKEN"
EOF

# systemd 服务
cat > /etc/systemd/system/frps.service << 'EOF'
[Unit]
Description=FRP Server
After=network.target

[Service]
ExecStart=/usr/local/bin/frps -c /etc/frp/frps.toml
Restart=always

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now frps

# 安装 nginx + certbot
apt update -qq
apt install -y -qq nginx certbot python3-certbot-nginx > /dev/null 2>&1

# nginx 默认 frp 转发配置
cat > /etc/nginx/conf.d/frp.conf << 'EOF'
server {
    listen 80;
    server_name *.worm3419.xin worm3419.xin;
    location / {
        proxy_pass http://127.0.0.1:8080;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
    }
}
EOF

# 删除 nginx 默认站点（避免冲突）
rm -f /etc/nginx/sites-enabled/default

nginx -t && systemctl enable --now nginx && systemctl reload nginx

echo "===== 服务器部署完成 ====="
echo "frps: $(systemctl is-active frps)"
echo "nginx: $(systemctl is-active nginx)"
REMOTE_SCRIPT

    if [ $? -eq 0 ]; then
        ok "服务器部署完成！"
    else
        fail "部署过程中出现错误"
    fi
}

# 一键部署本地 frpc
deploy_local() {
    check_server
    echo ""
    info "开始部署本地 frpc..."

    local arch=$(detect_arch)
    local filename="frp_${FRP_VERSION}_linux_${arch}.tar.gz"
    local url="https://github.com/fatedier/frp/releases/download/v${FRP_VERSION}/${filename}"
    local mirror_url="https://mirror.ghproxy.com/${url}"

    if [ ! -f "/tmp/$filename" ]; then
        info "下载 frp v${FRP_VERSION} (${arch})..."
        wget -q --show-progress -O "/tmp/$filename" "$mirror_url" 2>/dev/null
        if [ $? -ne 0 ]; then
            wget -q --show-progress -O "/tmp/$filename" "$url"
            if [ $? -ne 0 ]; then
                fail "下载失败"
                return 1
            fi
        fi
    fi

    cd /tmp
    tar -xzf "$filename"
    cp "frp_${FRP_VERSION}_linux_${arch}/frpc" /usr/local/bin/
    mkdir -p /etc/frp

    # 初始化配置
    if [ ! -f "$CONFIG" ]; then
        cat > "$CONFIG" << EOF
serverAddr = "$SERVER_IP"
serverPort = 7000
auth.token = "$SERVER_TOKEN"

# === PROXIES ===
EOF
    fi

    # systemd 服务
    cat > /etc/systemd/system/frpc.service << 'EOF'
[Unit]
Description=FRP Client
After=network.target

[Service]
ExecStart=/usr/local/bin/frpc -c /etc/frp/frpc.toml
Restart=always

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable --now frpc

    if systemctl is-active --quiet frpc; then
        ok "本地 frpc 部署完成并已启动"
    else
        fail "frpc 启动失败"
        journalctl -u frpc --no-pager -n 5
    fi
}

# 更换服务器（迁移）
migrate_server() {
    echo ""
    echo "===== 更换服务器 ====="
    echo "当前服务器: ${SERVER_IP:-未配置}"
    echo ""
    read -p "新服务器公网 IP: " new_ip
    read -p "新服务器用户名 (默认 root): " input_user
    new_user="${input_user:-root}"
    read -p "FRP 认证密码 (留空保持不变): " new_token

    if [ -z "$new_token" ]; then
        new_token="$SERVER_TOKEN"
    fi

    # 更新配置
    old_ip="$SERVER_IP"
    SERVER_IP="$new_ip"
    SERVER_USER="$new_user"
    SERVER_TOKEN="$new_token"
    save_settings

    # 更新 frpc.toml
    if [ -f "$CONFIG" ]; then
        sed -i "s/serverAddr = \".*\"/serverAddr = \"$SERVER_IP\"/" "$CONFIG"
        sed -i "s/auth.token = \".*\"/auth.token = \"$SERVER_TOKEN\"/" "$CONFIG"
        ok "本地 frpc 配置已更新"
    fi

    echo ""
    read -p "是否一键部署新服务器？(y/n): " do_deploy
    if [ "$do_deploy" = "y" ]; then
        deploy_server
    fi

    read -p "是否重启本地 frpc？(y/n): " do_restart
    if [ "$do_restart" = "y" ]; then
        restart_frpc
    fi

    ok "服务器迁移完成: $old_ip -> $SERVER_IP"
}

# 初始化配置文件
init_config() {
    if [ -f "$CONFIG" ] && ! grep -q "$HEADER_END_MARKER" "$CONFIG"; then
        echo "$HEADER_END_MARKER" >> "$CONFIG"
    fi
}

# 为域名配置 HTTPS 证书
setup_cert_for_domain() {
    local domain="$1"
    info "正在为 $domain 配置 HTTPS 证书..."
    remote_exec "certbot --nginx -d $domain --non-interactive --agree-tos --redirect"
    if [ $? -eq 0 ]; then
        ok "HTTPS 证书配置成功: $domain"
    else
        fail "证书配置失败，请手动执行: certbot --nginx -d $domain"
    fi
}

# 为已有 HTTP 代理配置 HTTPS 证书
setup_cert_existing() {
    check_server
    echo ""
    # 提取所有 HTTP 代理的域名
    local domains=()
    local names=()
    while IFS= read -r line; do
        local name=$(echo "$line" | cut -d'|' -f1)
        local domain=$(echo "$line" | cut -d'|' -f2)
        names+=("$name")
        domains+=("$domain")
    done < <(python3 -c "
import re
with open('$CONFIG') as f:
    content = f.read()
for m in re.finditer(r'\[\[proxies\]\]\nname = \"([^\"]+)\"\ntype = \"http\".*?customDomains = \[\"([^\"]+)\"\]', content, re.DOTALL):
    print(f'{m.group(1)}|{m.group(2)}')
")

    if [ ${#domains[@]} -eq 0 ]; then
        fail "没有找到 HTTP 代理"
        return
    fi

    echo "===== HTTP 代理列表 ====="
    for i in "${!domains[@]}"; do
        echo "  $((i+1))) ${names[$i]} -> ${domains[$i]}"
    done
    echo "  a) 全部配置"
    echo "  0) 取消"
    echo "=========================="
    read -p "选择要配置证书的代理: " choice

    if [ "$choice" = "0" ]; then
        return
    elif [ "$choice" = "a" ]; then
        for domain in "${domains[@]}"; do
            setup_cert_for_domain "$domain"
        done
    elif [ "$choice" -ge 1 ] 2>/dev/null && [ "$choice" -le ${#domains[@]} ]; then
        setup_cert_for_domain "${domains[$((choice-1))]}"
    else
        fail "无效选项"
    fi
}

# 添加 HTTP 代理
add_http() {
    check_server
    read -p "代理名称 (如 web): " name
    read -p "本地端口: " local_port
    read -p "域名 (如 app.worm3419.xin): " domain

    cat >> "$CONFIG" << EOF

[[proxies]]
name = "$name"
type = "http"
localPort = $local_port
customDomains = ["$domain"]
EOF
    ok "本地代理已添加: $domain -> 本地:$local_port"

    read -p "是否配置服务器 HTTPS 证书？(y/n): " setup_cert
    if [ "$setup_cert" = "y" ]; then
        setup_cert_for_domain "$domain"
    fi

    read -p "是否重启 frpc？(y/n): " do_restart
    if [ "$do_restart" = "y" ]; then
        restart_frpc
    fi
}

# 添加 TCP 代理
add_tcp() {
    check_server
    read -p "代理名称 (如 ssh): " name
    read -p "本地端口: " local_port
    read -p "远程端口 (公网访问端口): " remote_port

    cat >> "$CONFIG" << EOF

[[proxies]]
name = "$name"
type = "tcp"
localIP = "127.0.0.1"
localPort = $local_port
remotePort = $remote_port
EOF
    ok "已添加 TCP 代理: 公网:$remote_port -> 本地:$local_port"

    read -p "是否重启 frpc？(y/n): " do_restart
    if [ "$do_restart" = "y" ]; then
        restart_frpc
    fi
}

# 查看配置
show_config() {
    echo ""
    echo "===== 服务器信息 ====="
    echo "  IP: ${SERVER_IP:-未配置}"
    echo "  用户: ${SERVER_USER:-root}"
    echo ""
    echo "===== frpc 配置 ====="
    cat "$CONFIG" 2>/dev/null || echo "  配置文件不存在"
    echo "====================="
}

# 列出代理
list_proxies() {
    echo "当前代理列表:"
    echo "---"
    grep -A3 '^\[\[proxies\]\]' "$CONFIG" | grep -E 'name|type|localPort|remotePort|customDomains' | sed 's/^/  /'
    echo "---"
}

# 删除代理
delete_proxy() {
    list_proxies
    echo ""
    read -p "输入要删除的代理名称: " name
    python3 -c "
import re
with open('$CONFIG') as f:
    content = f.read()
pattern = r'\n*\[\[proxies\]\]\nname = \"$name\"[^[]*'
content = re.sub(pattern, '', content)
with open('$CONFIG', 'w') as f:
    f.write(content)
"
    ok "已删除代理: $name"

    read -p "是否重启 frpc？(y/n): " do_restart
    if [ "$do_restart" = "y" ]; then
        restart_frpc
    fi
}

# 重启 frpc
restart_frpc() {
    systemctl restart frpc
    sleep 1
    if systemctl is-active --quiet frpc; then
        ok "frpc 重启成功"
    else
        fail "frpc 重启失败:"
        journalctl -u frpc --no-pager -n 10
    fi
}

# 服务器远程管理
server_menu() {
    check_server
    while true; do
        echo ""
        echo "===== 服务器管理 ($SERVER_IP) ====="
        echo "1) 查看 frps 状态"
        echo "2) 重启 frps"
        echo "3) 查看 nginx 状态"
        echo "4) 重启 nginx"
        echo "5) 添加 HTTPS 证书"
        echo "6) 查看已有证书"
        echo "7) 查看 frps 配置"
        echo "8) 查看 nginx 配置"
        echo "0) 返回主菜单"
        echo "===================================="
        read -p "选择: " choice

        case $choice in
            1) remote_exec "systemctl status frps" ;;
            2) remote_exec "systemctl restart frps && echo '✅ frps 重启成功'" ;;
            3) remote_exec "systemctl status nginx" ;;
            4) remote_exec "systemctl restart nginx && echo '✅ nginx 重启成功'" ;;
            5)
                read -p "输入域名: " domain
                setup_cert_for_domain "$domain"
                ;;
            6) remote_exec "certbot certificates" ;;
            7) remote_exec "cat /etc/frp/frps.toml" ;;
            8) remote_exec "cat /etc/nginx/conf.d/frp.conf" ;;
            0) break ;;
            *) echo "无效选项" ;;
        esac
    done
}

# 主菜单
load_settings
mkdir -p /etc/frp
init_config

while true; do
    echo ""
    echo "===== FRP 代理管理 ====="
    echo "  服务器: ${SERVER_IP:-未配置}"
    echo "========================="
    echo "1) 添加 HTTP 代理"
    echo "2) 添加 TCP 代理"
    echo "3) 查看配置"
    echo "4) 列出代理"
    echo "5) 删除代理"
    echo "6) 重启 frpc"
    echo "7) 服务器管理"
    echo "8) 更换/迁移服务器"
    echo "9) 一键部署新服务器"
    echo "10) 一键部署本地 frpc"
    echo "11) 配置 HTTPS 证书"
    echo "0) 退出"
    echo "========================="
    read -p "选择: " choice

    case $choice in
        1) add_http ;;
        2) add_tcp ;;
        3) show_config ;;
        4) list_proxies ;;
        5) delete_proxy ;;
        6) restart_frpc ;;
        7) server_menu ;;
        8) migrate_server ;;
        9) deploy_server ;;
        10) deploy_local ;;
        11) setup_cert_existing ;;
        0) exit 0 ;;
        *) echo "无效选项" ;;
    esac
done
