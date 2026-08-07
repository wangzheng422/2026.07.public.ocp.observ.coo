<!-- AI-Author: Codex (OpenAI model not exposed by runtime) -->

# 安装、迁移、备份与回滚

这份文档用于把 COO Observability Explorer 安装到新的 OpenShift 集群，或对现有
实验做备份、漂移检查和恢复。安装脚本默认保护已有平台配置：未明确授权时不改
UIPlugin、FlowCollector、ClusterLogForwarder 等共享资源。

## 1. 安装包内容

| 路径 | 用途 |
|---|---|
| `manifests/00-*.yaml` | 实验 Namespace、Quota、LimitRange |
| `manifests/05-core-operators.yaml` | 可选安装 COO、OTel、Tempo Operator；Operator Namespace 仅在不存在时创建 |
| `manifests/06-09*.yaml` | Loki Operator、先建立并等待 Quota 的隔离 Demo MinIO、LokiStack、Logging Operator |
| `manifests/11-logging-pipeline.yaml` | 只采集实验 Namespace 的 ClusterLogForwarder 与 Logging UIPlugin |
| `manifests/10-20*.yaml` | Tempo、OTel、应用、UWM、Tracing RBAC |
| `manifests/25-28*.yaml` | 可选 NetObserv Operator、FlowCollector、Demo、FlowMetric；Operator Namespace 不会被重写 |
| `manifests/30-*.yaml` | 英文/中文 OAuth Portal、独立 Service/Route/Cookie、共享只读 RBAC |
| `manifests/14-troubleshooting-uiplugin.yaml` | COO Troubleshooting Panel 与 Korrel8r 的源 CR |
| `manifests/40-42*.yaml` | monitoring UIPlugin、Perses Datasource、Dashboard |
| `app/` | 应用与 Network Demo 的 ConfigMap 源文件 |
| `portal/` | Portal 源码和截图资产 |
| `scripts/preflight.sh` | 登录、权限、CRD、冲突、共享前置检查 |
| `scripts/install.sh` | 分阶段幂等安装 |
| `scripts/verify.sh` | Rollout、CR、Route 和 Console URL 验证 |
| `scripts/backup.sh` | 不含 Secret payload 的完整源配置备份 |
| `scripts/uninstall.sh` | 保守回滚；默认不删共享资源和 Namespace |
| `.agents/skills/install-coo-observability/` | 项目内 Codex 安装 Skill |

## 2. 前置条件

安装器会读取 `ClusterVersion/version`。当前发行包在 OpenShift 4.20、4.21
和 4.22 范围内执行正式兼容性检查；4.20.32 与 4.22.8 已完成真实集群安装和
幂等复跑。范围以外的 OpenShift 4.x 不会被硬编码阻断，但会显示明确警告并继续
执行 API、CRD、StorageClass 和共享对象能力检查。无法识别为 OpenShift 4.x 时
会失败关闭，避免把普通 Kubernetes 集群误当作受支持目标。

- OpenShift 集群管理员权限；
- `oc`、`jq`、`openssl`、`python`；
- User Workload Monitoring；若 `cluster-monitoring-config` 不存在，完整安装会
  创建最小配置并启用；若目标已有该 ConfigMap，脚本只验证而不覆盖；
- 能访问 Red Hat Operator catalog 和容器镜像；
- 默认 StorageClass；若没有默认值，安装前设置 `LOKI_STORAGE_CLASS=<name>`；
- 若演示 UDN，集群必须提供 `UserDefinedNetwork` CRD；
- 若演示外部 TLS，实验 Pod 必须能进行 DNS 和 HTTPS egress。

当前验证环境使用以下 Operator 配置作为参考，不把版本锁死在安装脚本里：

| Operator | Package | Channel |
|---|---|---|
| Cluster Observability Operator | `cluster-observability-operator` | `stable` |
| Red Hat build of OpenTelemetry | `opentelemetry-product` | `stable` |
| Tempo Operator | `tempo-product` | `stable` |
| Network Observability Operator | `netobserv-operator` | `stable` |
| OpenShift Logging | `cluster-logging` | 目标 Catalog 中最高共同 `stable-X.Y` |
| Loki Operator | `loki-operator` | 与 OpenShift Logging 完全相同 |

