#!/usr/bin/env python
# AI-Author: Codex (OpenAI model not exposed by runtime)

import html
import json
import os
import ssl
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from localization import get_ui, localize_scenarios

PORT = int(os.getenv("PORT", "8080"))
CONSOLE_URL = os.getenv("CONSOLE_URL", "").rstrip("/")
APPS_DOMAIN = os.getenv("APPS_DOMAIN", "").strip().lstrip(".")
CLUSTER_LOG_FORWARDER_NAMESPACE = os.getenv(
    "CLUSTER_LOG_FORWARDER_NAMESPACE", ""
).strip()
CLUSTER_LOG_FORWARDER_NAME = os.getenv("CLUSTER_LOG_FORWARDER_NAME", "").strip()
LOKISTACK_NAMESPACE = os.getenv("LOKISTACK_NAMESPACE", "").strip()
LOKISTACK_NAME = os.getenv("LOKISTACK_NAME", "").strip()
TROUBLESHOOTING_PANEL_READY = (
    os.getenv("TROUBLESHOOTING_PANEL_READY", "false").strip().lower() == "true"
)
LOGGING_READY = all(
    (
        CLUSTER_LOG_FORWARDER_NAMESPACE,
        CLUSTER_LOG_FORWARDER_NAME,
        LOKISTACK_NAMESPACE,
        LOKISTACK_NAME,
    )
)
if not APPS_DOMAIN:
    console_host = urllib.parse.urlparse(CONSOLE_URL).hostname or ""
    console_prefix = "console-openshift-console."
    if console_host.startswith(console_prefix):
        APPS_DOMAIN = console_host[len(console_prefix):]
API_SERVER = "https://kubernetes.default.svc"
TOKEN_PATH = "/var/run/secrets/kubernetes.io/serviceaccount/token"
CA_PATH = "/var/run/secrets/kubernetes.io/serviceaccount/ca.crt"
ASSET_DIR = os.getenv("ASSET_DIR", "/opt/portal-assets")
PORTAL_LOCALE = os.getenv("PORTAL_LOCALE", "en").strip().lower()
if PORTAL_LOCALE not in {"en", "zh"}:
    raise ValueError("PORTAL_LOCALE must be 'en' or 'zh'")


def console_resource_path(api_version, kind, name, namespace=""):
    if "/" in api_version:
        group, version = api_version.split("/", 1)
    else:
        group, version = "core", api_version
    model = urllib.parse.quote(f"{group}~{version}~{kind}", safe="~")
    resource_name = urllib.parse.quote(name, safe="")
    if namespace:
        resource_namespace = urllib.parse.quote(namespace, safe="")
        return f"/k8s/ns/{resource_namespace}/{model}/{resource_name}"
    return f"/k8s/cluster/{model}/{resource_name}"


def object_link(label, api_version, kind, name, namespace=""):
    return {
        "label": label,
        "url": console_resource_path(api_version, kind, name, namespace),
    }


def route_url(route_name, namespace):
    if not APPS_DOMAIN:
        return "#"
    return f"https://{route_name}-{namespace}.{APPS_DOMAIN}"


