"""UI and scenario localization for the COO Observability Portal.

The portal keeps Kubernetes resource names, API paths, metric names, and
product names stable across locales.  Only prose shown to a user is
translated.  ``localize_scenarios`` always returns a deep copy so rendering a
localized view cannot mutate the canonical scenario data.
"""

# AI-Author: luna_worker (OpenAI gpt-5.6-luna)
# AI-Author: Codex (OpenAI model not exposed by runtime)

from copy import deepcopy


_UI_EN = {
    "html_lang": "en",
    "title": "COO Observability Explorer",
    "brand_title": "Observability Field Guide",
    "brand_subtitle": "COO Observability Explorer",
    "use_cases": "Use cases",
    "nav_aria": "Observability scenarios",
    "isolated_lab": "Isolated lab",
    "resize_aria": "Resize scenario navigation",
    "resize_title": "Drag to resize the navigation; double-click to reset",
    "isolated_namespaces": "Isolated namespaces:",
    "conflict_preflight": (
        "Conflict preflight protects existing AI, Logging, Tracing, Perses, "
        "NetObserv, and other lab resources."
    ),
    "sso": "OpenShift SSO",
    "topology_aria": "Observability signal path",
    "scenario_portal": "Scenario Portal",
    "sample_api": "Sample API",
    "live_inventory": "Live Kubernetes API inventory",
    "refresh_live": "Refresh live objects",
    "refresh_prompt": (
        "Select “Refresh live objects” to query resources visible to the "
        "Portal service account."
    ),
    "footer": (
        "AI-Author: Codex (OpenAI model not exposed by runtime) · Reproducible "
        "procedures and evidence are maintained with the project."
    ),
    "use_case": "Use case",
    "objects": "Objects",
    "backend_apis": "Backend APIs",
    "ocp_actions": "OCP actions",
    "console_journey": "Console journey",
    "guided_workflow": "Guided Console workflow · {count} steps",
    "guided_with_screenshots": (
        "Guided Console workflow · {count} steps with live screenshots"
    ),
    "step": "Step {number}",
    "open_step_screenshot": "Open step {number} screenshot ↗",
    "feature_lab_guide": "Feature lab guide",
    "network_feature_labs": "Network Observability feature labs · {count}",
    "deep_link_boundary": "Deep-link boundary:",
    "deep_link_note": (
        "NetObserv stores the time range and filters in the URL, but not the "
        "selected Overview / Traffic flows / Topology tab or a chart anchor. "
        "Each action explains what to select and where to scroll after opening."
    ),
    "open_live_screenshot": "Open live Console screenshot ↗",
    "scope": "Scope",
    "openshift_console": "OpenShift Console",
    "endpoint_integration": "Endpoint / Integration",
    "role": "Role",
    "implementation_map": "Implementation map",
    "objects_integrations": "Objects and backend integrations",
    "openshift_actions": "OpenShift actions",
    "open_live_evidence": "Open the live evidence",
    "view_in_ocp": "View in OCP ↗",
    "not_created": "not created",
    "cluster_scoped": "cluster-scoped",
    "read": "read",
    "write_query": "write / query",
    "platform_integration": "platform integration",
    "query_failed": "Query failed:",
    "no_objects": "No objects",
    "loading": "Loading…",
    "error": "Error:",
}


