#!/bin/bash
# frpc-manager 安装脚本

set -e

TARGET="/usr/local/bin/frpc-manager"

# 检查依赖
for cmd in sshpass python3 wget; do
    if ! command -v "$cmd" &>/dev/null; then
        echo "正在安装 $cmd..."
        apt install -y "$cmd" 2>/dev/null || { echo "请手动安装 $cmd"; exit 1; }
    fi
done

# 安装主脚本
cp "$(dirname "$0")/frpc-manager.sh" "$TARGET"
chmod +x "$TARGET"

echo "安装完成，运行 frpc-manager 启动"
