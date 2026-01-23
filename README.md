# Genesis Platform Blueprint

> **Make Kubernetes clusters productive from Day-0.**
> A repeatable, verifiable, GitOps-driven platform lifecycle management solution.

[English](README.md) | [繁體中文](README_zh-TW.md)

**Core Concept: The entire platform is a single Helm Chart, self-bootstrapped via Argo CD.**

---

## Architecture

### Three-Layer Bootstrap Model

1. **Bootstrap Layer** (`bootstrap/`)
   - Manual Day-0 installation: `make bootstrap`
   - Installs Argo CD and Zot (in-cluster OCI registry)
   - Creates root Application `app-mate` pointing to this blueprint

2. **Blueprint Layer** (Root Helm Chart)
   - Blueprint packaged as Helm Chart, pushed to Zot
   - `app-mate` monitors Zot and auto-syncs changes
   - Templates generate ArgoCD Applications based on `values.yaml`

3. **Platform Components** (`templates/`)
   - Generated ArgoCD Applications pull charts from Zot
   - Modules: `cicd/`, `gateway-api/`, `service-mesh/`, `observability/`, `networking/`, `tls/`
   - Each component conditionally enabled via `values.yaml`

---

## Directory Structure

```text
.
├── bootstrap/                    # Day-0: Manual Kubernetes manifests
│   ├── app-mate.yaml             # Root Application (App-of-Apps)
│   ├── namespace.yaml            # devops namespace
│   ├── argo-cd-*.yaml            # Argo CD installation
│   ├── zot-*.yaml                # OCI Registry installation
│   ├── kustomization.yaml        # Bootstrap Kustomize entry
│   └── oci-repos/                # OCI repository secrets & pre-packaged charts
│       ├── repo-*.yaml           # ArgoCD repository secrets
│       └── packages/             # Pre-packaged Helm charts
├── templates/                    # Helm templates generating ArgoCD Applications
│   ├── _helpers.tpl              # Shared helper functions
│   ├── cicd/                     # CI/CD components (ArgoCD, Gitea)
│   ├── gateway-api/              # Gateway API, MetalLB, Gateway resources
│   ├── service-mesh/             # Istio Base, Istiod
│   ├── observability/            # k8s-monitoring (Grafana stack)
│   ├── networking/               # HTTPRoutes for services
│   └── tls/                      # TLS certificate management (Smallstep, Vault, cert-manager)
├── chart-sources/                # Custom chart sources (for packaging)
│   └── gateway-api-crds/         # Gateway API CRDs wrapper chart
├── Chart.yaml                    # Blueprint Chart metadata
├── values.yaml                   # Platform configuration (single source of truth)
└── Makefile                      # Automation targets
```

---

## Quick Start

### One-Click Deployment (Recommended)

Run the following command for complete Day-0 deployment, including Argo CD, Zot Registry, and TLS certificate management:

```bash
make bootstrap
```

This command automatically performs:
- **Phase 0**: Download TLS charts (Smallstep, if not present)
- **Phase 1**: Install Argo CD and Zot
- **Phase 2**: Wait for CRDs and Zot, then push all charts to Zot
- **Phase 3**: Create OCI repository secrets, step-provisioner-password, and app-mate

After completion, Argo CD will auto-sync and deploy all enabled components with **Smallstep TLS** mode enabled by default.

### Advanced: Individual Operations

For separate operations (when Argo CD and Zot are already running):

```bash
# Push all charts (base + blueprint)
make push-all-charts

# Or push separately
make push-base-charts       # Push pre-packaged base charts only
make push-chart             # Push blueprint chart only
```

Verify: Argo CD will detect the new chart version in Zot and sync the applications defined in `values.yaml`.

---

## Configuration

All platform behavior is controlled via `values.yaml`:

```yaml
cluster:
  name: my-cluster
  domain: genesis.k8s

cicd:
  enabled: true
  argocd:
    enabled: true
    version: "9.2.4"
    httpRoute:
      enabled: true
  gitea:
    enabled: true
    version: "12.4.0"
    httpRoute:
      enabled: true

gateway-api:
  enabled: true
  crds:
    enabled: true
    version: "1.4.1"
  metallb:
    enabled: true
    version: "0.15.3"
    addresses:
      - 192.168.247.100-192.168.247.110
  gateway:
    enabled: true
    className: istio

service-mesh:
  enabled: true
  istio:
    base:
      enabled: true
      version: "1.28.2"
    istiod:
      enabled: true
      version: "1.28.2"

observability:
  enabled: false
  k8s-monitoring:
    enabled: false
    version: "3.7.2"

tls:
  mode: smallstep  # disabled, self-signed, byoc, smallstep (default), vault, smallstep-vault
```