_UI_ZH = {
    "html_lang": "zh-CN",
    "title": "COO 可观测性探索器",
    "brand_title": "可观测性现场指南",
    "brand_subtitle": "COO 可观测性探索器",
    "use_cases": "用例",
    "nav_aria": "可观测性场景",
    "isolated_lab": "隔离实验空间",
    "resize_aria": "调整场景导航宽度",
    "resize_title": "拖动调整导航宽度；双击恢复默认",
    "isolated_namespaces": "隔离命名空间：",
    "conflict_preflight": (
        "冲突预检会保护现有 AI、Logging、Tracing、Perses、NetObserv 以及其他实验资源。"
    ),
    "sso": "OpenShift SSO",
    "topology_aria": "可观测性信号路径",
    "scenario_portal": "场景门户",
    "sample_api": "示例 API",
    "live_inventory": "实时 Kubernetes API 资源清单",
    "refresh_live": "刷新实时对象",
    "refresh_prompt": "选择“刷新实时对象”以查询 Portal 服务账号可见的资源。",
    "footer": (
        "AI-Author: Codex (OpenAI model not exposed by runtime) · 项目维护可复现的操作流程与证据。"
    ),
    "use_case": "用例",
    "objects": "对象",
    "backend_apis": "后端 API",
    "ocp_actions": "OCP 操作",
    "console_journey": "Console 操作流程",
    "guided_workflow": "引导式 Console 工作流 · {count} 步骤",
    "guided_with_screenshots": "引导式 Console 工作流 · {count} 步骤（含实时截图）",
    "step": "第 {number} 步",
    "open_step_screenshot": "打开第 {number} 步截图 ↗",
    "feature_lab_guide": "功能实验指南",
    "network_feature_labs": "Network Observability 功能实验 · {count}",
    "deep_link_boundary": "深层链接边界：",
    "deep_link_note": (
        "NetObserv 会在 URL 中保存时间范围和过滤条件，但不会保存所选的 Overview / "
        "Traffic flows / Topology 标签页或图表锚点。每个操作都会说明打开后应选择的内容和滚动位置。"
    ),
    "open_live_screenshot": "打开实时 Console 截图 ↗",
    "scope": "作用域",
    "openshift_console": "OpenShift Console",
    "endpoint_integration": "端点 / 集成",
    "role": "用途",
    "implementation_map": "实现映射",
    "objects_integrations": "对象与后端集成",
    "openshift_actions": "OpenShift 操作",
    "open_live_evidence": "打开实时证据",
    "view_in_ocp": "在 OCP 中查看 ↗",
    "not_created": "未创建",
    "cluster_scoped": "集群级",
    "read": "读取",
    "write_query": "写入 / 查询",
    "platform_integration": "平台集成",
    "query_failed": "查询失败：",
    "no_objects": "无对象",
    "loading": "加载中…",
    "error": "错误：",
}


_SCENARIO_SUFFIX_ZH = {
    # Logs, Metrics, Traces, Correlate, Network, Power, and GPU are the
    # scenario/product names used in the corresponding OpenShift surfaces;
    # keep those names recognizable while translating their descriptions.
    "logs": "Logs · 结构化日志",
    "metrics": "Metrics · SLI 与告警",
    "traces": "Traces · OTLP 与采样",
    "correlate": "Correlate · Korrel8r",
    "perses": "Perses · 统一仪表盘",
    "network": "Network · NetObserv",
    "power": "Power · Kepler 前置条件",
    "gpu": "GPU · 仅前置条件",
}


_STATUS_ZH = {
    "ready": "就绪",
    "prerequisite missing": "缺少前置条件",
    "not-applicable": "不适用",
}


