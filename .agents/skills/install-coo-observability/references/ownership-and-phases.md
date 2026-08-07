<!-- AI-Author: Codex (OpenAI model not exposed by runtime) -->

# Ownership and installation phases

## Ownership matrix

| Scope | Examples | Installer behavior |
|---|---|---|
| Project Namespace | `coo-observe-lab`, `coo-observe-portal`, `coo-observe-logging` | Create only when absent; reconcile only with project owner label |
| Project namespaced source | Apps, Services, OTel/Tempo CRs, Perses CRs, Network Demo | Apply declarative manifests |
| Generated file ConfigMaps | App, Network Demo, Portal source/assets | Recreate from repository bytes and label |
| Generated Secret | Separate English/Chinese Portal OAuth cookies, MinIO root, Loki object-store access | Generate fresh; never export payload |
| Project Logging source | `LokiStack/coo-observe-loki`, `ClusterLogForwarder/coo-observe`, `UIPlugin/logging`, MinIO Demo object store | Install only after conflict checks; collect only `coo-observe-lab`; remove by owner label |
| Project Logging Operators | Matching latest-common Logging and Loki `stable-X.Y` Subscriptions/OperatorGroups | Discover from Red Hat catalog; reject downgrade, mismatch, or an unsupported jump; preserve foreign sources and retain Operators by default during uninstall |
| Project cluster RBAC | `coo-observe-tempo-writer` | Apply only when absent or project-owned |
| Shared UIPlugin | `troubleshooting-panel`, `distributed-tracing`, `monitoring` | Reuse compatible foreign source; create/reconcile only project-owned source; verify Operator-generated children |
| Shared FlowCollector | `cluster` | Fail on foreign ownership; never overwrite |
| Foreign ClusterLogForwarder | Platform-specific name | Optional additive Namespace include with pre-change backup; never used when the project forwarder is installed |
| Operator children | Collector/Tempo/Perses/NetObserv Deployments, Services, ConfigMaps, RBAC, Secrets | Never back up as install source and never patch directly |
| Foreign AI experiments | RHOAI, guardrails, and other observability labs | Read-only validation; never adopt or mutate |

## Installation phases

1. Optional COO, OpenTelemetry, Tempo, and NetObserv Operator bootstrap.
   Reuse existing Operator namespaces without applying metadata to them; create
   a namespace only when it is absent.
2. Optional project Logging stack: Loki Operator, Demo object store, generated
   credentials, LokiStack, Logging Operator, application-only forwarder, and
   Logging UIPlugin.
3. Project Namespaces, quotas, source ConfigMaps, and fresh per-locale cookie Secrets.
4. Tempo/OTel source CRs, application workloads, UWM metrics and alerts.
5. Shared Troubleshooting Panel/Korrel8r and tracing UIPlugins, plus an optional
   additive include for a supplied foreign Logging pipeline.
6. Optional NetObserv FlowCollector, Slice, demo workloads, and FlowMetric.
7. Optional monitoring UIPlugin; wait for Perses CRDs; apply Datasource and Dashboard.
8. English and Chinese OAuth Portals; inject target Console/apps domain; verify both localized rollouts and a
   real authenticated LogQL query.

## Target-specific prerequisites

- OpenShift cluster-admin-equivalent identity.
- User Workload Monitoring enabled. On a clean cluster the full installer may
  create the minimal standard ConfigMap; it never overwrites an existing
  monitoring ConfigMap.
- Red Hat Operator catalog reachable.
- A default block StorageClass, or an explicit `LOKI_STORAGE_CLASS`, for Loki
  and Demo object-store PVCs.
- OCP version with UserDefinedNetwork for the UDN scenario.
- Registry access for Red Hat UBI and OAuth proxy images.
- Egress DNS/HTTPS if the external TLS demo is required.

The customer Demo automates a small isolated MinIO-backed `1x.demo` LokiStack
so Logs work on a clean cluster. This is deliberately non-production.
Production installations must replace it with supported, durable object
storage and an independently sized/retained Logging architecture.