Logging channel 选择遵循以下规则：安装器读取目标集群
`PackageManifest/cluster-logging` 与 `PackageManifest/loki-operator`，默认选择两者
共同提供的最高 `stable-X.Y`。`LOGGING_CHANNEL` 可显式固定到共同 channel。已有
Subscription 不允许降级，两者 channel 不一致时停止，跨越超过 N+2 时要求分阶段
升级；非本项目拥有的 Subscription 只在 channel 已兼容时复用，绝不接管或改写。
Operator 安装可能触发 Catalog 短暂刷新，因此选择器会等待两个 PackageManifest
共同 channel 稳定出现，而不会把瞬时空列表误报成不兼容。

完整 Demo 会自动创建隔离 MinIO、随机 Secret 和 `1x.demo` LokiStack，解决
clean cluster 上没有聚合日志的问题。它只用于短期演示，不是生产日志架构。
生产环境仍应按容量、可用性、retention、tenancy 和合规要求选择受支持的持久
对象存储。

## 3. 安装前确认目标

```bash
oc whoami
oc whoami --show-server
oc whoami --show-console
```

客户精简包的一键计划、安装和卸载入口：

```bash
./install.sh --plan
./install.sh
./uninstall.sh
```

根目录入口会优先保存输出到 `run-logs/`。如果安装包目录为只读（例如由
`root` 解压后交给普通运维用户执行），入口会自动回退到权限隔离的
`${TMPDIR:-/tmp}/coo-observe-run-logs.<uid>.*` 目录，并打印实际路径。也可通过
`COO_LOG_DIR` 明确指定可写目录；指定目录不可写时安装会直接失败。
完整安装入口默认启用 Operator 安装和
经过冲突保护的共享能力；卸载入口删除 Demo Namespace 和本项目拥有的共享对象，
但保留可能被其他业务复用的 Operator。

如果目标已经运行其他 AI、Korrel8r、Perses、Tracing 或 NetObserv 实验，先执行：

```bash
scripts/install.sh \
  --install-operators \
  --enable-shared-changes \
  --plan
```

计划阶段只读，不创建对象。出现以下冲突时安装会停止：

- `coo-observe-lab` 或 `coo-observe-portal` 已存在但没有项目 owner label；
- `coo-observe-tempo-writer` RBAC 已被其他项目占用；
- `FlowCollector/cluster` 已存在且不是本项目所有；
- 同名 UIPlugin 类型或 Perses 开关不兼容；
- 必需 CRD、权限、UDN 或工具缺失。

## 4. 完整安装

新集群推荐：

```bash
scripts/install.sh \
  --install-operators \
  --install-demo-logging \
  --enable-shared-changes
```

已经安装 COO、OTel、Tempo 和 NetObserv Operator，但还没有本 Demo 的日志栈：

```bash
scripts/install.sh --install-demo-logging --enable-shared-changes
```

只安装 namespaced 核心应用、Tempo/OTel 和 Portal，需要显式提供已有
ClusterLogForwarder/LokiStack；此模式不创建 Demo 日志栈，也不改变共享 UI、
Perses 或 FlowCollector：

```bash
scripts/install.sh --skip-network --skip-perses
```

可以单独使用：

- `--skip-network`：目标不支持 UDN，或已有 FlowCollector 不能变更；
- `--skip-perses`：目标不允许启用共享 monitoring UIPlugin；
- `--install-demo-logging`：从 Red Hat Catalog 选择 Logging/Loki 共同的最新
  `stable-X.Y`，安装隔离 LokiStack 和 Demo MinIO；可用
  `LOGGING_CHANNEL=stable-X.Y` 显式固定；
- 不传 `--enable-shared-changes`：不修改共享 UIPlugin、FlowCollector 或
  ClusterLogForwarder。

## 5. 安装脚本自动完成的事情