_SUMMARY_ZH = {
    (
        "The Demo is producing pod stdout, but no ClusterLogForwarder and "
        "LokiStack were discovered. Aggregated search is intentionally disabled "
        "instead of being shown as ready. Install the complete logging phase or "
        "inspect the Pod logs fallback."
    ): (
        "Demo 正在产生 Pod 标准输出，但未发现 ClusterLogForwarder 和 LokiStack。"
        "聚合搜索会明确禁用，不会伪装为就绪；请安装完整 Logging 阶段，或查看 Pod 日志回退路径。"
    ),
    (
        "Deployment/coo-observe-traffic calls the sample API every five seconds. "
        "The application-only ClusterLogForwarder continuously collects its JSON "
        "stdout into the isolated LokiStack, while the Logging UIPlugin exposes "
        "search in OpenShift Console. trace_id and span_id connect indexed log "
        "events to their traces."
    ): (
        "Deployment/coo-observe-traffic 每 5 秒调用示例 API。仅应用的 ClusterLogForwarder "
        "持续收集其 JSON 标准输出并写入隔离的 LokiStack；Logging UIPlugin 在 OpenShift "
        "Console 中提供搜索。trace_id 和 span_id 将已索引的日志事件与其 trace 关联起来。"
    ),
    (
        "The generator creates traffic every five seconds while User Workload "
        "Monitoring scrapes low-cardinality metrics. Availability and latency SLIs "
        "are backed by recording rules and a deliberately firing, controlled-error alert."
    ): (
        "发生器每 5 秒产生流量，User Workload Monitoring 持续抓取低基数指标。"
        "可用性和延迟 SLI 由 recording rule 支撑，并配有一个刻意触发的可控错误告警。"
    ),
    (
        "The generator creates requests every five seconds. A dedicated OpenTelemetry "
        "Collector receives traces and logs, retains errors, slow requests, and a 10% "
        "baseline with tail sampling, then writes continuously to Tempo through the "
        "tenant gateway. The action opens a 30-minute, 500-trace view so the default "
        "20-result cap does not look like a data gap."
    ): (
        "发生器每 5 秒产生请求。独立的 OpenTelemetry Collector 接收 traces 和 logs，"
        "通过 tail sampling 保留错误、慢请求和 10% 基线，再经租户网关持续写入 Tempo。"
        "操作会打开最近 30 分钟、最多 500 条 trace 的视图，避免默认 20 条结果上限造成数据缺失的错觉。"
    ),
    (
        "The installer ensures a compatible COO Troubleshooting Panel source and waits "
        "for its Console plugin and Korrel8r backend. The Console plugin is launched "
        "from an active alert instance, not from a Deployment page. From the isolated "
        "sample Pod, Korrel8r can relate alerts, logs, metrics, events, and Kubernetes "
        "owners; live result counts vary with the selected time range."
    ): (
        "安装器确保存在兼容的 COO Troubleshooting Panel 数据源，并等待其 Console 插件和 "
        "Korrel8r 后端。Console 插件从活动告警实例启动，而不是从 Deployment 页面启动。"
        "从隔离的示例 Pod 出发，Korrel8r 可关联告警、日志、指标、事件以及 Kubernetes 所属对象；"
        "实时结果数量会随所选时间范围变化。"
    ),
    (
        "Troubleshooting Panel was not enabled by this installation. Re-run the full "
        "installer with shared changes enabled before using this scenario."
    ): "此次安装未启用 Troubleshooting Panel。启用 shared changes 后重新运行完整安装器，再使用此场景。",
    (
        "The official monitoring UIPlugin enables the COO-managed shared Perses service, "
        "while coo-observe-lab owns a separate datasource and dashboard for availability, "
        "request rate, and error rate. The installer does not modify source CRs owned by "
        "platform or AI workloads."
    ): (
        "官方 monitoring UIPlugin 启用由 COO 管理的共享 Perses 服务，同时由 coo-observe-lab "
        "独立拥有用于可用性、请求率和错误率的 datasource 与 dashboard。安装器不会修改平台或 AI "
        "工作负载拥有的源 CR。"
    ),
    (
        "Red Hat Network Observability runs eBPF agents with PacketDrop, DNSTracking, "
        "FlowRTT, PacketTranslation, UDNMapping, and TLSTracking enabled. A dedicated "
        "demo Loki stores flow records while several workloads continuously create "
        "service-chain, DNS, external HTTPS, denied, and secondary-network traffic."
    ): (
        "Red Hat Network Observability 运行启用 PacketDrop、DNSTracking、FlowRTT、"
        "PacketTranslation、UDNMapping 和 TLSTracking 的 eBPF agent。独立的 Demo Loki 保存流记录，"
        "多个工作负载持续产生服务链、DNS、外部 HTTPS、拒绝流量和二级网络流量。"
    ),
    (
        "Power Monitoring is intentionally not installed when the target nodes are virtual "
        "machines, where the supported Kepler scenario cannot produce valid hardware energy "
        "telemetry. This card records the prerequisite boundary and migration condition."
    ): (
        "目标节点是虚拟机时不会安装 Power Monitoring，因为受支持的 Kepler 场景无法产生有效的硬件能耗遥测。"
        "此卡记录前置条件边界和迁移条件。"
    ),
    (
        "The target has no GPU, so GPU Operator is intentionally excluded. This card records "
        "the hardware and Operator prerequisites without fabricating GPU telemetry."
    ): (
        "目标环境没有 GPU，因此明确排除 GPU Operator。此卡记录硬件和 Operator 前置条件，不伪造 GPU 遥测。"
    ),
}