---

## Sync-Wave Order

Due to dependencies between platform components, Argo CD's `sync-wave` annotation controls installation order.

| Sync Wave | Resource | Description |
|-----------|----------|-------------|
| `-10` | `gateway-api-crds` | Gateway API CRDs |
| `-8` | `istio-base` | Istio base CRDs and resources |
| `-6` | `istio-istiod` | Istio control plane |
| `-5` | `metallb` | Load balancer Application |
| `-4` | `metallb-config` | IPAddressPool and L2Advertisement |
| `0` | `argocd`, `gitea` | Applications (default wave) |
| `5` | `genesis-gateway` | Gateway resource |
| `10` | `httproute-*` | HTTPRoute resources |

---

## Platform Stack

| Category | Component | Description | Template |
| --- | --- | --- | --- |
| **CD** | Argo CD | GitOps core engine | `templates/cicd/argocd.yaml` |
| **Git** | Gitea | In-cluster Git server | `templates/cicd/gitea.yaml` |
| **Registry** | Zot | In-cluster OCI registry | `bootstrap/zot-*.yaml` |
| **Gateway** | Gateway API | Kubernetes Gateway API CRDs | `templates/gateway-api/` |
| **LB** | MetalLB | Bare-metal load balancer | `templates/gateway-api/metallb.yaml` |
| **Mesh** | Istio | Service mesh | `templates/service-mesh/` |
| **Observability** | k8s-monitoring | Grafana observability stack | `templates/observability/` |
| **TLS** | Smallstep/Vault | Certificate management | `templates/tls/` |

---

## TLS Certificate Management

Genesis Platform Blueprint supports multiple TLS certificate management modes:

| Mode | Description | Use Case |
|------|-------------|----------|
| `disabled` | HTTP only | Development/testing |
| `self-signed` | Helm-generated self-signed certificates | Quick testing |
| `byoc` | Bring Your Own Certificate | Existing certificates |
| `smallstep` | Smallstep step-ca (**default**) | One-click setup, recommended for simple scenarios |
| `vault` | HashiCorp Vault PKI | Existing Vault infrastructure |
| `smallstep-vault` | Smallstep RA + Vault CA | Recommended for production |

### Quick HTTPS Setup

`make bootstrap` enables Smallstep TLS mode by default and auto-creates the provisioner password.

For manual setup or switching from other modes:

```bash
# 1. Download and push Smallstep charts (if not present)
make setup-tls-smallstep

# 2. To customize provisioner password
kubectl delete secret step-provisioner-password -n devops
kubectl create secret generic step-provisioner-password \
  --from-literal=password=YOUR_SECURE_PASSWORD -n devops

# 3. Update values.yaml and push
make push-chart
```

---

## Development

```bash
# Validate Helm Chart syntax
make lint

# Dry-run template rendering
make template

# Clean packaged charts
make clean

# Package Gateway API CRDs (for air-gap environments)
make package-gateway-api-crds VERSION=1.4.1 VARIANT=experimental
```

---

## Troubleshooting

### Argo CD Not Syncing

```bash
# Check Application status
kubectl get applications -n devops
kubectl describe application app-mate -n devops

# Check Argo CD logs
kubectl logs -n devops deployment/argocd-server -f
```

### Zot Registry Issues

```bash
# Check Zot pod
kubectl get pods -n devops | grep zot
kubectl logs -n devops deployment/zot

# Verify charts in registry (requires port-forward)
kubectl port-forward svc/zot -n devops 5000:5000
curl http://localhost:5000/v2/_catalog
```

---

## Adding Components

1. Add configuration to `values.yaml`:
```yaml
monitoring:
  enabled: true
  prometheus:
    enabled: true
    version: "25.0.0"
```

2. Create the corresponding template file in `templates/`, with appropriate sync-wave:
```yaml
{{- if and .Values.monitoring.enabled .Values.monitoring.prometheus.enabled }}
---
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: prometheus
  namespace: {{ .Values.devops.namespace }}
  annotations:
    argocd.argoproj.io/sync-wave: "0"
spec:
  # ...
{{- end }}
```

3. Pre-package the chart if needed:
```bash
helm pull prometheus-community/prometheus --version 25.0.0
mv prometheus-*.tgz bootstrap/oci-repos/packages/
```

4. Deploy:
```bash
make push-base-charts  # Push pre-packaged chart to Zot
make push-chart        # Update blueprint
# Argo CD auto-syncs the new component
```

---

## License

MIT
