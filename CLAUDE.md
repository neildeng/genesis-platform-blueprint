# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## 專案概述

Genesis Platform Blueprint 是一個使用 **Pure Helm + GitOps 架構**的 Kubernetes 平台生命週期管理解決方案。整個平台是一個單一的 Helm Chart，透過 Argo CD 自我啟動與管理。

**核心理念**：讓 Kubernetes 案場從 Day-0 就具備生產力，採用可重複、可驗證、由 GitOps 驅動的方法。

## 架構設計

### 三層啟動模型

1. **Bootstrap Layer** (`bootstrap/`)
   - 手動 Day-0 安裝：`make bootstrap`
   - 安裝 Argo CD 和 Zot（集群內 OCI registry）
   - 建立根 Application `app-mate`，指向藍圖本身

2. **Blueprint Layer**（根 Helm Chart）
   - 藍圖被打包成 Helm Chart 並推送至 Zot
   - `app-mate` 監控 Zot 並自動同步變更
   - 模板根據 `values.yaml` 配置生成 ArgoCD Applications

3. **Platform Components** (`templates/`)
   - 生成的 ArgoCD Applications 從 Zot 拉取 charts
   - 模組：`cicd/`、`gateway-api/`、`service-mesh/`、`observability/`、`networking/`、`tls/`
   - 每個組件透過 `values.yaml` 條件式啟用

### 自我引用循環

```
make bootstrap (一鍵部署，含 TLS)
  → Phase 0: 下載 TLS charts（Smallstep，如尚未存在）
  → Phase 1: 安裝 Argo CD + Zot
  → 等待 CRD 和 Zot 就緒
  → Phase 2: 推送所有 charts 至 Zot（含 TLS charts）
  → Phase 3: 建立 OCI secrets + provisioner password + app-mate Application
    → 指向：oci://zot.devops.svc.cluster.local:5000/devops/genesis-platform-blueprint
    → app-mate 部署平台組件（Gitea、Istio、Gateway API、Smallstep CA 等）
      → 平台變為自我管理，預設啟用 TLS
```

### 目錄結構

```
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
│   └── tls/                      # TLS 憑證管理（Smallstep、Vault、cert-manager）
├── chart-sources/                # 客製化 chart 原始碼（用於打包）
│   └── gateway-api-crds/         # Gateway API CRDs wrapper chart
├── Chart.yaml                    # Blueprint Chart 元數據
├── values.yaml                   # 平台配置 (單一事實來源)
└── Makefile                      # 自動化指令
```

## Sync-Wave 順序

由於平台組件之間存在相依性（例如 HTTPRoute 需要 Gateway API CRD 先安裝），使用 Argo CD 的 `sync-wave` annotation 來控制安裝順序。

### 安裝順序表

| 順序 | Sync Wave | 資源 | 說明 |
|-----|-----------|------|------|
| 1 | `-25` | `vault` | HashiCorp Vault（如啟用） |
| 2 | `-24` | `vault-config` | Vault ServiceAccount 和 RBAC |
| 3 | `-23` | `vault-pki-config` | Vault PKI 配置 Job |
| 4 | `-20` | `self-signed` / `cert-manager` | 自簽名憑證或 cert-manager |
| 5 | `-18` | `step-certificates` | Smallstep CA（如啟用） |
| 6 | `-17` | `step-issuer` | step-issuer 控制器 |
| 7 | `-16` | `step-provisioner-password` | Provisioner 密碼 Secret |
| 8 | `-15` | `StepClusterIssuer` | step-issuer CRD 實例 |
| 9 | `-14` | `autocert` | mTLS 自動注入（如啟用） |
| 10 | `-13` | `Certificate` | 各組件 TLS 憑證請求 |
| 11 | `-10` | `gateway-api-crds` | Gateway API CRD |
| 12 | `-8` | `istio-base` | Istio 基礎 CRD 和資源 |
| 13 | `-6` | `istio-istiod` | Istio 控制平面 |
| 14 | `-5` | `metallb` | 負載平衡器 Application |
| 15 | `-4` | `metallb-config` | IPAddressPool 和 L2Advertisement |
| 16 | `0` | `argocd`, `gitea` | 應用程式（預設 wave） |
| 17 | `5` | `genesis-gateway` | Gateway 資源 |
| 18 | `10` | `httproute-*` | HTTPRoute 資源 |

### Sync-Wave 使用方式

在模板中加入 annotation：

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: my-app
  namespace: devops
  annotations:
    argocd.argoproj.io/sync-wave: "-5"  # 數字越小越早安裝