1. 安装或复用 Operator，先等待 CRD 出现，再等待 Established 和必需 Webhook Endpoint；
2. 安装或复用 Loki/Logging Operator，创建随机对象存储 Secret、隔离 MinIO、
   `1x.demo` LokiStack、application-only forwarder 和 Logging UIPlugin；
3. 创建三个项目 Namespace 和资源限制；在 clean cluster 上用最小、带 owner
   标记的 ConfigMap 启用 User Workload Monitoring；
4. 从 `app/*.py` 创建应用与 Network Demo ConfigMap；
5. 创建 Tempo、OTel、UWM、告警和持续发生器；
6. 启用或兼容复用 Troubleshooting Panel 与 distributed tracing UIPlugin，并等待 Korrel8r；
7. 若显式复用外部 ClusterLogForwarder，只追加 `coo-observe-lab`，并先保存完整 YAML；
8. 可选创建 FlowCollector、Slice、Network Demo 和 FlowMetric；
9. 可选启用 monitoring UIPlugin，等待 Perses CRD 后再创建 Datasource/Dashboard；
10. 从 `portal/server.py`、`portal/localization.py` 和 `portal/assets/` 以完整
    create/replace 方式生成共享 Portal ConfigMap，避免大截图资产触发
    `last-applied-configuration` annotation 大小限制；
11. 创建 `PORTAL_LOCALE=en` 英文 Portal 和 `PORTAL_LOCALE=zh` 中文 Portal，并为两者生成互不复用的随机 OAuth cookie Secret；
12. 从 `oc whoami --show-console` 自动注入 `CONSOLE_URL` 和 `APPS_DOMAIN`；
13. 等待两套 Portal rollout，验证实际 HTML 语言标记与标题，并通过 Loki gateway
    执行真实 authenticated LogQL 验证；若当前管理员使用客户端证书而没有 bearer
    token，验证器会申请一个仅具应用日志读取权限的 10 分钟 bound token，且不会保存或输出。

## 6. 为什么 Perses 被拆成 40、41、42 三个阶段

`PersesDatasource` 和 `PersesDashboard` CRD 由
`UIPlugin/monitoring` 对应的 COO 能力提供。新集群上必须先创建 monitoring
UIPlugin，等 CRD Established，再创建实验 Datasource 和 Dashboard。直接把
Dashboard 与核心应用放在同一个 YAML 中，会在全新集群上因为 CRD 尚不存在而
失败。

## 7. Logging 的安全处理

默认完整安装创建以下本项目对象：

- `coo-observe-logging`：10 GiB PVC、单副本 Demo MinIO、bucket Job；
- `openshift-logging/coo-observe-loki`：`1x.demo`、ViaQ、application tenant；
- `openshift-logging/coo-observe`：只 include `coo-observe-lab`；
- `UIPlugin/logging`：在 OpenShift Console 暴露 Logs 页面；
- 两个运行时生成的 Secret：只存在于集群，备份与发布包不保存 payload。

默认使用集群的 default StorageClass；可覆盖：

```bash
export LOKI_STORAGE_CLASS=<storage-class>
```

如果不用 `--install-demo-logging`，脚本也支持显式复用已有后端：

```bash
export CLUSTER_LOG_FORWARDER_NAMESPACE=<logging-namespace>
export CLUSTER_LOG_FORWARDER_NAME=<application-forwarder-name>
export LOKISTACK_NAMESPACE=<loki-namespace>
export LOKISTACK_NAME=<loki-stack-name>
```

未设置时，脚本会自动选择集群中唯一带 application input 的
ClusterLogForwarder 和唯一的 LokiStack。发现多个候选时不会猜测：
ClusterLogForwarder 会让共享安装停止，要求用户显式选择；多个 LokiStack
则要求显式设置，Portal 才会生成对应对象链接。

对外部 ClusterLogForwarder 的处理仍然是：修改前保存完整 YAML、只追加一个
Namespace、记录精确 delta，卸载时只撤销该 delta。项目自有 forwarder 不需要
做共享 patch。

## 8. 验证

完整安装：

```bash
scripts/verify.sh --expect-shared --expect-logging
```

跳过 Network/Perses：

```bash
scripts/verify.sh --skip-network --skip-perses
```

