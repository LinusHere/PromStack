
# Prometheus + Grafana 监控技术方案一键部署

基于 Docker Compose 的一站式主机监控方案，包含**指标采集 → 存储 → 可视化 → 告警**完整链路。开箱即用，适合作为 Linux 服务器监控的落地模板。

## 架构

```
                    ┌────────────────────────────────────────────┐
                    │                 被监控主机                 │
                    │                                            │
                    │   node_exporter :9100  ── 暴露 /metrics    │
                    └──────────────────┬─────────────────────────┘
                                       │ HTTP 拉取 (scrape)
┌──────────────────────────────────────▼──────────────────────────────────────┐
│                       Docker Compose 编排 (network: monitor)                │
│                                                                             │
│   ┌──────────────┐   触发告警    ┌────────────────┐   webhook  ┌─────────┐  │
│   │  Prometheus  │ ──────────▶ │  Alertmanager  │ ─────────▶ │ Webhook │  │
│   │    :9090     │              │     :9093      │             │ SMTP    │  │
│   └──────┬───────┘              └────────────────┘             └─────────┘  │
│          │                                                                  │
│          │ PromQL 查询                                                      │
│   ┌──────▼───────┐                                                          │
│   │   Grafana    │  ← 自动加载数据源 + Node Exporter Full 大盘               │
│   │    :3000     │                                                          │
│   └──────────────┘                                                          │
└─────────────────────────────────────────────────────────────────────────────┘
```

## 目录结构

```
.
├── docker-compose.yml                      # 三个服务统一编排
├── node-exporter-install.sh                # 被监控主机上安装 node_exporter 的脚本
├── prometheus/
│   ├── prometheus.yml                      # 采集配置 + 告警管理器注册
│   └── rules/
│       └── node_alerts.yml                 # 主机告警规则
├── alertmanager/
│   └── alertmanager.yml                    # 路由、接收器、抑制规则
└── grafana/
    └── provisioning/
        ├── datasources/prometheus.yml      # 自动配置 Prometheus 数据源
        └── dashboards/
            ├── dashboards.yml              # 大盘自动加载配置
            └── node-exporter-full_rev45.json  # Node Exporter Full (31 面板)
```

## 组件与端口

| 组件 | 镜像版本 | 端口 | 作用 |
| --- | --- | --- | --- |
| Prometheus | `prom/prometheus:v3.13.7` | 9090 | 指标拉取、存储、规则评估 |
| Alertmanager | `prom/alertmanager:v0.28.1` | 9093 | 告警分组、抑制、路由 |
| Grafana | `grafana/grafana:12.0.2` | 3000 | 可视化面板 |
| node_exporter | `1.9.1`（宿主机二进制） | 9100 | 采集主机 CPU/内存/磁盘/网络等指标 |

数据通过命名卷 `prometheus_data`、`alertmanager_data`、`grafana_data` 持久化。

## 快速开始

### 1. 在被监控主机（示例192.168.1.21）上安装 node_exporter

```bash
scp node-exporter-install.sh root@192.168.1.21:/tmp/
ssh root@192.168.1.21 "bash /tmp/node-exporter-install.sh"
```

脚本会创建 `node_exporter` 系统用户，安装二进制到 `/usr/local/bin`，并注册 systemd 服务（开机自启 + 异常重启）。

验证采集端：

```bash
curl -s http://192.168.1.21:9100/metrics | head
```

如主机开启了防火墙，需放行 9100：

```bash
firewall-cmd --add-port=9100/tcp --permanent && firewall-cmd --reload
# 或
ufw allow 9100/tcp
```

### 2. 调整采集目标