SCENARIOS = [
    {
        "id": "logs",
        "title": "1. Logs · Structured events",
        "status": "ready" if LOGGING_READY else "prerequisite missing",
        "tone": "green" if LOGGING_READY else "orange",
        "summary": (
            "Deployment/coo-observe-traffic calls the sample API every five seconds. "
            "The application-only ClusterLogForwarder continuously collects its JSON "
            "stdout into the isolated LokiStack, while the Logging UIPlugin exposes "
            "search in OpenShift Console. trace_id and span_id connect indexed log "
            "events to their traces."
            if LOGGING_READY
            else
            "The Demo is producing pod stdout, but no ClusterLogForwarder and "
            "LokiStack were discovered. Aggregated search is intentionally disabled "
            "instead of being shown as ready. Install the complete logging phase or "
            "inspect the Pod logs fallback."
        ),
        "objects": [
            *([object_link(f"ClusterLogForwarder/{CLUSTER_LOG_FORWARDER_NAME} (application-only)", "observability.openshift.io/v1", "ClusterLogForwarder", CLUSTER_LOG_FORWARDER_NAME, CLUSTER_LOG_FORWARDER_NAMESPACE)] if CLUSTER_LOG_FORWARDER_NAME else []),
            *([object_link(f"LokiStack/{LOKISTACK_NAME}", "loki.grafana.com/v1", "LokiStack", LOKISTACK_NAME, LOKISTACK_NAMESPACE)] if LOKISTACK_NAME else []),
            *([object_link("UIPlugin/logging", "observability.openshift.io/v1alpha1", "UIPlugin", "logging")] if LOGGING_READY else []),
            *([object_link("Deployment/coo-observe-minio (Demo object store)", "apps/v1", "Deployment", "coo-observe-minio", "coo-observe-logging")] if LOKISTACK_NAME == "coo-observe-loki" else []),
            object_link("Deployment/coo-observe-api", "apps/v1", "Deployment", "coo-observe-api", "coo-observe-lab"),
            object_link("Deployment/coo-observe-traffic (continuous generator)", "apps/v1", "Deployment", "coo-observe-traffic", "coo-observe-lab"),
            object_link("ServiceAccount/coo-observe-log-reader", "v1", "ServiceAccount", "coo-observe-log-reader", "coo-observe-lab"),
        ],
        "apis": ["GET /api/logs/v1/application/loki/api/v1/query_range", "GET /api/v1/namespaces/coo-observe-lab/pods/log"],
        "links": (
            [
                ["Open aggregated Logs", "/monitoring/logs?namespace=coo-observe-lab&q=%7B%20kubernetes_namespace_name%3D%22coo-observe-lab%22%20%7D%20%7C%20json"],
                ["View Pods", "/k8s/ns/coo-observe-lab/core~v1~Pod"],
            ]
            if LOGGING_READY
            else [["View Pods (stdout fallback)", "/k8s/ns/coo-observe-lab/core~v1~Pod"]]
        ),
    },
    {
        "id": "metrics", "title": "2. Metrics · SLIs and alerts", "status": "ready", "tone": "green",
        "summary": "The generator creates traffic every five seconds while User Workload Monitoring scrapes low-cardinality metrics. Availability and latency SLIs are backed by recording rules and a deliberately firing, controlled-error alert.",
        "objects": [
            object_link("ServiceMonitor/coo-observe-api", "monitoring.coreos.com/v1", "ServiceMonitor", "coo-observe-api", "coo-observe-lab"),
            object_link("PrometheusRule/coo-observe-sli", "monitoring.coreos.com/v1", "PrometheusRule", "coo-observe-sli", "coo-observe-lab"),
            object_link("Deployment/coo-observe-traffic", "apps/v1", "Deployment", "coo-observe-traffic", "coo-observe-lab"),
        ],
        "apis": ["GET /api/v1/query (Thanos)", "GET /api/v1/rules (Thanos Ruler)", "GET /metrics (sample app)"],
        "links": [["Query metrics", "/dev-monitoring/ns/coo-observe-lab/metrics?query0=coo_observe_build_info%7Bnamespace%3D%22coo-observe-lab%22%7D"], ["View firing alert", "/dev-monitoring/ns/coo-observe-lab/alerts?rowFilter-alert-name=CooObserveIntentionalErrors&rowFilter-alert-state=firing&rowFilter-alert-source=user"]],
    },
    {
        "id": "traces", "title": "3. Traces · OTLP and sampling", "status": "ready", "tone": "green",
        "summary": "The generator creates requests every five seconds. A dedicated OpenTelemetry Collector receives traces and logs, retains errors, slow requests, and a 10% baseline with tail sampling, then writes continuously to Tempo through the tenant gateway. The action opens a 30-minute, 500-trace view so the default 20-result cap does not look like a data gap.",
        "objects": [
            object_link("Instrumentation/coo-observe-head-sampling", "opentelemetry.io/v1alpha1", "Instrumentation", "coo-observe-head-sampling", "coo-observe-lab"),
            object_link("Deployment/coo-observe-auto", "apps/v1", "Deployment", "coo-observe-auto", "coo-observe-lab"),
            object_link("Deployment/coo-observe-traffic (continuous generator)", "apps/v1", "Deployment", "coo-observe-traffic", "coo-observe-lab"),
            object_link("OpenTelemetryCollector/coo-observe", "opentelemetry.io/v1beta1", "OpenTelemetryCollector", "coo-observe", "coo-observe-lab"),
            object_link("TempoMonolithic/coo-observe", "tempo.grafana.com/v1alpha1", "TempoMonolithic", "coo-observe", "coo-observe-lab"),
            object_link("UIPlugin/distributed-tracing", "observability.openshift.io/v1alpha1", "UIPlugin", "distributed-tracing"),
            object_link("ClusterRole/coo-observe-tempo-writer", "rbac.authorization.k8s.io/v1", "ClusterRole", "coo-observe-tempo-writer"),
            object_link("ClusterRoleBinding/coo-observe-tempo-writer", "rbac.authorization.k8s.io/v1", "ClusterRoleBinding", "coo-observe-tempo-writer"),
        ],
        "apis": ["POST /v1/traces (OTLP/HTTP JSON)", "POST /v1/logs (OTLP/HTTP JSON)", "OTLP/gRPC → tenant gateway :4317", "GET /api/search?tags=... (Tempo)"],
        "links": [["Open OCP Observe Traces", "/observe/traces?start=30m&namespace=coo-observe-lab&name=coo-observe&tenant=coo-observe-lab&limit=500"], ["Open Jaeger UI", route_url("tempo-coo-observe-jaegerui", "coo-observe-lab")], ["View Collector", "/k8s/ns/coo-observe-lab/opentelemetry.io~v1beta1~OpenTelemetryCollector/coo-observe"]],
    },
    {
        "id": "correlate", "title": "4. Correlate · Korrel8r",
        "status": "ready" if TROUBLESHOOTING_PANEL_READY else "prerequisite missing",
        "tone": "green" if TROUBLESHOOTING_PANEL_READY else "orange",
        "summary": "The installer ensures a compatible COO Troubleshooting Panel source and waits for its Console plugin and Korrel8r backend. The Console plugin is launched from an active alert instance, not from a Deployment page. From the isolated sample Pod, Korrel8r can relate alerts, logs, metrics, events, and Kubernetes owners; live result counts vary with the selected time range." if TROUBLESHOOTING_PANEL_READY else "Troubleshooting Panel was not enabled by this installation. Re-run the full installer with shared changes enabled before using this scenario.",
        "objects": ([
            object_link("UIPlugin/troubleshooting-panel (installed or compatibly reused)", "observability.openshift.io/v1alpha1", "UIPlugin", "troubleshooting-panel"),
        ] if TROUBLESHOOTING_PANEL_READY else []) + [
            object_link("Deployment/coo-observe-api", "apps/v1", "Deployment", "coo-observe-api", "coo-observe-lab"),
            object_link("ServiceMonitor/coo-observe-api", "monitoring.coreos.com/v1", "ServiceMonitor", "coo-observe-api", "coo-observe-lab"),
            object_link("PrometheusRule/coo-observe-sli", "monitoring.coreos.com/v1", "PrometheusRule", "coo-observe-sli", "coo-observe-lab"),
        ],
        "apis": ["POST /api/v1alpha1/graphs/neighbours?rules=true", "Kubernetes API", "Thanos API", "Loki API"],
        "steps": [
            "After the action opens, confirm Project: coo-observe-lab and the single firing CooObserveIntentionalErrors alert.",
            "Select CooObserveIntentionalErrors, then select the active alert whose description says the isolated sample API generated a 5xx response.",
            "On Alert details, confirm namespace=coo-observe-lab, service=coo-observe-api, and pod=coo-observe-api-…, then open Troubleshooting Panel.",
            "Read the Alert → Pod → Metric / ReplicaSet / Deployment / Node / Application (Log) graph and select the Pod node.",
            "When the main page switches to the coo-observe-api Pod, select Focus in the panel to rerun the graph from that Pod. Use ⋮ beside a category to open its query or results.",
        ],
        "walkthrough": [
            {
                "title": "Start from the filtered lab alert",
                "body": "The action opens the coo-observe-lab alerts page with User, Firing, and CooObserveIntentionalErrors preselected. Confirm that only the lab alert remains, then select its name.",
                "image": "/assets/correlate-step-1-alert-list.webp",
            },
            {
                "title": "Open the current active alert instance",
                "body": "On Alerting rule details, scroll to Active alerts and select the row whose description says the isolated sample API generated at least one 5xx response in two minutes. The correlation entry point belongs to this alert instance, not the rule page.",
                "image": "/assets/correlate-step-2-active-alert.webp",
            },
            {
                "title": "Verify labels and open Troubleshooting Panel",
                "body": "On Alert details, confirm namespace=coo-observe-lab, service=coo-observe-api, and pod=coo-observe-api-…. Then select Troubleshooting Panel below the title.",
                "image": "/assets/correlate-step-3-alert-details.webp",
            },
            {
                "title": "Read the Korrel8r cross-signal graph",
                "body": "The panel starts at the Alert and relates it to a Pod, Metric, ReplicaSet, Deployment, Node, and Application (Log). Counts vary with the selected time range. Select the Pod node to open it in the main page.",
                "image": "/assets/correlate-step-4-graph.webp",
            },
            {
                "title": "Refocus on the lab Pod",
                "body": "The main page should show Project: coo-observe-lab and the coo-observe-api Pod. Select Focus to rerun correlation from that Pod; use ⋮ beside a node category to open its query or results.",
                "image": "/assets/correlate-step-5-pod-focus.webp",
            },
        ],
        "links": [["Start correlation from the filtered alert", "/dev-monitoring/ns/coo-observe-lab/alerts?rowFilter-alert-name=CooObserveIntentionalErrors&rowFilter-alert-state=firing&rowFilter-alert-source=user"], ["View Troubleshooting UIPlugin", "/k8s/cluster/observability.openshift.io~v1alpha1~UIPlugin/troubleshooting-panel"]],
    },
    {
        "id": "perses", "title": "5. Perses · Unified dashboards", "status": "ready", "tone": "green",
        "summary": "The official monitoring UIPlugin enables the COO-managed shared Perses service, while coo-observe-lab owns a separate datasource and dashboard for availability, request rate, and error rate. The installer does not modify source CRs owned by platform or AI workloads.",
        "objects": [
            object_link("UIPlugin/monitoring", "observability.openshift.io/v1alpha1", "UIPlugin", "monitoring"),
            object_link("Perses/perses (COO managed)", "perses.dev/v1alpha2", "Perses", "perses", "openshift-cluster-observability-operator"),
            object_link("PersesDatasource/coo-observe-thanos", "perses.dev/v1alpha2", "PersesDatasource", "coo-observe-thanos", "coo-observe-lab"),
            object_link("PersesDashboard/coo-observe-overview", "perses.dev/v1alpha2", "PersesDashboard", "coo-observe-overview", "coo-observe-lab"),
        ],
        "apis": ["GET /api/v1/projects/coo-observe-lab/dashboards/coo-observe-overview", "POST /proxy/projects/coo-observe-lab/datasources/coo-observe-thanos/*", "Thanos /api/v1/query_range"],
        "steps": [
            "The action opens the exact Observe → Dashboards (Perses) page. Confirm Project coo-observe-lab and Dashboard COO Observe Lab.",
            "Keep Last 1 hour and 30s auto refresh. Availability SLI should show a percentage and Request rate should show a continuous series.",
            "Error rate by class should include both 2xx and 5xx, generated by the continuously running sample app.",
            "On a shared cluster, compare other Perses and AI users before and after installation. The installer creates only this lab's datasource and dashboard and does not modify foreign source CRs.",
        ],
        "links": [["Open COO Observe Lab dashboard", "/monitoring/v2/dashboards/view?dashboard=coo-observe-overview&project=coo-observe-lab&start=1h&refresh=30s"], ["View Dashboard CR", "/k8s/ns/coo-observe-lab/perses.dev~v1alpha2~PersesDashboard/coo-observe-overview"], ["View Datasource CR", "/k8s/ns/coo-observe-lab/perses.dev~v1alpha2~PersesDatasource/coo-observe-thanos"], ["Query the dashboard PromQL", "/dev-monitoring/ns/coo-observe-lab/metrics?query0=coo_observe%3Ahttp_success_ratio_5m%7Bnamespace%3D%22coo-observe-lab%22%7D"]],
    },
    {
        "id": "network", "title": "6. Network · NetObserv", "status": "ready", "tone": "green",
        "summary": "Red Hat Network Observability runs eBPF agents with PacketDrop, DNSTracking, FlowRTT, PacketTranslation, UDNMapping, and TLSTracking enabled. A dedicated demo Loki stores flow records while several workloads continuously create service-chain, DNS, external HTTPS, denied, and secondary-network traffic.",
        "objects": [
            object_link("Subscription/netobserv-operator", "operators.coreos.com/v1alpha1", "Subscription", "netobserv-operator", "openshift-netobserv-operator"),
            object_link("FlowCollector/cluster", "flows.netobserv.io/v1beta2", "FlowCollector", "cluster"),
            object_link("FlowCollectorSlice/coo-observe-lab", "flows.netobserv.io/v1alpha1", "FlowCollectorSlice", "coo-observe-lab", "coo-observe-lab"),
            object_link("FlowMetric/coo-network-service-bytes", "flows.netobserv.io/v1alpha1", "FlowMetric", "coo-network-service-bytes", "netobserv"),
            object_link("UserDefinedNetwork/coo-observe-secondary", "k8s.ovn.org/v1", "UserDefinedNetwork", "coo-observe-secondary", "coo-observe-lab"),
            object_link("NetworkPolicy/coo-network-deny-ingress", "networking.k8s.io/v1", "NetworkPolicy", "coo-network-deny-ingress", "coo-observe-lab"),
            object_link("Deployment/coo-network-generator", "apps/v1", "Deployment", "coo-network-generator", "coo-observe-lab"),
            object_link("Deployment/coo-network-frontend", "apps/v1", "Deployment", "coo-network-frontend", "coo-observe-lab"),
            object_link("Deployment/coo-network-backend", "apps/v1", "Deployment", "coo-network-backend", "coo-observe-lab"),
            object_link("Deployment/coo-network-denied", "apps/v1", "Deployment", "coo-network-denied", "coo-observe-lab"),
            object_link("Deployment/coo-network-udn-server", "apps/v1", "Deployment", "coo-network-udn-server", "coo-observe-lab"),
            object_link("Service/coo-network-frontend", "v1", "Service", "coo-network-frontend", "coo-observe-lab"),
            object_link("Service/coo-network-backend", "v1", "Service", "coo-network-backend", "coo-observe-lab"),
            object_link("Service/coo-network-denied", "v1", "Service", "coo-network-denied", "coo-observe-lab"),
            object_link("Service/coo-network-udn-server", "v1", "Service", "coo-network-udn-server", "coo-observe-lab"),
        ],
        "apis": [
            "flows.netobserv.io/v1beta2 FlowCollector",
            "flows.netobserv.io/v1alpha1 FlowCollectorSlice / FlowMetric",
            "GET Loki flow records via Network Traffic plugin",
            "Prometheus netobserv_* and netobserv_coo_network_service_bytes_total",
            "DNS UDP/TCP 53 → openshift-dns",
            "HTTPS TCP/443 → www.redhat.com",
            "HTTP generator → frontend → backend",
            "HTTP secondary UDN 192.0.2.20 → 192.0.2.10",
        ],
        "features": [
            {
                "title": "Multi-service flows and topology", "state": "verified",
                "purpose": "Continuously shows generator → frontend → backend, cluster DNS, external endpoints, and the lab namespace.",
                "steps": ["Open Network Traffic and confirm Source / Namespace equals coo-observe-lab.", "Select Traffic flows for object-level records. Select Topology, then choose the Namespace hierarchy.", "Expect links between coo-observe-lab and openshift-dns, default, or external Unknown endpoints."],
                "image": "/assets/netobserv-topology.webp",
                "links": [["Open filtered Network Traffic", "/netflow-traffic?timeRange=300&limit=50&showDup=false&packetLoss=all&recordType=flowLog&dataSource=auto&match=all&filters=src_namespace%3Dcoo-observe-lab"]],
            },
            {
                "title": "PacketDrop · NetworkPolicy denial", "state": "verified",
                "purpose": "On every cycle, the generator calls a Service isolated by a deny-ingress NetworkPolicy. eBPF records the drop state and reason.",
                "steps": ["Open filtered Network Traffic. NetObserv does not encode the selected tab or card position in the URL, so the page opens at the top of Overview.", "Keep Overview selected and scroll to Top 5 packet dropped state stacked with total.", "Expect recurring dropped-packet peaks. Quick filters → Packet drops narrows the result."],
                "image": "/assets/netobserv-packet-drop.webp",
                "links": [["Open Network Traffic (scroll to drops)", "/netflow-traffic?timeRange=300&limit=50&showDup=false&packetLoss=all&recordType=flowLog&dataSource=auto&match=all&filters=src_namespace%3Dcoo-observe-lab"], ["View deny policy", "/k8s/ns/coo-observe-lab/networking.k8s.io~v1~NetworkPolicy/coo-network-deny-ingress"]],
            },
            {
                "title": "FlowRTT · TCP round-trip time", "state": "verified",
                "purpose": "Adds smoothed RTT fields and aggregate charts to TCP service-chain and external HTTPS flows.",
                "steps": ["Open filtered Network Traffic. The URL cannot select a tab or anchor the RTT card, so the page opens at the top of Overview.", "Keep Overview selected and scroll to Top 5 average TCP smoothed Round Trip Time with overall.", "Expect millisecond series. Switch to Traffic flows and inspect Flow RTT for individual records; that tab choice is not stored in the URL."],
                "image": "/assets/netobserv-rtt.webp",
                "links": [["Open Network Traffic (scroll to RTT)", "/netflow-traffic?timeRange=300&limit=50&showDup=false&packetLoss=all&recordType=flowLog&dataSource=auto&match=all&filters=src_namespace%3Dcoo-observe-lab"]],
            },
            {
                "title": "TLSTracking · External HTTPS", "state": "verified",
                "purpose": "The generator periodically calls www.redhat.com:443 so eBPF can identify TLS usage and version fields.",
                "steps": ["Open filtered Network Traffic and keep Overview selected. NetObserv does not encode the tab choice in the URL.", "TLS usage and TLS per version are at the top of Overview.", "Switch to Traffic flows and inspect external TCP/443 records in the TLS Version column; the tab choice is not stored in the link."],
                "image": "/assets/netobserv-tls.webp",
                "links": [["Open Network Traffic (TLS at top)", "/netflow-traffic?timeRange=300&limit=50&showDup=false&packetLoss=all&recordType=flowLog&dataSource=auto&match=all&filters=src_namespace%3Dcoo-observe-lab"]],
            },
            {
                "title": "DNSTracking · Success and NXDOMAIN", "state": "verified",
                "purpose": "The generator continuously resolves cluster Services and intentionally missing names. Overview shows DNS names, NoError/NXDomain response codes, and latency.",
                "steps": ["Open DNS Overview. The link preselects Destination / Namespace equals / coo-observe-lab; confirm that filter at the top.", "Scroll to Top 50 DNS name, Top 50 DNS response code, and DNS latency. Expect nonzero results and openshift-dns → coo-observe-lab latency.", "DNS name, response-code, and latency fields are on the response direction. The destination filter keeps those series while isolating the lab. A Source Namespace filter can make the charts empty.", "For request-side flow records, open Lab DNS flow records and switch to Traffic flows. Generator logs uses a stable Pod regex to show success and NXDOMAIN JSON events."],
                "image": "/assets/netobserv-dns-overview.webp",
                "links": [["Open DNS Overview (destination namespace)", "/netflow-traffic?timeRange=300&limit=50&showDup=false&packetLoss=all&recordType=flowLog&dataSource=auto&match=all&filters=dst_namespace%3Dcoo-observe-lab"], ["Open lab DNS flow records", "/netflow-traffic?timeRange=300&limit=50&showDup=false&packetLoss=all&recordType=flowLog&dataSource=auto&match=all&filters=src_namespace%3Dcoo-observe-lab"], ["View generator logs", "/monitoring/logs?namespace=coo-observe-lab&q=%7B%20kubernetes_namespace_name%3D%22coo-observe-lab%22%2C%20kubernetes_pod_name%3D~%22coo-network-generator.*%22%20%7D%20%7C%20json"]],
            },
            {
                "title": "UDNMapping · Secondary network", "state": "verified",
                "purpose": "The generator's 192.0.2.20 secondary interface calls the UDN server at 192.0.2.10 and exposes coo-observe-secondary in Network Name.",
                "steps": ["Open Traffic flows and inspect the Source and Destination Network Name columns.", "Locate coo-network-generator and coo-network-udn-server.", "Expect secondary network coo-observe-lab/coo-observe-secondary. Open the UDN CR to verify Layer2 with IPAM Disabled."],
                "image": "/assets/netobserv-multi-app-flows.webp",
                "links": [["Open UDN flow records", "/netflow-traffic?timeRange=300&limit=50&showDup=false&packetLoss=all&recordType=flowLog&dataSource=auto&match=all&filters=src_namespace%3Dcoo-observe-lab"], ["View UDN CR", "/k8s/ns/coo-observe-lab/k8s.ovn.org~v1~UserDefinedNetwork/coo-observe-secondary"]],
            },
            {
                "title": "FlowMetric · Service traffic bytes", "state": "verified",
                "purpose": "flowlogs-pipeline derives a low-cardinality Prometheus metric from flow records for the COO Network Lab dashboard.",
                "steps": ["Open Query FlowMetric to reach Developer Monitoring → Metrics.", "Confirm the PromQL is netobserv_coo_network_service_bytes_total.", "Use source_name, destination_name, and direction to distinguish lab services; select the last 30 minutes."],
                "image": "/assets/netobserv-flowmetric.webp",
                "links": [["Query FlowMetric", "/dev-monitoring/ns/netobserv/metrics?query0=netobserv_coo_network_service_bytes_total"], ["View FlowMetric CR", "/k8s/ns/netobserv/flows.netobserv.io~v1alpha1~FlowMetric/coo-network-service-bytes"]],
            },
        ],
        "links": [["Open Network Traffic", "/netflow-traffic?timeRange=300&limit=50&showDup=false&packetLoss=all&recordType=flowLog&dataSource=auto&match=all&filters=src_namespace%3Dcoo-observe-lab"], ["View FlowCollector", "/k8s/cluster/flows.netobserv.io~v1beta2~FlowCollector/cluster"], ["View demo Pods", "/k8s/ns/coo-observe-lab/core~v1~Pod"]],
    },
    {
        "id": "power", "title": "7. Power · Kepler prerequisite", "status": "not-applicable", "tone": "gray",
        "summary": "Power Monitoring is intentionally not installed when the target nodes are virtual machines, where the supported Kepler scenario cannot produce valid hardware energy telemetry. This card records the prerequisite boundary and migration condition.",
        "objects": [{"label": "No objects created (Power Monitoring prerequisite not met)"}], "apis": ["Node/host inventory", "PackageManifest/power-monitoring-operator"],
        "links": [["View Nodes", "/k8s/cluster/nodes"]],
    },
    {
        "id": "gpu", "title": "8. GPU · Prerequisite only", "status": "not-applicable", "tone": "gray",
        "summary": "The target has no GPU, so GPU Operator is intentionally excluded. This card records the hardware and Operator prerequisites without fabricating GPU telemetry.",
        "objects": [{"label": "No objects created (no GPU; GPU Operator excluded)"}], "apis": ["Node allocatable resources", "ClusterPolicy API presence check"],
        "links": [["View Nodes", "/k8s/cluster/nodes"]],
    },
]