```

對於需要 CRD 的裸資源，額外加入 `SkipDryRunOnMissingResource`：

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: my-route
  annotations:
    argocd.argoproj.io/sync-wave: "10"
    argocd.argoproj.io/sync-options: SkipDryRunOnMissingResource=true
```

### 相依性關係圖（含 TLS）

```
vault (-25)                    [如啟用 vault 或 smallstep-vault 模式]
    │
    ▼
vault-pki-config (-23)
    │
    ├─────────────────────────────────────┐
    │                                     │
    ▼                                     ▼
cert-manager (-20)              step-certificates (-18)
    │                                     │
    │                                     ▼
    │                              step-issuer (-17)
    │                                     │
    │                                     ▼
    │                           StepClusterIssuer (-15)
    │                                     │
    └──────────────┬──────────────────────┘
                   │
                   ▼
            Certificate (-13)
                   │
                   ▼
         gateway-api-crds (-10)
                   │
       ┌───────────┴───────────┐
       │                       │
       ▼                       ▼
  istio-base (-8)         metallb (-5)
       │                       │
       ▼                       ▼
 istio-istiod (-6)      metallb-config (-4)
       │
       ▼
 argocd/gitea (0)
       │
       ▼
genesis-gateway (5) ◄── 使用 TLS 憑證
       │
       ▼
  httproute-* (10)
```

## 常用指令

### 一鍵部署

```bash
# 完整的 Day-0 部署（推薦，預設含 Smallstep TLS）
make bootstrap

# 此指令會自動執行：
#   Phase 0: 下載 TLS charts（Smallstep，如尚未存在）
#   Phase 1: 安裝 Argo CD 和 Zot
#   Phase 2: 等待 CRD 和 Zot 就緒後，推送所有 charts 至 Zot（含 TLS charts）
#   Phase 3: 建立 OCI repository secrets、step-provisioner-password、app-mate
#
# 完成後 Argo CD 會自動同步並部署所有啟用的組件
# 預設使用 Smallstep TLS 模式，自動簽發憑證
```

### 個別操作（進階用途）

```bash
# 只推送 charts（Argo CD 和 Zot 已運行時）
make push-all-charts        # 推送所有 charts（base + blueprint）

# 或分開推送
make push-base-charts       # 只推送預先打包的 base charts
make push-chart             # 只推送 blueprint chart
```

### 開發與測試

```bash
# 檢查 Helm Chart 語法
make lint

# 乾跑模板渲染（檢查生成的 manifests）
make template
helm template . | less

# 清理打包的 charts
make clean
```

### 打包 Gateway API CRDs（Air-Gap 環境用）

```bash
# 打包 experimental CRDs (預設)
make package-gateway-api-crds VERSION=1.4.1 VARIANT=experimental

# 打包 standard CRDs
make package-gateway-api-crds VERSION=1.4.1 VARIANT=standard

# 打包後檔案位於 bootstrap/oci-repos/packages/gateway-api-crds-1.4.1.tgz
```

### 手動操作

```bash
# Port-forward 到 Zot registry（make targets 會自動執行）
kubectl port-forward svc/zot -n devops 5000:5000

# 手動打包 chart
helm package .

# 手動推送 chart 至 Zot
helm push genesis-platform-blueprint-*.tgz oci://localhost:5000/devops --plain-http

# 檢查 Argo CD Applications
kubectl get applications -n devops
kubectl describe application <name> -n devops
```

## TLS 憑證管理

Genesis Platform Blueprint 支援多種 TLS 憑證管理模式，適用於不同的部署場景。

### TLS 模式

| 模式 | 說明 | 適用場景 |
|------|------|----------|
| `disabled` | 維持 HTTP | 開發測試環境 |
| `self-signed` | Helm 自動生成自簽名憑證 | 快速測試 |
| `byoc` | 業主自帶憑證 | 有現有憑證的環境 |
| `smallstep` | Smallstep step-ca（**預設**） | 一鍵安裝，推薦簡單場景 |
| `vault` | HashiCorp Vault PKI | 已有 Vault 基礎設施 |
| `smallstep-vault` | Smallstep RA + Vault CA | 推薦生產環境 |

### 快速啟用 HTTPS（Smallstep 模式）

```bash
# 1. 下載並推送 Smallstep charts（air-gap 環境）
make setup-tls-smallstep

# 2. 建立 provisioner 密碼
kubectl create secret generic step-provisioner-password \
  --from-literal=password=YOUR_SECURE_PASSWORD -n devops

# 3. 更新 values.yaml
```