_OBJECT_PAREN_ZH = {
    "application-only": "仅应用日志",
    "Demo object store": "Demo 对象存储",
    "continuous generator": "持续发生器",
    "installed or compatibly reused": "已安装或兼容复用",
    "COO managed": "COO 管理",
}

_OBJECT_LABEL_ZH = {
    "No objects created (Power Monitoring prerequisite not met)": (
        "未创建对象（未满足 Power Monitoring 前置条件）"
    ),
    "No objects created (no GPU; GPU Operator excluded)": (
        "未创建对象（无 GPU；已排除 GPU Operator）"
    ),
}


_LINK_LABEL_ZH = {
    "View Pods (stdout fallback)": "查看 Pods（标准输出回退）",
    "View Pods": "查看 Pods",
    "Query metrics": "查询指标",
    "View firing alert": "查看触发中的告警",
    "Open OCP Observe Traces": "打开 OCP Observe Traces",
    "Open Jaeger UI": "打开 Jaeger UI",
    "View Collector": "查看 Collector",
    "Start correlation from the filtered alert": "从过滤后的告警开始关联",
    "View Troubleshooting UIPlugin": "查看 Troubleshooting UIPlugin",
    "Open COO Observe Lab dashboard": "打开 COO Observe Lab 仪表盘",
    "View Dashboard CR": "查看 Dashboard CR",
    "View Datasource CR": "查看 Datasource CR",
    "Query the dashboard PromQL": "查询仪表盘 PromQL",
    "Open filtered Network Traffic": "打开过滤后的 Network Traffic",
    "Open Network Traffic (scroll to drops)": "打开 Network Traffic（下滚至丢包图）",
    "View deny policy": "查看拒绝策略",
    "Open Network Traffic (scroll to RTT)": "打开 Network Traffic（下滚至 RTT）",
    "Open Network Traffic (TLS at top)": "打开 Network Traffic（TLS 在顶部）",
    "Open DNS Overview (destination namespace)": "打开 DNS Overview（目标 Namespace）",
    "Open lab DNS flow records": "打开实验 DNS 流记录",
    "View generator logs": "查看发生器日志",
    "Open UDN flow records": "打开 UDN 流记录",
    "View UDN CR": "查看 UDN CR",
    "Query FlowMetric": "查询 FlowMetric 指标",
    "View FlowMetric CR": "查看 FlowMetric CR",
    "Open Network Traffic": "打开 Network Traffic",
    "View FlowCollector": "查看 FlowCollector",
    "View demo Pods": "查看 Demo Pods",
    "View Nodes": "查看 Nodes",
}


