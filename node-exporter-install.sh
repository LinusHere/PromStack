
#!/bin/bash
if [ $(id -u) -ne 0 ]; then
    echo "⚠️  错误提示：当前你使用的是非 root 用户执行该操作，直接运行 useradd 会权限不足报错"
    echo "✅ 请使用 sudo 重新执行本脚本，或者直接运行带 sudo 的命令："
    exit 1
fi

useradd --no-create-home --shell /usr/sbin/nologin node_exporter

cd /tmp
VER=1.9.1
wget https://github.com/prometheus/node_exporter/releases/download/v${VER}/node_exporter-${VER}.linux-amd64.tar.gz
tar xzf node_exporter-${VER}.linux-amd64.tar.gz
install -m 755 node_exporter-${VER}.linux-amd64/node_exporter /usr/local/bin/node_exporter

cat >/etc/systemd/system/node_exporter.service <<'EOF'
[Unit]
Description=Prometheus Node Exporter
After=network-online.target

[Service]
User=node_exporter
Group=node_exporter
Type=simple
ExecStart=/usr/local/bin/node_exporter
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now node_exporter
systemctl status node_exporter --no-pager


echo "安装完成，执行curl http://localhost:9100/metrics查看指标"