```yaml
# values.yaml
tls:
  mode: smallstep

gateway-api:
  gateway:
    https:
      enabled: true
```

```bash
# 4. 推送更新
make push-chart
```

### Smallstep + Vault 整合模式

```bash
# 1. 下載所有 TLS charts
make setup-tls-integrated

# 2. 更新 values.yaml
```

```yaml
# values.yaml
tls:
  mode: smallstep-vault
  vault:
    install: true
  smallstep:
    ca:
      mode: ra
```

```bash
# 3. 推送更新
make push-chart

# 4. 初始化 Vault（部署後執行）
make vault-init
# 保存 unseal keys 和 root token！

# 5. Unseal Vault（執行 3 次）
make vault-unseal
```

### 業主自帶憑證（BYOC）

```bash
# 從憑證檔案建立 TLS Secret
make create-tls-secret TLS_CERT=/path/to/cert.pem TLS_KEY=/path/to/key.pem
```

```yaml
# values.yaml
tls:
  mode: byoc
  byoc:
    secretName: genesis-tls

gateway-api:
  gateway:
    https:
      enabled: true
```

### 檢查 TLS 憑證

```bash
# 檢查憑證資訊
make check-tls

# 手動檢查
kubectl get secret genesis-tls -n devops -o jsonpath='{.data.tls\.crt}' | \
  base64 -d | openssl x509 -noout -dates -subject
```

### TLS 相關 Makefile Targets

| Target | 說明 |
|--------|------|
| `package-tls-charts` | 下載所有 TLS 相關 charts（air-gap 用） |
| `package-smallstep-charts` | 只下載 Smallstep charts |
| `package-vault-chart` | 只下載 Vault chart |
| `push-tls-charts` | 推送 TLS charts 至 Zot |
| `setup-tls-smallstep` | 設定 Smallstep 模式 |
| `setup-tls-integrated` | 設定 Smallstep + Vault 整合模式 |
| `create-tls-secret` | 從檔案建立 TLS Secret |
| `check-tls` | 檢查 TLS 憑證資訊 |
| `vault-init` | 初始化 Vault |
| `vault-unseal` | Unseal Vault |
| `vault-status` | 檢查 Vault 狀態 |

## 配置管理

### values.yaml 結構

所有平台行為都透過 `values.yaml` 控制：

```yaml
cluster:
  name: none              # 集群識別碼
  domain: genesis.k8s     # 所有服務的基礎域名

devops:
  namespace: devops
  repoURL: oci://zot.devops.svc.cluster.local:5000/devops  # Charts 拉取來源
  targetRevision: "0.0.1-beta.1"  # 藍圖版本

cicd:
  enabled: true
  argocd:
    enabled: true
    version: "9.2.4"
    httpRoute:
      enabled: true       # 為 ArgoCD UI 建立 HTTPRoute
  gitea:
    enabled: true
    version: "12.4.0"
    httpRoute:
      enabled: true

gateway-api:
  enabled: true
  crds:
    enabled: true
    version: "1.4.1"      # CRDs 透過 make package-gateway-api-crds 預先打包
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
  enabled: false          # 預設關閉
  k8s-monitoring:
    enabled: false
    version: "3.7.2"

tls:
  mode: smallstep         # disabled, self-signed, byoc, smallstep, vault, smallstep-vault（預設 smallstep）
  smallstep:
    ca:
      enabled: true
      version: "1.29.0"
      mode: standalone    # standalone 或 ra（連接 Vault）
    issuer:
      enabled: true
  vault:
    install: false        # 是否安裝 Vault
    version: "0.30.0"
```

### 功能開關

每個組件都可以使用 `<module>.enabled` 和 `<module>.<feature>.enabled` 標誌切換。模板使用條件邏輯：

```yaml
{{- if and .Values.cicd.enabled .Values.cicd.gitea.enabled }}
# 生成 Gitea Application
{{- end }}
```

## 關鍵設計模式

### 1. Pure Helm 架構
- 平台邏輯不使用 Kustomize overlays
- 所有條件邏輯在 Helm 模板中
- 使用單一 `values.yaml` 作為配置來源

### 2. OCI Registry 作為事實來源（Air-Gap 友善）
- 外部 charts 預先打包在 `bootstrap/oci-repos/packages/`
- Gateway API CRDs 透過 `make package-gateway-api-crds` 打包為 Helm Chart
- 所有組件統一從集群內 Zot 拉取
- 啟動後消除外部依賴，完全支援 air-gap 環境