_STEP_ZH = {
    (
        "After the action opens, confirm Project: coo-observe-lab and the single firing "
        "CooObserveIntentionalErrors alert."
    ): "操作打开后，确认 Project: coo-observe-lab，并看到唯一一个处于 Firing 状态的 CooObserveIntentionalErrors 告警。",
    (
        "Select CooObserveIntentionalErrors, then select the active alert whose description "
        "says the isolated sample API generated a 5xx response."
    ): "选择 CooObserveIntentionalErrors，然后选择描述为 the isolated sample API generated a 5xx response 的活动告警。",
    (
        "On Alert details, confirm namespace=coo-observe-lab, service=coo-observe-api, and "
        "pod=coo-observe-api-…, then open Troubleshooting Panel."
    ): "在 Alert details 中确认 namespace=coo-observe-lab、service=coo-observe-api 和 pod=coo-observe-api-…，然后打开 Troubleshooting Panel。",
    (
        "Read the Alert → Pod → Metric / ReplicaSet / Deployment / Node / Application (Log) "
        "graph and select the Pod node."
    ): "阅读 Alert → Pod → Metric / ReplicaSet / Deployment / Node / Application (Log) 关联图，然后选择 Pod 节点。",
    (
        "When the main page switches to the coo-observe-api Pod, select Focus in the panel "
        "to rerun the graph from that Pod. Use ⋮ beside a category to open its query or results."
    ): "主页面切换到 coo-observe-api Pod 后，在面板中选择 Focus，以该 Pod 重新查询关联图。使用类别旁的 ⋮ 打开其查询或结果。",
    (
        "The action opens the exact Observe → Dashboards (Perses) page. Confirm Project "
        "coo-observe-lab and Dashboard COO Observe Lab."
    ): "操作会打开精确的 Observe → Dashboards (Perses) 页面。确认 Project 为 coo-observe-lab，Dashboard 为 COO Observe Lab。",
    (
        "Keep Last 1 hour and 30s auto refresh. Availability SLI should show a percentage "
        "and Request rate should show a continuous series."
    ): "保持 Last 1 hour 和 30s 自动刷新。Availability SLI 应显示百分比，Request rate 应显示连续曲线。",
    (
        "Error rate by class should include both 2xx and 5xx, generated by the continuously "
        "running sample app."
    ): "Error rate by class 应同时包含 2xx 和 5xx；两类数据由持续运行的示例应用产生。",
    (
        "On a shared cluster, compare other Perses and AI users before and after installation. "
        "The installer creates only this lab's datasource and dashboard and does not modify "
        "foreign source CRs."
    ): "在共享集群上，比较安装前后其他 Perses 和 AI 使用者的状态。安装器只创建本实验的 datasource 和 dashboard，不修改其他工作负载拥有的源 CR。",
}


_WALKTHROUGH_TITLE_ZH = {
    "Start from the filtered lab alert": "从过滤后的实验告警开始",
    "Open the current active alert instance": "进入当前活动告警实例",
    "Verify labels and open Troubleshooting Panel": "核对标签并打开 Troubleshooting Panel",
    "Read the Korrel8r cross-signal graph": "阅读 Korrel8r 跨信号关联图",
    "Refocus on the lab Pod": "以实验 Pod 重新聚焦",
}

_WALKTHROUGH_BODY_ZH = {
    (
        "The action opens the coo-observe-lab alerts page with User, Firing, and "
        "CooObserveIntentionalErrors preselected. Confirm that only the lab alert remains, "
        "then select its name."
    ): "操作打开 coo-observe-lab 告警页面，并预选 User、Firing 和 CooObserveIntentionalErrors。确认列表只剩实验告警，然后选择其名称。",
    (
        "On Alerting rule details, scroll to Active alerts and select the row whose description "
        "says the isolated sample API generated at least one 5xx response in two minutes. "
        "The correlation entry point belongs to this alert instance, not the rule page."
    ): "在 Alerting rule details 页面滚动到 Active alerts，选择描述为 the isolated sample API generated at least one 5xx response in two minutes 的行。关联入口属于此告警实例，而不是规则页面。",
    (
        "On Alert details, confirm namespace=coo-observe-lab, service=coo-observe-api, and "
        "pod=coo-observe-api-…. Then select Troubleshooting Panel below the title."
    ): "在 Alert details 中确认 namespace=coo-observe-lab、service=coo-observe-api 和 pod=coo-observe-api-…，然后选择标题下方的 Troubleshooting Panel。",
    (
        "The panel starts at the Alert and relates it to a Pod, Metric, ReplicaSet, Deployment, "
        "Node, and Application (Log). Counts vary with the selected time range. Select the Pod "
        "node to open it in the main page."
    ): "面板以 Alert 为起点，将其关联到 Pod、Metric、ReplicaSet、Deployment、Node 和 Application (Log)。数量会随所选时间范围变化。选择 Pod 节点，在主页面打开它。",
    (
        "The main page should show Project: coo-observe-lab and the coo-observe-api Pod. Select "
        "Focus to rerun correlation from that Pod; use ⋮ beside a node category to open its "
        "query or results."
    ): "主页面应显示 Project: coo-observe-lab 和 coo-observe-api Pod。选择 Focus，以该 Pod 重新查询关联；使用节点类别旁的 ⋮ 打开其查询或结果。",
}