编辑 [prometheus.yml](file:///home/wei/monitor/prometheus/prometheus.yml)，把 `node` job 的 target 换成实际主机地址（可写多行，支持多个实例）：

```yaml
  - job_name: "node"
    static_configs:
      - targets:
          - "192.168.1.21:9100"
          - "192.168.1.22:9100"
```

### 3. 启动监控栈

```bash
docker compose up -d
docker compose ps
```

首次启动会拉取镜像，完成后访问：

- Prometheus：http://localhost:9090
- Alertmanager：http://localhost:9093
- Grafana：http://localhost:3000 （默认 `admin` / `123456`）

### 4. 查看效果

1. Prometheus 页面 → **Status → Targets**，确认 `prometheus` 与 `node` 两个 job 均为 `UP`。
2. Grafana → 左侧 **Dashboards** → `Node Exporter Full`，即可看到 CPU、内存、磁盘、网络等 31 个面板的实时曲线。

## 配置说明

### Prometheus 采集与告警

- `scrape_interval` / `evaluation_interval`：均为 15s，即每 15 秒抓取一次指标、评估一次告警规则。
- `rule_files` 挂载 `/etc/prometheus/rules/*.yml`，目录内新增规则文件后重启生效。
- `alerting` 中指向 `alertmanager:9093`，通过 compose 内部 DNS 访问。

### 告警规则（prometheus/rules/node-exporter-alert-rules.yml）

- 可用性 1 条‌：NodeDown，up{job="node"} == 0 持续 2 分钟触发，severity 为 critical
- CPU 5 条‌：高负载、iowait、steal、负载饱和、长期低负载
- 内存 5 条‌：可用内存不足、缺页压力、Swap 占用、OOM Kill、长期低负载
- 磁盘 9 条‌：空间与 inode 不足、24 小时写满预测、IO 繁忙与饱和、读写延迟、设备错误
- 网络 5 条‌：入/出向带宽、收发包错误率、Bond 降级
- 系统 11 条‌：fd 耗尽、conntrack、时钟偏移、systemd 服务崩溃、textfile 采集错误
- 硬件 6 条‌：温度告警、EDAC 内存错误、软 RAID 故障

`for` 字段用于抑制抖动，避免瞬时尖刺触发告警。

### Alertmanager 路由

- 默认接收器 `default`：webhook，`send_resolved: true` 会同时推送恢复通知。
- 按 `alertname` + `instance` 分组：`group_wait 30s` 聚合、`group_interval 5m`、`repeat_interval 12h` 重复提醒。
- 抑制规则：同一 `instance` 上存在 `critical` 告警时，屏蔽其 `warning` 告警，避免重复打扰。

> **使用前必改**：1.`global`和`email_configs`中smtp和email相关的参数替换成自己实际的邮箱配置；2.`receivers` 中的 `http://your-webhook.example.com/...` 是占位地址，请替换为企业微信/钉钉/飞书机器人或自建接收服务。

### Grafana 自动化配置

- 数据源通过 provisioning 声明，指向 `http://prometheus:9090`（容器内网地址），并设为默认。
- 大盘目录 `/etc/grafana/provisioning/dashboards` 每 30 秒扫描一次，`allowUiUpdates: true` 表示允许在 UI 上临时改动，但重启后会回到文件版本。
- 若需持久化 UI 上的修改，请在 Grafana 中导出 JSON 覆盖该文件。

## 验证与排障

```bash
# 校验 Prometheus 配置与规则语法
docker exec prometheus promtool check config /etc/prometheus/prometheus.yml

# 重载Prometheus配置（在容器外改了Prometheus配置后）
curl -X POST http://localhost:9090/-/reload

# 校验 Alertmanager 配置
docker exec alertmanager amtool check-config /etc/alertmanager/alertmanager.yml

# 修改配置/规则后热加载（SIGHUP，无需重启容器）
docker exec prometheus kill -HUP 1

# 查看各服务日志
docker compose logs -f prometheus
```

常见问题：

| 现象 | 排查方向 |
| --- | --- |
| target 状态为 `DOWN` | 被监控机 node_exporter 是否运行、9100 是否放行、target 地址是否正确 |
| Grafana 无数据 | 数据源 URL 是否为 `http://prometheus:9090`；时间范围是否选对 |
| 告警不推送 | webhook 地址仍是占位符；Alertmanager 日志中是否有 4xx/超时 |
| 规则未生效 | 规则文件是否在 `rules/` 目录且以 `.yml` 结尾；配置是否 reload |

## 安全提示

本项目为实战演示配置，上生产前建议：

- 修改 Grafana 默认密码，改用环境变量或 Docker secret 注入，不要明文写在 compose 里。
- 不要将 9090 / 9093 / 3000 直接暴露到公网，建议前置 Nginx 并开启鉴权与 TLS。
- Grafana 已设置 `GF_USERS_ALLOW_SIGN_UP: "false"`，关闭自助注册。






