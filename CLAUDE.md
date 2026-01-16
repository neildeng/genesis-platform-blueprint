# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## 專案概述

Genesis Platform Blueprint 是一個使用 **Pure Helm + GitOps 架構**的 Kubernetes 平台生命週期管理解決方案。整個平台是一個單一的 Helm Chart，透過 Argo CD 自我啟動與管理。

**核心理念**：讓 Kubernetes 案場從 Day-0 就具備生產力，採用可重複、可驗證、由 GitOps 驅動的方法。

## 架構設計

### 三層啟動模型

1. **Bootstrap Layer** (`bootstrap/`)
   - 手動 Day-0 安裝：`kubectl apply -k bootstrap`
   - 安裝 Argo CD 和 Zot（集群內 OCI registry）
   - 建立根 Application `app-mate`，指向藍圖本身

2. **Blueprint Layer**（根 Helm Chart）
   - 藍圖被打包成 Helm Chart 並推送至 Zot
   - `app-mate` 監控 Zot 並自動同步變更
   - 模板根據 `values.yaml` 配置生成 ArgoCD Applications

3. **Platform Components** (`templates/`)
   - 生成的 ArgoCD Applications 從 Zot 拉取 charts
   - 三個類別：`cicd/`、`gateway-api/`、`service-mesh/`
   - 每個組件透過 `values.yaml` 條件式啟用

### 自我引用循環

```
kubectl apply -k bootstrap
  → 安裝 Argo CD + Zot
  → 建立 app-mate Application
    → 指向：oci://zot.devops.svc.cluster.local:5000/devops/genesis-platform-blueprint
    → app-mate 部署平台組件（Gitea、Istio、Gateway API 等）
      → 平台變為自我管理
```

### 目錄結構

```
.
├── bootstrap/              # Day-0: 手動 Kubernetes manifests
│   ├── app-mate.yaml       # 根 Application（App-of-Apps）
│   ├── argo-cd-*.yaml      # Argo CD 安裝
│   ├── zot-*.yaml          # OCI Registry 安裝
│   └── oci-repos/          # 預先打包的 charts，推送至 Zot
├── templates/              # 生成 ArgoCD Applications 的 Helm 模板
│   ├── cicd/               # Gitea、ArgoCD、HTTPRoutes
│   ├── gateway-api/        # MetalLB、Gateway API CRDs、Gateway
│   └── service-mesh/       # Istio Base、Istiod
├── apps/                   # 應用程式專屬的 Helm value 覆寫
├── Chart.yaml              # Blueprint Chart 元數據
└── values.yaml             # 平台配置（單一事實來源）
```

## 常用指令

### 啟動與部署

```bash
# Phase 1: 啟動集群（手動，一次性操作）
make bootstrap              # 安裝 Argo CD、Zot 和 app-mate

# Phase 2: 部署平台組件
make push-base-charts       # 推送預先打包的 charts（ArgoCD、Istio 等）至 Zot
make push-chart             # 打包並推送此藍圖至 Zot

# 執行 push-chart 後，Argo CD 自動同步並部署所有啟用的組件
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

## 配置管理

### values.yaml 結構

所有平台行為都透過 `values.yaml` 控制：

```yaml
cluster:
  name: none              # 集群識別碼
  domain: genesis.k8s     # 所有服務的基礎域名

devops:
  repoURL: oci://zot.devops.svc.cluster.local:5000/devops  # Charts 拉取來源
  targetRevision: "0.0.1-beta.1"  # 藍圖版本

cicd:
  enabled: true
  features:
    argocd:
      version: "9.2.4"
      httpRoute:
        enabled: true     # 為 ArgoCD UI 建立 HTTPRoute
    gitea:
      enabled: true       # 部署集群內 Git 伺服器
      version: "12.4.0"

gateway-api:
  enabled: true
  features:
    metallb:
      enabled: true       # 部署 MetalLB 以支援 LoadBalancer
      addresses:
        - 192.168.247.100-192.168.247.110
    experimental:
      enabled: true       # 使用實驗性 Gateway API CRDs
```

### 功能開關

每個組件都可以使用 `<module>.enabled` 和 `<module>.features.<feature>.enabled` 標誌切換。模板使用條件邏輯：

```yaml
{{ if index .Values "cicd" "features" "gitea" "enabled" }}
# 生成 Gitea Application
{{ end }}
```

## 關鍵設計模式

### 1. Pure Helm 架構
- 平台邏輯不使用 Kustomize overlays
- 所有條件邏輯在 Helm 模板中
- 使用單一 `values.yaml` 作為配置來源

### 2. OCI Registry 作為事實來源
- 外部 charts 預先打包在 `bootstrap/oci-repos/packages/`
- 部署時推送至集群內 Zot
- 啟動後消除外部依賴

### 3. App-of-Apps 模式
- `app-mate` 是根 Application
- 它部署自己（自我引用）
- 子 Applications 從 `templates/` 生成

### 4. GitOps 重心轉移策略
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
  features:
    prometheus:
      enabled: true
      version: "25.0.0"
```

2. 在 `templates/monitoring/prometheus.yaml` 建立模板：
```yaml
{{ if index .Values "monitoring" "features" "prometheus" "enabled" }}
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: prometheus
  namespace: devops
spec:
  sources:
    - repoURL: {{ index .Values "devops" "repoURL" }}/prometheus
      targetRevision: {{ index .Values "monitoring" "features" "prometheus" "version" }}
{{ end }}
```

3. 預先打包 chart（如有需要）：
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

### 變更組件版本

1. 在 `values.yaml` 中更新版本
2. 執行 `make push-chart`
3. Argo CD 偵測版本變更並同步

### 使用 HTTPRoute

HTTPRoute 資源需要 Gateway API CRDs。它們透過 Genesis Gateway 暴露服務：

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: gitea
  namespace: devops
spec:
  parentRefs:
    - name: genesis-gateway
      namespace: gateway-api
  hostnames:
    - "gitea.{{ .Values.cluster.domain }}"
  rules:
    - backendRefs:
        - name: gitea-http
          port: 3000
```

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