_FEATURE_TITLE_ZH = {
    "Multi-service flows and topology": "多服务流与拓扑",
    "PacketDrop · NetworkPolicy denial": "PacketDrop · NetworkPolicy 拒绝",
    "FlowRTT · TCP round-trip time": "FlowRTT · TCP 往返时延",
    "TLSTracking · External HTTPS": "TLSTracking · 外部 HTTPS",
    "DNSTracking · Success and NXDOMAIN": "DNSTracking · 成功与 NXDOMAIN",
    "UDNMapping · Secondary network": "UDNMapping · 二级网络",
    "FlowMetric · Service traffic bytes": "FlowMetric · 服务流量字节数",
}

_FEATURE_STATE_ZH = {"verified": "已验证"}

_FEATURE_PURPOSE_ZH = {
    "Continuously shows generator → frontend → backend, cluster DNS, external endpoints, and the lab namespace.": "持续展示 generator → frontend → backend、集群 DNS、外部端点以及实验 Namespace。",
    "On every cycle, the generator calls a Service isolated by a deny-ingress NetworkPolicy. eBPF records the drop state and reason.": "每轮中，发生器都会调用被 deny-ingress NetworkPolicy 隔离的 Service；eBPF 记录丢包状态和原因。",
    "Adds smoothed RTT fields and aggregate charts to TCP service-chain and external HTTPS flows.": "为 TCP 服务链和外部 HTTPS 流添加平滑 RTT 字段及聚合图表。",
    "The generator periodically calls www.redhat.com:443 so eBPF can identify TLS usage and version fields.": "发生器定期调用 www.redhat.com:443，使 eBPF 能识别 TLS 使用情况和版本字段。",
    "The generator continuously resolves cluster Services and intentionally missing names. Overview shows DNS names, NoError/NXDomain response codes, and latency.": "发生器持续解析集群 Service，并故意查询不存在的名称。Overview 显示 DNS 名称、NoError/NXDomain 响应码和延迟。",
    "The generator's 192.0.2.20 secondary interface calls the UDN server at 192.0.2.10 and exposes coo-observe-secondary in Network Name.": "发生器的 192.0.2.20 二级接口调用 192.0.2.10 的 UDN server，并在 Network Name 中显示 coo-observe-secondary。",
    "flowlogs-pipeline derives a low-cardinality Prometheus metric from flow records for the COO Network Lab dashboard.": "flowlogs-pipeline 从流记录生成低基数 Prometheus 指标，供 COO Network Lab 仪表盘使用。",
}