### 3. App-of-Apps 模式
- `app-mate` 是根 Application
- 它部署自己（自我引用）
- 子 Applications 從 `templates/` 生成

### 4. Sync-Wave 順序控制
- 使用 `argocd.argoproj.io/sync-wave` 控制安裝順序
- CRD 優先安裝（負數 wave）
- 相依資源後續安裝（正數 wave）

### 5. GitOps 重心轉移策略
- 初始啟動使用外部 Git（GitHub）
- 透過 GitOps 部署集群內 Gitea
- 手動轉移：推送代碼至 Gitea，更新 `app-mate.yaml` 的 repoURL
- 集群變為完全自主

## 修改平台

### 新增組件

1. 在 `values.yaml` 中新增配置：
```yaml
monitoring:
  enabled: true
  prometheus:
    enabled: true
    version: "25.0.0"
```

2. 在 `templates/` 中建立模板，注意設定適當的 sync-wave：
```yaml
{{- if and .Values.monitoring.enabled .Values.monitoring.prometheus.enabled }}
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: prometheus
  namespace: {{ .Values.devops.namespace }}
  annotations:
    argocd.argoproj.io/sync-wave: "0"  # 根據相依性設定
spec:
  # ...
{{- end }}
```

3. 預先打包 chart（如有需要）：
```bash
helm pull prometheus-community/prometheus --version 25.0.0
mv prometheus-*.tgz bootstrap/oci-repos/packages/
```

4. 新增 OCI repository secret（如有需要）：
```yaml
# bootstrap/oci-repos/repo-prometheus.yaml
apiVersion: v1
kind: Secret
metadata:
  name: repo-prometheus
  labels:
    argocd.argoproj.io/secret-type: repository
stringData:
  insecureOCIForceHttp: "true"
  project: default
  type: oci
  url: oci://zot.devops.svc.cluster.local:5000/devops/prometheus
```

5. 部署：
```bash
make push-base-charts  # 推送預先打包的 chart 至 Zot
make push-chart        # 更新藍圖
# Argo CD 自動同步新組件
```

### 變更組件版本

1. 在 `values.yaml` 中更新版本
2. 執行 `make push-chart`
3. Argo CD 偵測版本變更並同步

## 疑難排解

### Argo CD 未同步

```bash
# 檢查 Application 狀態
kubectl get applications -n devops
kubectl describe application app-mate -n devops

# 檢查 Argo CD 日誌
kubectl logs -n devops deployment/argocd-server -f
kubectl logs -n devops deployment/argocd-repo-server -f

# 手動同步
kubectl patch application app-mate -n devops --type merge -p '{"operation":{"initiatedBy":{"username":"admin"},"sync":{}}}'
```

### CRD 相關錯誤

如果出現 `no matches for kind "XXX"` 錯誤，表示 CRD 尚未安裝：

1. 檢查 sync-wave 順序是否正確
2. 確認 CRD Application 已部署並 Healthy
3. 對於裸資源，加入 `SkipDryRunOnMissingResource=true` annotation

### Zot Registry 問題

```bash
# 檢查 Zot pod
kubectl get pods -n devops | grep zot
kubectl logs -n devops deployment/zot

# 驗證 registry 中的 charts（需要 port-forward）
kubectl port-forward svc/zot -n devops 5000:5000
curl http://localhost:5000/v2/_catalog
```

### Chart 推送失敗

```bash
# 驗證 Zot 是否運行
kubectl get pods -n devops -l app.kubernetes.io/name=zot

# 檢查 port-forward 是否正常
lsof -i :5000

# 使用詳細輸出推送
helm push genesis-platform-blueprint-*.tgz oci://localhost:5000/devops --plain-http --debug
```

## 重要慣例

- 所有平台組件部署至 `devops` namespace
- HTTPRoutes 使用 `cluster.domain` 生成主機名稱
- ArgoCD Applications 使用自動同步，設定 `prune: true` 和 `selfHeal: true`
- Chart 版本必須在 `Chart.yaml` 和 `values.yaml` 的 targetRevision 之間匹配
- OCI registry URLs 使用集群內 DNS：`oci://zot.devops.svc.cluster.local:5000/devops`
- **新增組件時必須考慮 sync-wave 順序**
- TLS 憑證預設儲存在 `devops` 和 `istio-system` namespace
- 啟用 HTTPS 時，Gateway 會自動參考 TLS Secret
- Smallstep provisioner 密碼必須在部署前建立
