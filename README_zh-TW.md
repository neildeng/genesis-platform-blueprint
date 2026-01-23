# Genesis Platform Blueprint

> **讓 Kubernetes 案場從 Day-0 即具備生產力。**
> 可重複、可驗證、完全以 GitOps 驅動的平台生命週期管理解決方案。

[English](README.md) | [繁體中文](README_zh-TW.md)

**核心理念：整個平台是一個 Helm Chart，透過 Argo CD 自我啟動與管理。**

---

## 架構設計

### 三層啟動模型

1. **Bootstrap 層** (`bootstrap/`)
   - 手動 Day-0 安裝：`make bootstrap`
   - 安裝 Argo CD 和 Zot（集群內 OCI registry）
   - 建立根 Application `app-mate`，指向本藍圖

2. **Blueprint 層**（根 Helm Chart）
   - 藍圖被打包成 Helm Chart 並推送至 Zot
   - `app-mate` 監控 Zot 並自動同步變更
   - 模板根據 `values.yaml` 配置生成 ArgoCD Applications

3. **平台組件** (`templates/`)
   - 生成的 ArgoCD Applications 從 Zot 拉取 charts
   - 模組：`cicd/`、`gateway-api/`、`service-mesh/`、`observability/`、`networking/`、`tls/`
   - 每個組件透過 `values.yaml` 條件式啟用

---

## 目錄結構

```text
.
├── bootstrap/                    # Day-0：手動 Kubernetes manifests
│   ├── app-mate.yaml             # 根 Application (App-of-Apps)
│   ├── namespace.yaml            # devops namespace
│   ├── argo-cd-*.yaml            # Argo CD 安裝清單
│   ├── zot-*.yaml                # OCI Registry 安裝清單
│   ├── kustomization.yaml        # Bootstrap Kustomize 入口
│   └── oci-repos/                # OCI repository secrets 與預先打包的 charts
│       ├── repo-*.yaml           # ArgoCD repository secrets
│       └── packages/             # 預先打包的 Helm charts
├── templates/                    # 生成 ArgoCD Applications 的 Helm 模板
│   ├── _helpers.tpl              # 共用 helper functions
│   ├── cicd/                     # CI/CD 組件 (ArgoCD、Gitea)
│   ├── gateway-api/              # Gateway API、MetalLB、Gateway 資源
│   ├── service-mesh/             # Istio Base、Istiod
│   ├── observability/            # k8s-monitoring (Grafana 可觀測性堆疊)
│   ├── networking/               # 服務的 HTTPRoutes
│   └── tls/                      # TLS 憑證管理 (Smallstep、Vault、cert-manager)
├── chart-sources/                # 客製化 chart 原始碼（用於打包）
│   └── gateway-api-crds/         # Gateway API CRDs wrapper chart
├── Chart.yaml                    # Blueprint Chart 元數據
├── values.yaml                   # 平台配置（單一事實來源）
└── Makefile                      # 自動化指令
```

---

## 快速啟動

### 一鍵部署（推薦）

執行以下指令完成完整的 Day-0 部署，包含 Argo CD、Zot Registry、TLS 憑證管理：

```bash
make bootstrap
```

此指令會自動執行：
- **Phase 0**：下載 TLS charts（Smallstep，如尚未存在）
- **Phase 1**：安裝 Argo CD 和 Zot
- **Phase 2**：等待 CRD 和 Zot 就緒後，推送所有 charts 至 Zot
- **Phase 3**：建立 OCI repository secrets、step-provisioner-password、app-mate

完成後 Argo CD 會自動同步並部署所有啟用的組件，預設使用 **Smallstep TLS** 模式。

### 進階：個別操作

如需單獨操作（Argo CD 和 Zot 已運行時）：

```bash
# 推送所有 charts（base + blueprint）
make push-all-charts

# 或分開推送
make push-base-charts       # 只推送預先打包的 base charts
make push-chart             # 只推送 blueprint chart
```

驗證：Argo CD 會偵測 Zot 中的新 chart 版本，並同步 `values.yaml` 中定義的應用程式。

---

## 配置管理

所有平台行為都透過 `values.yaml` 控制：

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
  mode: smallstep  # disabled, self-signed, byoc, smallstep（預設）, vault, smallstep-vault