_FEATURE_STEP_ZH = {
    "Open Network Traffic and confirm Source / Namespace equals coo-observe-lab.": "打开 Network Traffic，确认 Source / Namespace equals coo-observe-lab。",
    "Select Traffic flows for object-level records. Select Topology, then choose the Namespace hierarchy.": "选择 Traffic flows 查看对象级记录；选择 Topology，再选择 Namespace 层级。",
    "Expect links between coo-observe-lab and openshift-dns, default, or external Unknown endpoints.": "应看到 coo-observe-lab 与 openshift-dns、default 或外部 Unknown 端点之间的连线。",
    "Open filtered Network Traffic. NetObserv does not encode the selected tab or card position in the URL, so the page opens at the top of Overview.": "打开过滤后的 Network Traffic。NetObserv 不会在 URL 中编码所选 Tab 或卡片位置，因此页面会在 Overview 顶部打开。",
    "Keep Overview selected and scroll to Top 5 packet dropped state stacked with total.": "保持选中 Overview，滚动到 Top 5 packet dropped state stacked with total。",
    "Expect recurring dropped-packet peaks. Quick filters → Packet drops narrows the result.": "应看到周期性的 dropped-packet 峰值；Quick filters → Packet drops 可缩小结果范围。",
    "Open filtered Network Traffic. The URL cannot select a tab or anchor the RTT card, so the page opens at the top of Overview.": "打开过滤后的 Network Traffic。URL 无法选择 Tab 或锚定 RTT 卡片，因此页面会在 Overview 顶部打开。",
    "Keep Overview selected and scroll to Top 5 average TCP smoothed Round Trip Time with overall.": "保持选中 Overview，滚动到 Top 5 average TCP smoothed Round Trip Time with overall。",
    "Expect millisecond series. Switch to Traffic flows and inspect Flow RTT for individual records; that tab choice is not stored in the URL.": "应看到毫秒级曲线。切换到 Traffic flows 并查看单条记录的 Flow RTT；该 Tab 选择不会保存在 URL 中。",
    "Open filtered Network Traffic and keep Overview selected. NetObserv does not encode the tab choice in the URL.": "打开过滤后的 Network Traffic 并保持选中 Overview。NetObserv 不会在 URL 中编码 Tab 选择。",
    "TLS usage and TLS per version are at the top of Overview.": "TLS usage 和 TLS per version 位于 Overview 顶部。",
    "Switch to Traffic flows and inspect external TCP/443 records in the TLS Version column; the tab choice is not stored in the link.": "切换到 Traffic flows，在 TLS Version 列查看外部 TCP/443 记录；Tab 选择不会保存在链接中。",
    "Open DNS Overview. The link preselects Destination / Namespace equals / coo-observe-lab; confirm that filter at the top.": "打开 DNS Overview。链接会预选 Destination / Namespace equals / coo-observe-lab；确认页面顶部的过滤条件。",
    "Scroll to Top 50 DNS name, Top 50 DNS response code, and DNS latency. Expect nonzero results and openshift-dns → coo-observe-lab latency.": "滚动到 Top 50 DNS name、Top 50 DNS response code 和 DNS latency。应有非零结果，并看到 openshift-dns → coo-observe-lab 延迟。",
    "DNS name, response-code, and latency fields are on the response direction. The destination filter keeps those series while isolating the lab. A Source Namespace filter can make the charts empty.": "DNS name、response-code 和 latency 字段位于响应方向。目标过滤条件会保留这些序列并隔离实验；Source Namespace 过滤条件可能使图表为空。",
    "For request-side flow records, open Lab DNS flow records and switch to Traffic flows. Generator logs uses a stable Pod regex to show success and NXDOMAIN JSON events.": "要查看请求方向的流记录，请打开 Lab DNS flow records 并切换到 Traffic flows。发生器日志使用稳定的 Pod 正则展示 success 和 NXDOMAIN JSON 事件。",
    "Open Traffic flows and inspect the Source and Destination Network Name columns.": "打开 Traffic flows，查看 Source 和 Destination 的 Network Name 列。",
    "Locate coo-network-generator and coo-network-udn-server.": "定位 coo-network-generator 和 coo-network-udn-server。",
    "Expect secondary network coo-observe-lab/coo-observe-secondary. Open the UDN CR to verify Layer2 with IPAM Disabled.": "应看到二级网络 coo-observe-lab/coo-observe-secondary。打开 UDN CR，核对 Layer2 和 IPAM Disabled。",
    "Open Query FlowMetric to reach Developer Monitoring → Metrics.": "打开 Query FlowMetric，进入 Developer Monitoring → Metrics。",
    "Confirm the PromQL is netobserv_coo_network_service_bytes_total.": "确认 PromQL 为 netobserv_coo_network_service_bytes_total。",
    "Use source_name, destination_name, and direction to distinguish lab services; select the last 30 minutes.": "使用 source_name、destination_name 和 direction 区分实验服务；选择最近 30 分钟。",
}


def get_ui(locale):
    """Return UI labels for ``locale`` as a fresh dictionary.

    The portal's contract intentionally treats only ``"zh"`` as the Chinese
    locale.  Any other value (including ``None`` and ``"en"``) receives the
    canonical English labels.
    """

    return deepcopy(_UI_ZH if locale == "zh" else _UI_EN)