验证内容：

- 4 个核心 Deployment 和 5 个 Network Demo Deployment rollout；
- Portal rollout、Route host 和动态 Console URL；
- TempoMonolithic、OpenTelemetryCollector；
- ServiceMonitor、PrometheusRule；
- UIPlugin、Perses Datasource/Dashboard；
- FlowCollector、FlowCollectorSlice、FlowMetric。
- LokiStack、ClusterLogForwarder、Demo MinIO rollout；
- authenticated Loki gateway LogQL 至少返回一个 `coo-observe-lab` stream。

随后从 Portal 逐项检查 Logs、Metrics、Alerts、Traces、Correlate、Perses 和
Network Observability。动态计数不需要与截图完全相同，但 Namespace、实例、
tenant、过滤器和非零信号必须正确。

## 9. 完整源配置备份

```bash
scripts/backup.sh \
  --output "backups/$(oc whoami --show-server | sed 's#[^A-Za-z0-9]#-#g')-$(date +%Y%m%d-%H%M%S)"
```

备份包含：

- Namespace、Quota 和 LimitRange；
- 应用、Network Demo、Portal 源 ConfigMap 和二进制资产；
- Tempo、OTel、Instrumentation、UWM、Perses、NetObserv 源 CR；
- 项目 RBAC、Service、Route、NetworkPolicy；
- 项目 UIPlugin、FlowCollector、LokiStack、ClusterLogForwarder 和 Demo MinIO 源配置；
- COO、OTel、Tempo、NetObserv、Logging、Loki 的 OperatorGroup/Subscription 快照；
- 完整共享 ClusterLogForwarder 与 LokiStack 的 context-only 源配置；
- Secret 名称、类型和 owner 清单；
- 对象索引和 SHA-256。

备份明确排除：

- Secret payload、token、kubeconfig、registry credential；
- Pod、ReplicaSet、Event、EndpointSlice；
- Operator 生成的 Deployment、Service、ConfigMap、RBAC、Secret；
- status、UID、resourceVersion、managedFields。

恢复时以仓库 manifest 和安装脚本为准，不要把共享源文件盲目 apply 到另一套
已有实验的集群。

## 10. 回滚

只删除项目 namespaced 对象，保留 Namespace 和共享资源：

```bash
scripts/uninstall.sh --confirm
```

同时删除带项目 owner label 的共享 UIPlugin/FlowCollector：

```bash
scripts/uninstall.sh --confirm --remove-owned-shared
```

最后删除项目 Namespace（`coo-observe-lab`、`coo-observe-portal` 和由本项目
拥有的 `netobserv`）：

```bash
scripts/uninstall.sh \
  --confirm \
  --remove-owned-shared \
  --remove-namespaces
```

根目录 `./uninstall.sh` 会删除 project-owned LokiStack、ClusterLogForwarder、
Logging UIPlugin、Demo MinIO/凭据和 `coo-observe-logging` Namespace，并传入
`--remove-log-include`。只有安装器曾记录自己
追加了 `coo-observe-lab` 时才会撤销那一条；如果 Namespace 在安装前已经存在于
pipeline，安装器不会创建记录，卸载也不会删除它。`install-backups/` 中的完整
pre-change YAML 仍用于人工审计，不会被整份盲目恢复。

若完整安装曾在不存在 `cluster-monitoring-config` 的 clean cluster 上创建最小
UWM 配置，一键卸载只会在 owner/created-by 标记仍匹配且内容仍是原始
`enableUserWorkload: true` 时删除它；内容被用户扩展后会保留。

Operator 默认不卸载，因为可能已有其他租户或平台功能在使用。只有明确确认无
其他使用者时，才单独运行：

```bash
scripts/uninstall.sh --confirm --remove-project-operators
```

## 11. 重新安装和升级

安装脚本使用 declarative apply 和确定性的文件型 ConfigMap，可以重复运行。
升级 Portal 或 Demo 源码时重新运行安装即可；已有 cookie Secret 会保留，避免
强制所有用户退出。迁移到新集群时必须生成新 Secret，并重新读取目标 Console
和 apps domain。