```

---

## Sync-Wave 順序

由於平台組件之間存在相依性，使用 Argo CD 的 `sync-wave` annotation 控制安裝順序。

| Sync Wave | 資源 | 說明 |
|-----------|------|------|
| `-10` | `gateway-api-crds` | Gateway API CRD |
| `-8` | `istio-base` | Istio 基礎 CRD 和資源 |
| `-6` | `istio-istiod` | Istio 控制平面 |
| `-5` | `metallb` | 負載平衡器 Application |
| `-4` | `metallb-config` | IPAddressPool 和 L2Advertisement |
| `0` | `argocd`, `gitea` | 應用程式（預設 wave） |
| `5` | `genesis-gateway` | Gateway 資源 |
| `10` | `httproute-*` | HTTPRoute 資源 |

---

## 平台組件矩陣

| 類型 | 組件 | 說明 | 模板位置 |
| --- | --- | --- | --- |
| **CD** | Argo CD | GitOps 核心引擎 | `templates/cicd/argocd.yaml` |
| **Git** | Gitea | 集群內 Git 伺服器 | `templates/cicd/gitea.yaml` |
| **Registry** | Zot | 集群內 OCI registry | `bootstrap/zot-*.yaml` |
| **Gateway** | Gateway API | Kubernetes Gateway API CRDs | `templates/gateway-api/` |
| **LB** | MetalLB | 裸機負載平衡器 | `templates/gateway-api/metallb.yaml` |
| **Mesh** | Istio | Service mesh | `templates/service-mesh/` |
| **可觀測性** | k8s-monitoring | Grafana 可觀測性堆疊 | `templates/observability/` |
| **TLS** | Smallstep/Vault | 憑證管理 | `templates/tls/` |

---

## TLS 憑證管理

Genesis Platform Blueprint 支援多種 TLS 憑證管理模式：

| 模式 | 說明 | 適用場景 |
|------|------|----------|
| `disabled` | 維持 HTTP | 開發測試環境 |
| `self-signed` | Helm 自動生成自簽名憑證 | 快速測試 |
| `byoc` | 業主自帶憑證 | 有現有憑證的環境 |
| `smallstep` | Smallstep step-ca（**預設**） | 一鍵安裝，推薦簡單場景 |
| `vault` | HashiCorp Vault PKI | 已有 Vault 基礎設施 |
| `smallstep-vault` | Smallstep RA + Vault CA | 推薦生產環境 |

### 快速啟用 HTTPS

`make bootstrap` 已預設啟用 Smallstep TLS 模式並自動建立 provisioner 密碼。

如需手動設定或從其他模式切換：

```bash
# 1. 下載並推送 Smallstep charts（如尚未存在）
make setup-tls-smallstep

# 2. 如需自訂 provisioner 密碼
kubectl delete secret step-provisioner-password -n devops
kubectl create secret generic step-provisioner-password \
  --from-literal=password=YOUR_SECURE_PASSWORD -n devops

# 3. 更新 values.yaml 並推送
make push-chart
```

---

## 開發

```bash
# 驗證 Helm Chart 語法
make lint

# 乾跑模板渲染
make template

# 清理打包的 charts
make clean

# 打包 Gateway API CRDs（Air-Gap 環境用）
make package-gateway-api-crds VERSION=1.4.1 VARIANT=experimental
```

---

## 疑難排解

### Argo CD 未同步

```bash
# 檢查 Application 狀態
kubectl get applications -n devops
kubectl describe application app-mate -n devops

# 檢查 Argo CD 日誌
kubectl logs -n devops deployment/argocd-server -f
```

### Zot Registry 問題

```bash
# 檢查 Zot pod
kubectl get pods -n devops | grep zot
kubectl logs -n devops deployment/zot

# 驗證 registry 中的 charts（需要 port-forward）
kubectl port-forward svc/zot -n devops 5000:5000
curl http://localhost:5000/v2/_catalog
```

---

## 新增組件

1. 在 `values.yaml` 中新增配置：
```yaml
monitoring:
  enabled: true
  prometheus:
    enabled: true
    version: "25.0.0"
```

2. 在 `templates/` 中建立對應的模板檔案，注意設定適當的 sync-wave：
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

3. 如有需要，預先打包 chart：
```bash
helm pull prometheus-community/prometheus --version 25.0.0
mv prometheus-*.tgz bootstrap/oci-repos/packages/
```

4. 部署：
```bash
make push-base-charts  # 推送預先打包的 chart 至 Zot
make push-chart        # 更新藍圖
# Argo CD 自動同步新組件
```

---

## 授權條款

MIT
