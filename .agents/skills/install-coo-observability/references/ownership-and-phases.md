<!-- AI-Author: Codex (OpenAI model not exposed by runtime) -->

# Ownership and installation phases

## Ownership matrix

| Scope | Examples | Installer behavior |
|---|---|---|
| Project Namespace | `coo-observe-lab`, `coo-observe-portal` | Create only when absent; reconcile only with project owner label |
| Project namespaced source | Apps, Services, OTel/Tempo CRs, Perses CRs, Network Demo | Apply declarative manifests |
| Generated file ConfigMaps | App, Network Demo, Portal source/assets | Recreate from repository bytes and label |
| Generated Secret | Portal OAuth cookie | Generate fresh; never export payload |
| Project cluster RBAC | `coo-observe-tempo-writer` | Apply only when absent or project-owned |
| Shared UIPlugin | `distributed-tracing`, `monitoring` | Reuse compatible foreign source; modify only project-owned source |
| Shared FlowCollector | `cluster` | Fail on foreign ownership; never overwrite |
| Shared ClusterLogForwarder | Platform-specific name | Optional additive Namespace include with pre-change backup |
| Operator children | Collector/Tempo/Perses/NetObserv Deployments, Services, ConfigMaps, RBAC, Secrets | Never back up as install source and never patch directly |
| Foreign AI experiments | RHOAI, guardrails, Korrel8r, and other observability labs | Read-only validation; never adopt or mutate |

## Installation phases

1. Optional COO, OpenTelemetry, Tempo, and NetObserv Operator bootstrap.
   Reuse existing Operator namespaces without applying metadata to them; create
   a namespace only when it is absent.
2. Project Namespaces, quotas, source ConfigMaps, and fresh cookie Secret.
3. Tempo/OTel source CRs, application workloads, UWM metrics and alerts.
4. Optional shared tracing UIPlugin and additive Logging include.
5. Optional NetObserv FlowCollector, Slice, demo workloads, and FlowMetric.
6. Optional monitoring UIPlugin; wait for Perses CRDs; apply Datasource and Dashboard.
7. OAuth Portal; inject target Console/apps domain; verify all rollouts.

## Target-specific prerequisites

- OpenShift cluster-admin-equivalent identity.
- User Workload Monitoring enabled. On a clean cluster the full installer may
  create the minimal standard ConfigMap; it never overwrites an existing
  monitoring ConfigMap.
- Red Hat Operator catalog reachable.
- Existing OpenShift Logging/Loki backend for the Logs Console scenario.
- OCP version with UserDefinedNetwork for the UDN scenario.
- Registry access for Red Hat UBI and OAuth proxy images.
- Egress DNS/HTTPS if the external TLS demo is required.

Logging storage is deliberately not automated because object-store endpoints,
credentials, retention, sizing, and tenancy are target-specific platform
decisions.