SCENARIOS = localize_scenarios(PORTAL_LOCALE, SCENARIOS)
UI = get_ui(PORTAL_LOCALE)


def api_get(path):
    with open(TOKEN_PATH, encoding="utf-8") as token_file:
        token = token_file.read().strip()
    request = urllib.request.Request(API_SERVER + path, headers={"Authorization": "Bearer " + token})
    context = ssl.create_default_context(cafile=CA_PATH)
    with urllib.request.urlopen(request, context=context, timeout=5) as response:
        return json.loads(response.read())


def live_objects():
    selector = urllib.parse.quote("wzh.openshift.io/owner=coo-observe-project", safe="")
    calls = {
        "pods": (f"/api/v1/namespaces/coo-observe-lab/pods?labelSelector={selector}", "v1", "Pod"),
        "services": (f"/api/v1/namespaces/coo-observe-lab/services?labelSelector={selector}", "v1", "Service"),
        "deployments": (f"/apis/apps/v1/namespaces/coo-observe-lab/deployments?labelSelector={selector}", "apps/v1", "Deployment"),
        "routes": ("/apis/route.openshift.io/v1/namespaces/coo-observe-lab/routes", "route.openshift.io/v1", "Route"),
        "serviceMonitors": ("/apis/monitoring.coreos.com/v1/namespaces/coo-observe-lab/servicemonitors", "monitoring.coreos.com/v1", "ServiceMonitor"),
        "prometheusRules": ("/apis/monitoring.coreos.com/v1/namespaces/coo-observe-lab/prometheusrules", "monitoring.coreos.com/v1", "PrometheusRule"),
        "otelCollectors": ("/apis/opentelemetry.io/v1beta1/namespaces/coo-observe-lab/opentelemetrycollectors", "opentelemetry.io/v1beta1", "OpenTelemetryCollector"),
        "tempo": ("/apis/tempo.grafana.com/v1alpha1/namespaces/coo-observe-lab/tempomonolithics", "tempo.grafana.com/v1alpha1", "TempoMonolithic"),
        "instrumentation": ("/apis/opentelemetry.io/v1alpha1/namespaces/coo-observe-lab/instrumentations", "opentelemetry.io/v1alpha1", "Instrumentation"),
        "persesDashboards": ("/apis/perses.dev/v1alpha2/namespaces/coo-observe-lab/persesdashboards", "perses.dev/v1alpha2", "PersesDashboard"),
        "flowCollectorSlices": ("/apis/flows.netobserv.io/v1alpha1/namespaces/coo-observe-lab/flowcollectorslices", "flows.netobserv.io/v1alpha1", "FlowCollectorSlice"),
    }
    result = {}
    for key, (path, api_version, kind) in calls.items():
        try:
            data = api_get(path)
            result[key] = [
                {
                    "name": item["metadata"]["name"],
                    "kind": kind,
                    "apiVersion": api_version,
                    "namespace": item["metadata"].get("namespace", ""),
                    "consolePath": console_resource_path(
                        api_version,
                        kind,
                        item["metadata"]["name"],
                        item["metadata"].get("namespace", ""),
                    ),
                }
                for item in data.get("items", [])
            ]
        except Exception as exc:
            result[key] = {"error": type(exc).__name__}
    return result