def _localize_object_label(label):
    if not isinstance(label, str):
        return label
    if label in _OBJECT_LABEL_ZH:
        return _OBJECT_LABEL_ZH[label]
    # Resource kind/name and the URL are deliberately not translated.  Only
    # the human description in a parenthetical suffix is localized.
    start = label.rfind("(")
    if start >= 0 and label.endswith(")"):
        description = label[start + 1 : -1]
        translated = _OBJECT_PAREN_ZH.get(description)
        if translated:
            return label[:start].rstrip() + "（" + translated + "）"
    return label


def _localize_links(links):
    if not isinstance(links, list):
        return links
    for link in links:
        if isinstance(link, list) and link and isinstance(link[0], str):
            link[0] = _LINK_LABEL_ZH.get(link[0], link[0])
    return links


def localize_scenarios(locale, scenarios):
    """Deep-copy and localize the portal's scenario list.

    For English and unsupported locales this is an identity transformation
    over the copied data.  URLs, image paths, API paths, metric names,
    Kubernetes object names, and product names remain unchanged in every
    locale.
    """

    localized = deepcopy(scenarios)
    if locale != "zh" or not isinstance(localized, list):
        return localized

    for scenario in localized:
        if not isinstance(scenario, dict):
            continue
        scenario_id = scenario.get("id")
        title_suffix = _SCENARIO_SUFFIX_ZH.get(scenario_id)
        if title_suffix and isinstance(scenario.get("title"), str):
            prefix = scenario["title"].split(". ", 1)[0]
            scenario["title"] = f"{prefix}. {title_suffix}" if prefix.isdigit() else title_suffix
        if isinstance(scenario.get("status"), str):
            scenario["status"] = _STATUS_ZH.get(scenario["status"], scenario["status"])
        if isinstance(scenario.get("summary"), str):
            scenario["summary"] = _SUMMARY_ZH.get(scenario["summary"], scenario["summary"])

        objects = scenario.get("objects")
        if isinstance(objects, list):
            for obj in objects:
                if isinstance(obj, dict) and "label" in obj:
                    obj["label"] = _localize_object_label(obj["label"])

        # API strings intentionally remain byte-for-byte stable: their paths,
        # query examples, metric names, and integration identifiers are often
        # copied into troubleshooting commands.
        _localize_links(scenario.get("links"))

        if isinstance(scenario.get("steps"), list):
            scenario["steps"] = [
                _STEP_ZH.get(step, step) if isinstance(step, str) else step
                for step in scenario["steps"]
            ]

        walkthrough = scenario.get("walkthrough")
        if isinstance(walkthrough, list):
            for item in walkthrough:
                if not isinstance(item, dict):
                    continue
                if isinstance(item.get("title"), str):
                    item["title"] = _WALKTHROUGH_TITLE_ZH.get(item["title"], item["title"])
                if isinstance(item.get("body"), str):
                    item["body"] = _WALKTHROUGH_BODY_ZH.get(item["body"], item["body"])

        features = scenario.get("features")
        if isinstance(features, list):
            for feature in features:
                if not isinstance(feature, dict):
                    continue
                if isinstance(feature.get("title"), str):
                    feature["title"] = _FEATURE_TITLE_ZH.get(feature["title"], feature["title"])
                if isinstance(feature.get("state"), str):
                    feature["state"] = _FEATURE_STATE_ZH.get(feature["state"], feature["state"])
                if isinstance(feature.get("purpose"), str):
                    feature["purpose"] = _FEATURE_PURPOSE_ZH.get(feature["purpose"], feature["purpose"])
                if isinstance(feature.get("steps"), list):
                    feature["steps"] = [
                        _FEATURE_STEP_ZH.get(step, step) if isinstance(step, str) else step
                        for step in feature["steps"]
                    ]
                _localize_links(feature.get("links"))

    return localized


__all__ = ["get_ui", "localize_scenarios"]