def render_html(user):
    scenario_json = json.dumps(SCENARIOS, ensure_ascii=False).replace("</", "<\\/")
    console_json = json.dumps(CONSOLE_URL)
    ui_json = json.dumps(UI, ensure_ascii=False).replace("</", "<\\/")
    user_text = html.escape(user or "authenticated-user")
    return f'''<!doctype html>
<html lang="{UI['html_lang']}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>{UI['title']}</title>
<style>
:root{{--bg:#06111e;--rail:#091827;--surface:#0b1b2c;--surface-2:#0e2338;--line:#254158;--line-strong:#346488;--text:#edf5fb;--muted:#9eb2c3;--blue:#61b4ff;--cyan:#5ee0ce;--green:#49d17d;--amber:#f3b63f;--gray:#8a9aab;--sidebar-width:292px}}
*{{box-sizing:border-box}} html{{background:var(--bg)}} body{{margin:0;background:var(--bg);color:var(--text);font:15px/1.55 system-ui,-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}}
button,a{{font:inherit}} button:focus-visible,a:focus-visible{{outline:2px solid var(--cyan);outline-offset:2px}}
.app-shell{{min-height:100vh;display:grid;grid-template-columns:var(--sidebar-width) 8px minmax(0,1fr)}}
.sidebar{{position:sticky;top:0;height:100vh;display:flex;flex-direction:column;background:var(--rail);overflow-x:hidden;overflow-y:auto;scrollbar-width:none}}
.sidebar::-webkit-scrollbar{{display:none;width:0;height:0}}
.layout-splitter{{position:sticky;top:0;height:100vh;z-index:5;cursor:col-resize;touch-action:none;background:transparent;outline:none}}
.layout-splitter::before{{content:"";position:absolute;inset:0 auto 0 3px;width:1px;background:var(--line);transition:background .15s,width .15s}}
.layout-splitter:hover::before,.layout-splitter.dragging::before,.layout-splitter:focus-visible::before{{left:3px;width:2px;background:var(--cyan)}}
body.resizing{{cursor:col-resize;user-select:none}}
.brand{{padding:24px 20px 18px;border-bottom:1px solid var(--line)}} .brand-title{{font-size:20px;font-weight:750;letter-spacing:-.02em}} .brand-subtitle{{color:var(--muted);font-size:13px;margin-top:2px}}
.nav-label{{padding:16px 20px 8px;color:var(--muted);font-size:12px;text-transform:uppercase;letter-spacing:.1em}}
.scenario-nav{{display:grid}} .scenario-tab{{width:100%;border:0;border-left:3px solid transparent;border-bottom:1px solid #162e42;background:transparent;color:inherit;text-align:left;padding:14px 18px;cursor:pointer}}
.scenario-tab:hover{{background:#0d2235}} .scenario-tab.active{{background:#0d2b46;border-left-color:#4d8dff}} .scenario-tab-top{{display:flex;gap:10px;align-items:center}}
.scenario-number{{display:grid;place-items:center;flex:0 0 24px;height:24px;border-radius:50%;background:#2a4055;color:#dbe9f5;font-size:12px;font-weight:750}} .scenario-tab.active .scenario-number{{background:#467ff0;color:white}}
.scenario-name{{font-weight:700;min-width:0;flex:1}} .scenario-note{{margin:7px 0 0 34px;color:#93a9bc;font-size:12px;line-height:1.55;display:block;white-space:normal;overflow:visible;overflow-wrap:anywhere}}
.badge{{font-size:11px;border-radius:999px;padding:3px 8px;white-space:nowrap}} .green{{color:#b8ffd0;background:#123d29}} .amber{{color:#ffe5a8;background:#4a3511}} .gray{{color:#d2d8df;background:#2a3440}}
.rail-note{{margin-top:auto;padding:16px 20px;color:#8298aa;font-size:12px;border-top:1px solid var(--line)}}
.main-shell{{min-width:0}} .topbar{{display:flex;align-items:center;justify-content:space-between;gap:20px;padding:14px 28px 10px}} .subtitle{{color:var(--muted);max-width:960px;font-size:13px}} .user{{border:1px solid var(--line-strong);background:#081523;padding:9px 13px;border-radius:8px;white-space:nowrap}}
.topology{{margin:0 28px 18px;border:1px solid var(--line);background:#091827;padding:12px 14px;overflow:auto}} .flow{{display:flex;align-items:center;min-width:920px;gap:7px}} .node{{padding:8px 11px;border:1px solid #315574;border-radius:7px;text-align:center;min-width:112px;font-size:12px}} .arrow{{color:var(--cyan);font-size:17px}}
.scenario-page{{margin:0 28px;background:var(--surface);border:1px solid var(--line);padding:26px 28px 30px}} .page-head{{display:flex;align-items:flex-start;justify-content:space-between;gap:20px;padding-bottom:20px;border-bottom:1px solid var(--line)}} .eyebrow{{color:#88a1b5;text-transform:uppercase;letter-spacing:.12em;font-size:11px;margin-bottom:5px}} h2{{font-size:31px;line-height:1.15;margin:0;letter-spacing:-.025em}} .summary{{max-width:1050px;color:#c6d5e3;margin:11px 0 0}}
.facts{{display:flex;gap:20px;flex-wrap:wrap;margin-top:14px;color:#9fb5c8;font-size:13px}} .fact strong{{color:#e4eef6}}
.section{{padding:22px 0;border-bottom:1px solid var(--line)}} .section:last-child{{border-bottom:0;padding-bottom:0}} .section-title{{font-size:17px;margin:0 0 14px}} .section-kicker{{color:var(--blue);font-size:12px;text-transform:uppercase;letter-spacing:.09em;margin-bottom:4px}}
.journey{{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:22px}} .step{{position:relative;padding-top:42px;color:#c5d4df}} .step::before{{content:attr(data-step);position:absolute;top:0;left:0;display:grid;place-items:center;width:28px;height:28px;border:1px solid #5799ff;border-radius:50%;background:#183e70;color:white;font-weight:750}} .step::after{{content:"";position:absolute;top:14px;left:36px;right:-14px;border-top:1px solid #42688b}} .step:last-child::after{{display:none}} .step strong{{display:block;color:#edf5fb;margin-bottom:5px}}
.visual-journey{{display:grid;gap:18px}} .visual-step{{display:grid;grid-template-columns:minmax(260px,.78fr) minmax(420px,1.22fr);gap:22px;align-items:start;border:1px solid var(--line);background:#091827;padding:18px}} .visual-step-copy{{display:grid;grid-template-columns:34px minmax(0,1fr);gap:13px;color:#c5d4df}} .visual-step-number{{display:grid;place-items:center;width:32px;height:32px;border:1px solid #5799ff;border-radius:50%;background:#183e70;color:white;font-weight:750}} .visual-step h4{{font-size:17px;line-height:1.35;margin:2px 0 8px;color:#edf5fb}} .visual-step p{{margin:0;line-height:1.7}} .visual-step-shot{{display:block;border:1px solid #36546b;background:#06101c;text-decoration:none}} .visual-step-shot img{{display:block;width:100%;height:auto}} .visual-step-shot span{{display:block;padding:7px 9px;color:#9fc3dc;font-size:11px}}
.data-grid{{display:grid;grid-template-columns:1fr;gap:24px;align-items:start}} .data-block{{min-width:0}} .data-block h3{{font-size:16px;margin:0 0 10px}} .table-wrap{{overflow:auto;border:1px solid var(--line)}} table{{width:100%;border-collapse:collapse;min-width:560px}} th{{background:#122b41;color:#a8bed0;text-align:left;font-size:11px;text-transform:uppercase;letter-spacing:.07em}} th,td{{padding:10px 12px;border-bottom:1px solid var(--line);vertical-align:top}} tbody tr:last-child td{{border-bottom:0}} td{{color:#c8d7e2}} code{{color:#b9e4ff;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12px;overflow-wrap:anywhere}} .scope{{color:#8fa7bb;font-size:12px}} .table-link{{color:#82c5ff;text-decoration:none;white-space:nowrap}} .table-link:hover{{text-decoration:underline}}
.actions{{display:flex;gap:10px;flex-wrap:wrap}} .action{{display:inline-flex;align-items:center;color:#b8e2ff;text-decoration:none;border:1px solid #3975a4;background:#0e2940;padding:10px 13px;border-radius:7px}} .action:hover{{background:#123955}}
.feature-list{{display:grid;gap:18px}} .feature-card{{display:grid;grid-template-columns:minmax(0,1fr) minmax(260px,36%);gap:22px;border:1px solid var(--line);background:#091827;padding:18px}} .feature-card h4{{font-size:17px;margin:0}} .feature-state{{display:inline-block;margin-left:8px;color:#b8ffd0;background:#123d29;border-radius:999px;padding:2px 8px;font-size:11px;vertical-align:2px}} .feature-purpose{{color:#c6d5e3;margin:8px 0 10px}} .feature-steps{{margin:0 0 14px;padding-left:20px;color:#b8cbd9}} .feature-steps li{{margin:6px 0}} .feature-shot{{display:block;align-self:start;border:1px solid #36546b;background:#06101c;text-decoration:none}} .feature-shot img{{display:block;width:100%;height:auto}} .feature-shot span{{display:block;padding:7px 9px;color:#9fc3dc;font-size:11px}} .feature-actions{{display:flex;gap:8px;flex-wrap:wrap}} .feature-actions .action{{padding:7px 10px;font-size:12px}}
.inventory{{margin:18px 28px 0}} .inventory-head{{display:flex;align-items:center;justify-content:space-between;gap:15px;margin-bottom:10px}} .inventory-head h2{{font-size:18px}} button{{background:#163a59;color:white;border:1px solid #3270a5;border-radius:7px;padding:8px 12px;cursor:pointer}} button:hover{{background:#1c4b71}}
#live{{background:#06101c;border:1px solid var(--line);padding:14px;color:#b9d4e8;max-height:420px;overflow:auto}} .live-group{{margin:0 0 14px}} .live-group h3{{margin-top:0}} .live-group ul{{display:flex;flex-wrap:wrap;gap:7px;list-style:none;padding:0}} .live-error{{color:#ffb5b5}} .object-link{{display:inline-block;color:#a9ddff;text-decoration:none;border:1px solid #2d628e;padding:5px 8px;border-radius:6px;background:#102b43}}
footer{{color:var(--muted);margin:24px 28px 18px;font-size:12px}}
@media(max-width:1180px){{:root{{--sidebar-width:270px}}.data-grid{{grid-template-columns:1fr}}.journey{{grid-template-columns:repeat(2,minmax(0,1fr))}}.step:nth-child(2)::after{{display:none}}.visual-step{{grid-template-columns:1fr}}.visual-step-shot,.feature-shot{{max-width:720px}}.feature-card{{grid-template-columns:1fr}}}}
@media(max-width:760px){{.app-shell{{display:block}}.layout-splitter{{display:none}}.sidebar{{position:static;height:auto;overflow:visible;border-bottom:1px solid var(--line)}}.brand{{padding:17px 16px 13px}}.nav-label,.rail-note{{display:none}}.scenario-nav{{display:flex;overflow:auto;align-items:stretch}}.scenario-tab{{min-width:280px;border-left:0;border-bottom:3px solid transparent;padding:12px}}.scenario-tab.active{{border-left:0;border-bottom-color:#4d8dff}}.scenario-note{{display:block;margin-left:34px}}.topbar{{display:block;padding:14px 16px 12px}}.user{{display:inline-block;margin-top:10px}}.topology{{margin:0 16px 14px}}.scenario-page{{margin:0 16px;padding:20px 17px}}h2{{font-size:26px}}.page-head{{display:block}}.page-head .badge{{display:inline-block;margin-top:12px}}.journey{{grid-template-columns:1fr}}.step::after{{display:none}}.data-grid{{gap:22px}}.inventory{{margin:16px}}footer{{margin:20px 16px}}}}
</style></head><body><div class="app-shell">
<aside class="sidebar"><div class="brand"><div class="brand-title">{UI['brand_title']}</div><div class="brand-subtitle">{UI['brand_subtitle']}</div></div><div class="nav-label">{UI['use_cases']}</div><nav id="scenario-nav" class="scenario-nav" aria-label="{UI['nav_aria']}"></nav><div class="rail-note">{UI['isolated_lab']}<br><b>coo-observe-lab</b><br><br>AI-Author: Codex</div></aside>
<div id="layout-splitter" class="layout-splitter" role="separator" aria-label="{UI['resize_aria']}" aria-orientation="vertical" aria-valuemin="220" aria-valuemax="480" aria-valuenow="292" tabindex="0" title="{UI['resize_title']}"></div>
<div class="main-shell"><header class="topbar"><div class="subtitle">{UI['isolated_namespaces']} <b>coo-observe-lab</b> / <b>coo-observe-portal</b>. {UI['conflict_preflight']}</div><div class="user">{UI['sso']} · {user_text}</div></header>
<section class="topology" aria-label="{UI['topology_aria']}"><div class="flow"><div class="node">htpasswd admin</div><div class="arrow">→</div><div class="node">OpenShift OAuth</div><div class="arrow">→</div><div class="node">{UI['scenario_portal']}</div><div class="arrow">→</div><div class="node">{UI['sample_api']}</div><div class="arrow">→</div><div class="node">OTel Collector</div><div class="arrow">→</div><div class="node">Tempo</div><div class="arrow">→</div><div class="node">UWM / Thanos<br>Loki / Korrel8r<br>NetObserv</div></div></section>
<main id="scenario-page" class="scenario-page"></main>
<section class="inventory"><div class="inventory-head"><h2>{UI['live_inventory']}</h2><button onclick="loadLive()">{UI['refresh_live']}</button></div><div id="live">{UI['refresh_prompt']}</div></section>
<footer>{UI['footer']}</footer></div>
</div><script>
const scenarios={scenario_json}; const consoleBase={console_json}; const ui={ui_json};
function absoluteURL(url){{return url.startsWith('http')?url:consoleBase+url}}
function scopeFor(object){{if(!object.url)return ui.not_created;const namespaced=object.url.split('/k8s/ns/')[1];return namespaced?decodeURIComponent(namespaced.split('/')[0]):ui.cluster_scoped}}
function navItem(s,index){{const shortTitle=s.title.split('. ').slice(1).join('. ');return `<button class="scenario-tab" type="button" data-id="${{s.id}}"><span class="scenario-tab-top"><span class="scenario-number">${{index+1}}</span><span class="scenario-name">${{shortTitle}}</span><span class="badge ${{s.tone}}">${{s.status}}</span></span><span class="scenario-note">${{s.summary}}</span></button>`}}
function formatUi(key,values){{return Object.entries(values).reduce((text,[name,value])=>text.replace(`{{${{name}}}}`,value),ui[key])}}
function journey(s){{if(!s.steps)return '';if(s.walkthrough)return `<section class="section"><div class="section-kicker">${{ui.console_journey}}</div><h3 class="section-title">${{formatUi('guided_with_screenshots',{{count:s.walkthrough.length}})}}</h3><div class="visual-journey">${{s.walkthrough.map((step,index)=>`<article class="visual-step"><div class="visual-step-copy"><span class="visual-step-number">${{index+1}}</span><div><h4>${{step.title}}</h4><p>${{step.body}}</p></div></div><a class="visual-step-shot" target="_blank" rel="noopener" href="${{step.image}}"><img loading="lazy" src="${{step.image}}" alt="${{step.title}}"><span>${{formatUi('open_step_screenshot',{{number:index+1}})}}</span></a></article>`).join('')}}</div></section>`;return `<section class="section"><div class="section-kicker">${{ui.console_journey}}</div><h3 class="section-title">${{formatUi('guided_workflow',{{count:s.steps.length}})}}</h3><div class="journey">${{s.steps.map((step,index)=>`<div class="step" data-step="${{index+1}}"><strong>${{formatUi('step',{{number:index+1}})}}</strong>${{step}}</div>`).join('')}}</div></section>`}}
function featureGuide(s){{if(!s.features)return '';return `<section class="section"><div class="section-kicker">${{ui.feature_lab_guide}}</div><h3 class="section-title">${{formatUi('network_feature_labs',{{count:s.features.length}})}}</h3><p class="feature-purpose"><b>${{ui.deep_link_boundary}}</b> ${{ui.deep_link_note}}</p><div class="feature-list">${{s.features.map(feature=>{{const actions=feature.links.map(([label,url])=>`<a class="action" target="_blank" rel="noopener" href="${{absoluteURL(url)}}">${{label}} ↗</a>`).join('');return `<article class="feature-card"><div><h4>${{feature.title}}<span class="feature-state">${{feature.state}}</span></h4><p class="feature-purpose">${{feature.purpose}}</p><ol class="feature-steps">${{feature.steps.map(step=>`<li>${{step}}</li>`).join('')}}</ol><div class="feature-actions">${{actions}}</div></div><a class="feature-shot" target="_blank" rel="noopener" href="${{feature.image}}"><img loading="lazy" src="${{feature.image}}" alt="${{feature.title}}"><span>${{ui.open_live_screenshot}}</span></a></article>`}}).join('')}}</div></section>`}}
function objectRows(s){{return s.objects.map(object=>`<tr><td>${{object.label}}</td><td class="scope">${{scopeFor(object)}}</td><td>${{object.url?`<a class="table-link" target="_blank" rel="noopener" href="${{absoluteURL(object.url)}}">${{ui.view_in_ocp}}</a>`:'—'}}</td></tr>`).join('')}}
function apiRows(s){{return s.apis.map(api=>`<tr><td><code>${{api}}</code></td><td class="scope">${{api.startsWith('GET')?ui.read:api.startsWith('POST')?ui.write_query:ui.platform_integration}}</td></tr>`).join('')}}
function renderScenario(id){{const s=scenarios.find(item=>item.id===id)||scenarios[0];document.querySelectorAll('.scenario-tab').forEach(tab=>{{const active=tab.dataset.id===s.id;tab.classList.toggle('active',active);if(active)tab.setAttribute('aria-current','page');else tab.removeAttribute('aria-current')}});const links=s.links.map(([label,url])=>`<a class="action" target="_blank" rel="noopener" href="${{absoluteURL(url)}}">${{label}} ↗</a>`).join('');document.getElementById('scenario-page').innerHTML=`<div class="page-head"><div><div class="eyebrow">${{ui.use_case}} · ${{s.id}}</div><h2>${{s.title}}</h2><p class="summary">${{s.summary}}</p><div class="facts"><span class="fact"><strong>${{s.objects.length}}</strong> ${{ui.objects}}</span><span class="fact"><strong>${{s.apis.length}}</strong> ${{ui.backend_apis}}</span><span class="fact"><strong>${{s.links.length}}</strong> ${{ui.ocp_actions}}</span></div></div><span class="badge ${{s.tone}}">${{s.status}}</span></div>${{journey(s)}}${{featureGuide(s)}}<section class="section"><div class="section-kicker">${{ui.implementation_map}}</div><h3 class="section-title">${{ui.objects_integrations}}</h3><div class="data-grid"><div class="data-block"><h3>${{ui.objects}} · ${{s.objects.length}}</h3><div class="table-wrap"><table><thead><tr><th>${{ui.objects}}</th><th>${{ui.scope}}</th><th>${{ui.openshift_console}}</th></tr></thead><tbody>${{objectRows(s)}}</tbody></table></div></div><div class="data-block"><h3>${{ui.backend_apis}} · ${{s.apis.length}}</h3><div class="table-wrap"><table><thead><tr><th>${{ui.endpoint_integration}}</th><th>${{ui.role}}</th></tr></thead><tbody>${{apiRows(s)}}</tbody></table></div></div></div></section><section class="section"><div class="section-kicker">${{ui.openshift_actions}}</div><h3 class="section-title">${{ui.open_live_evidence}}</h3><div class="actions">${{links}}</div></section>`}}
const sidebarStorageKey='coo-observe-sidebar-width';const splitter=document.getElementById('layout-splitter');const root=document.documentElement;let splitterDragging=false;
function sidebarBounds(){{const min=220;const max=Math.max(min,Math.min(480,window.innerWidth-520));return {{min,max}}}}
function applySidebarWidth(value,persist=false){{if(window.innerWidth<=760)return;const bounds=sidebarBounds();const width=Math.round(Math.min(bounds.max,Math.max(bounds.min,Number(value)||bounds.min)));root.style.setProperty('--sidebar-width',`${{width}}px`);splitter.setAttribute('aria-valuemin',bounds.min);splitter.setAttribute('aria-valuemax',bounds.max);splitter.setAttribute('aria-valuenow',width);if(persist)try{{localStorage.setItem(sidebarStorageKey,String(width))}}catch(_error){{}}}}
function defaultSidebarWidth(){{return window.innerWidth<=1050?270:292}}
try{{const saved=Number(localStorage.getItem(sidebarStorageKey));applySidebarWidth(Number.isFinite(saved)&&saved>0?saved:defaultSidebarWidth())}}catch(_error){{applySidebarWidth(defaultSidebarWidth())}}
splitter.addEventListener('pointerdown',event=>{{if(event.button!==0||window.innerWidth<=760)return;splitterDragging=true;splitter.classList.add('dragging');document.body.classList.add('resizing');event.preventDefault()}});
window.addEventListener('pointermove',event=>{{if(splitterDragging)applySidebarWidth(event.clientX)}});
function finishSidebarResize(event){{if(!splitterDragging)return;splitterDragging=false;splitter.classList.remove('dragging');document.body.classList.remove('resizing');const current=Number(splitter.getAttribute('aria-valuenow'))||defaultSidebarWidth();applySidebarWidth(event.type==='pointerup'?event.clientX:current,true)}}
window.addEventListener('pointerup',finishSidebarResize);window.addEventListener('pointercancel',finishSidebarResize);
splitter.addEventListener('dblclick',()=>{{try{{localStorage.removeItem(sidebarStorageKey)}}catch(_error){{}}applySidebarWidth(defaultSidebarWidth())}});
splitter.addEventListener('keydown',event=>{{const current=Number(splitter.getAttribute('aria-valuenow'))||defaultSidebarWidth();const bounds=sidebarBounds();let next=null;if(event.key==='ArrowLeft')next=current-12;if(event.key==='ArrowRight')next=current+12;if(event.key==='Home')next=bounds.min;if(event.key==='End')next=bounds.max;if(next===null)return;event.preventDefault();applySidebarWidth(next,true)}});
window.addEventListener('resize',()=>{{if(window.innerWidth>760)applySidebarWidth(Number(splitter.getAttribute('aria-valuenow'))||defaultSidebarWidth())}});
document.getElementById('scenario-nav').innerHTML=scenarios.map(navItem).join('');
document.getElementById('scenario-nav').addEventListener('click',event=>{{const tab=event.target.closest('.scenario-tab');if(!tab)return;location.hash=tab.dataset.id}});
function selectedId(){{const candidate=location.hash.slice(1);return scenarios.some(s=>s.id===candidate)?candidate:'correlate'}}
window.addEventListener('hashchange',()=>renderScenario(selectedId()));renderScenario(selectedId());
function liveInventory(data){{return Object.entries(data).map(([group,items])=>{{if(!Array.isArray(items))return `<section class="live-group"><h3>${{group}}</h3><div class="live-error">${{ui.query_failed}} ${{items.error}}</div></section>`;const rows=items.length?items.map(x=>`<li><a class="object-link" target="_blank" rel="noopener" href="${{absoluteURL(x.consolePath)}}">${{x.kind}}/${{x.name}} ↗</a></li>`).join(''):`<li>${{ui.no_objects}}</li>`;return `<section class="live-group"><h3>${{group}} · ${{items.length}}</h3><ul>${{rows}}</ul></section>`}}).join('')}}
async function loadLive(){{const el=document.getElementById('live');el.textContent=ui.loading;try{{const r=await fetch('/api/objects');if(!r.ok)throw new Error(`HTTP ${{r.status}}`);el.innerHTML=liveInventory(await r.json())}}catch(e){{el.textContent=ui.error+' '+e}}}}
</script></body></html>'''


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_args):
        return

    def reply(self, status, content_type, body):
        encoded = body if isinstance(body, bytes) else body.encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(encoded)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Security-Policy", "default-src 'self'; style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline'; frame-ancestors 'none'")
        self.end_headers()
        self.wfile.write(encoded)

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path == "/healthz":
            self.reply(200, "application/json", '{"status":"ok"}')
        elif path == "/favicon.ico":
            self.reply(204, "image/x-icon", b"")
        elif path.startswith("/assets/"):
            filename = os.path.basename(urllib.parse.unquote(path))
            asset_path = os.path.join(ASSET_DIR, filename)
            if not filename.endswith(".webp") or not os.path.isfile(asset_path):
                self.reply(404, "application/json", '{"error":"asset not found"}')
            else:
                with open(asset_path, "rb") as asset_file:
                    self.reply(200, "image/webp", asset_file.read())
        elif path == "/api/objects":
            self.reply(200, "application/json", json.dumps(live_objects(), ensure_ascii=False))
        elif path == "/":
            user = self.headers.get("X-Forwarded-User", "")
            self.reply(200, "text/html; charset=utf-8", render_html(user))
        else:
            self.reply(404, "application/json", '{"error":"not found"}')


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
