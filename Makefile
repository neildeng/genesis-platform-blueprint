.PHONY: bootstrap push-chart lint template clean push-base-charts push-all-charts package-gateway-api-crds \
	package-tls-charts package-smallstep-charts package-vault-chart package-cert-manager-chart \
	push-tls-charts setup-tls-smallstep setup-tls-integrated \
	create-tls-secret check-tls vault-init vault-unseal vault-status

CHART_NAME := genesis-platform-blueprint
CHART_VERSION := $(shell grep '^version:' Chart.yaml | awk '{print $$2}')
CHART_FILE := $(CHART_NAME)-$(CHART_VERSION).tgz

# Bootstrap the cluster with Argo CD, Zot, and deploy all charts (one-click deployment)
# This target performs the complete Day-0 setup:
#   1. Download TLS charts (Smallstep) if not present
#   2. Install Argo CD and Zot
#   3. Wait for CRDs and Zot to be ready
#   4. Push all charts to Zot
#   5. Create secrets and root Application (app-mate)
bootstrap: lint
	@echo "=========================================="
	@echo "Phase 0: Downloading TLS charts (if needed)..."
	@echo "=========================================="
	@if [ ! -f bootstrap/oci-repos/packages/step-certificates-$(STEP_CA_VERSION).tgz ]; then \
		echo "Downloading Smallstep charts..."; \
		$(MAKE) package-smallstep-charts; \
	else \
		echo "Smallstep charts already present, skipping download."; \
	fi
	@echo ""
	@echo "=========================================="
	@echo "Phase 1: Installing Argo CD and Zot..."
	@echo "=========================================="
	kubectl apply -f bootstrap/namespace.yaml
	kubectl apply -f bootstrap/argo-cd-9.2.4.yaml
	kubectl apply -f bootstrap/zot-0.1.95.yaml
	@echo ""
	@echo "Waiting for Argo CD CRDs to be established..."
	kubectl wait --for=condition=Established crd/applications.argoproj.io --timeout=60s
	kubectl wait --for=condition=Established crd/applicationsets.argoproj.io --timeout=60s
	kubectl wait --for=condition=Established crd/appprojects.argoproj.io --timeout=60s
	@echo ""
	@echo "Waiting for Zot to be ready..."
	kubectl wait --for=condition=Available deployment/zot -n devops --timeout=120s
	@echo ""
	@echo "=========================================="
	@echo "Phase 2: Pushing charts to Zot registry..."
	@echo "=========================================="
	@$(MAKE) push-all-charts
	@echo ""
	@echo "=========================================="
	@echo "Phase 3: Installing OCI repository secrets and root Application..."
	@echo "=========================================="
	kubectl apply -k bootstrap/oci-repos
	@echo ""
	@echo "Creating step-provisioner-password secret (if not exists)..."
	@kubectl get secret step-provisioner-password -n devops > /dev/null 2>&1 || \
		kubectl create secret generic step-provisioner-password \
			--from-literal=password=$$(openssl rand -base64 32) -n devops
	@echo ""
	kubectl apply -f bootstrap/app-mate.yaml
	@echo ""
	@echo "=========================================="
	@echo "Bootstrap complete!"
	@echo "=========================================="
	@echo "Argo CD UI: kubectl port-forward svc/argocd-server -n devops 8080:443"
	@echo "Get admin password: kubectl -n devops get secret argocd-secret -o jsonpath='{.data.clearPassword}' | base64 -d"

# Push all charts (base charts + blueprint) in a single port-forward session
push-all-charts: lint
	@echo "Packaging blueprint chart version $(CHART_VERSION)..."
	@helm package .
	@echo "Starting port-forward to Zot..."
	@( kubectl port-forward svc/zot -n devops 5000:5000 > /dev/null 2>&1 & PID=$$!; \
	echo "Waiting for port-forward (PID $$PID)..."; \
	sleep 3; \
	echo ""; \
	echo "Pushing pre-packaged base charts..."; \
	for chart in bootstrap/oci-repos/packages/*.tgz; do \
		echo "  Pushing $$chart..."; \
		if ! helm push $$chart oci://localhost:5000/devops --plain-http 2>/dev/null; then \
			echo "  Push failed for $$chart"; \
			kill $$PID 2>/dev/null; wait $$PID 2>/dev/null; \
			rm -f $(CHART_FILE); \
			exit 1; \
		fi; \
	done; \
	echo ""; \
	echo "Pushing blueprint chart $(CHART_FILE)..."; \
	if ! helm push $(CHART_FILE) oci://localhost:5000/devops --plain-http 2>/dev/null; then \
		echo "Push failed for $(CHART_FILE)"; \
		kill $$PID 2>/dev/null; wait $$PID 2>/dev/null; \
		rm -f $(CHART_FILE); \
		exit 1; \
	fi; \
	kill $$PID 2>/dev/null; wait $$PID 2>/dev/null; \
	rm -f $(CHART_FILE); \
	echo "All charts pushed successfully." )

# Lint the Helm Chart
lint:
	@helm lint . > /dev/null

# Render the Chart locally (Dry Run)
template:
	helm template .

# Package and push the blueprint chart to the in-cluster Zot registry
push-chart: lint
	@echo "Packaging chart version $(CHART_VERSION)..."
	@helm package .
	@echo "Port-forwarding Zot..."
	@( kubectl port-forward svc/zot -n devops 5000:5000 > /dev/null 2>&1 & PID=$$!; \
	echo "Waiting for port-forward (PID $$PID)..."; \
	sleep 3; \
	echo "Pushing $(CHART_FILE) to OCI registry..."; \
	if helm push $(CHART_FILE) oci://localhost:5000/devops --plain-http 2>/dev/null; then \
		echo "Push successful."; \
	else \
		echo "Push failed."; \
		kill $$PID 2>/dev/null; wait $$PID 2>/dev/null; \
		exit 1; \
	fi; \
	kill $$PID 2>/dev/null; wait $$PID 2>/dev/null )
	@rm -f $(CHART_FILE)
	@echo "Done."

# Push pre-packaged charts from packages/ to the in-cluster Zot registry
push-base-charts:
	@echo "Pushing pre-packaged charts from packages/ to the in-cluster Zot registry..."
	@( kubectl port-forward svc/zot -n devops 5000:5000 > /dev/null 2>&1 & PID=$$!; \
	echo "Waiting for port-forward (PID $$PID)..."; \
	sleep 3; \
	for chart in bootstrap/oci-repos/packages/*.tgz; do \
		echo "Pushing $$chart to OCI registry..."; \
		if helm push $$chart oci://localhost:5000/devops --plain-http 2>/dev/null; then \
			echo "Push successful."; \
		else \
			echo "Push failed."; \
			kill $$PID 2>/dev/null; wait $$PID 2>/dev/null; \
			exit 1; \
		fi; \
	done; \
	kill $$PID 2>/dev/null; wait $$PID 2>/dev/null )

clean:
	rm -f *.tgz

# Package Gateway API CRDs into a Helm chart for air-gap environments
# Usage: make package-gateway-api-crds VERSION=1.4.1 VARIANT=experimental
GATEWAY_API_VERSION ?= 1.4.1
GATEWAY_API_VARIANT ?= experimental
package-gateway-api-crds:
	@echo "Downloading Gateway API CRDs $(GATEWAY_API_VERSION) ($(GATEWAY_API_VARIANT))..."
	@curl -sL "https://github.com/kubernetes-sigs/gateway-api/releases/download/v$(GATEWAY_API_VERSION)/$(GATEWAY_API_VARIANT)-install.yaml" \
		-o chart-sources/gateway-api-crds/templates/crds.yaml
	@echo "Updating Chart.yaml version..."
	@sed -i '' 's/^version:.*/version: $(GATEWAY_API_VERSION)/' chart-sources/gateway-api-crds/Chart.yaml
	@sed -i '' 's/^appVersion:.*/appVersion: "$(GATEWAY_API_VERSION)"/' chart-sources/gateway-api-crds/Chart.yaml
	@echo "Packaging chart..."
	@helm package chart-sources/gateway-api-crds -d bootstrap/oci-repos/packages/
	@rm -f chart-sources/gateway-api-crds/templates/crds.yaml
	@echo "Done. Chart packaged at bootstrap/oci-repos/packages/gateway-api-crds-$(GATEWAY_API_VERSION).tgz"

# ============================================
# TLS Certificate Management
# ============================================

# Chart versions for TLS components
STEP_CA_VERSION ?= 1.29.0
STEP_ISSUER_VERSION ?= 1.9.11
AUTOCERT_VERSION ?= 1.20.5
VAULT_VERSION ?= 0.30.0
CERT_MANAGER_VERSION ?= 1.17.2

# Download all TLS-related charts for air-gap deployment
package-tls-charts: package-smallstep-charts package-vault-chart package-cert-manager-chart
	@echo "All TLS charts packaged successfully."

# Download Smallstep charts
package-smallstep-charts:
	@echo "Downloading Smallstep charts for air-gap deployment..."
	@helm repo add smallstep https://smallstep.github.io/helm-charts 2>/dev/null || true
	@helm repo update
	@echo "  Downloading step-certificates $(STEP_CA_VERSION)..."
	@helm pull smallstep/step-certificates --version $(STEP_CA_VERSION) -d bootstrap/oci-repos/packages/
	@echo "  Downloading step-issuer $(STEP_ISSUER_VERSION)..."
	@helm pull smallstep/step-issuer --version $(STEP_ISSUER_VERSION) -d bootstrap/oci-repos/packages/
	@echo "  Downloading autocert $(AUTOCERT_VERSION)..."
	@helm pull smallstep/autocert --version $(AUTOCERT_VERSION) -d bootstrap/oci-repos/packages/
	@echo "Smallstep charts downloaded to bootstrap/oci-repos/packages/"

# Download Vault chart
package-vault-chart:
	@echo "Downloading Vault chart $(VAULT_VERSION)..."
	@helm repo add hashicorp https://helm.releases.hashicorp.com 2>/dev/null || true
	@helm repo update
	@helm pull hashicorp/vault --version $(VAULT_VERSION) -d bootstrap/oci-repos/packages/
	@echo "Vault chart downloaded to bootstrap/oci-repos/packages/"

# Download cert-manager chart
package-cert-manager-chart:
	@echo "Downloading cert-manager chart $(CERT_MANAGER_VERSION)..."
	@helm repo add jetstack https://charts.jetstack.io 2>/dev/null || true
	@helm repo update
	@helm pull jetstack/cert-manager --version $(CERT_MANAGER_VERSION) -d bootstrap/oci-repos/packages/
	@echo "cert-manager chart downloaded to bootstrap/oci-repos/packages/"

# Push TLS charts to Zot registry
push-tls-charts:
	@echo "Pushing TLS charts to Zot..."
	@( kubectl port-forward svc/zot -n devops 5000:5000 > /dev/null 2>&1 & PID=$$!; \
	echo "Waiting for port-forward (PID $$PID)..."; \
	sleep 3; \
	for chart in step-certificates step-issuer autocert vault cert-manager; do \
		if ls bootstrap/oci-repos/packages/$$chart-*.tgz 1>/dev/null 2>&1; then \
			echo "  Pushing $$chart..."; \
			helm push bootstrap/oci-repos/packages/$$chart-*.tgz oci://localhost:5000/devops --plain-http 2>/dev/null || echo "  Warning: $$chart push failed"; \
		fi; \
	done; \
	kill $$PID 2>/dev/null; wait $$PID 2>/dev/null; \
	echo "TLS charts push completed." )

# Setup TLS with Smallstep only (simplest mode)
setup-tls-smallstep: package-smallstep-charts push-tls-charts
	@echo ""
	@echo "=========================================="
	@echo "Smallstep TLS setup complete!"
	@echo "=========================================="
	@echo ""
	@echo "Next steps:"
	@echo "  1. Update values.yaml:"
	@echo "     tls:"
	@echo "       mode: smallstep"
	@echo "     gateway-api:"
	@echo "       gateway:"
	@echo "         https:"
	@echo "           enabled: true"
	@echo ""
	@echo "  2. Create provisioner password:"
	@echo "     kubectl create secret generic step-provisioner-password \\"
	@echo "       --from-literal=password=YOUR_SECURE_PASSWORD -n devops"
	@echo ""
	@echo "  3. Push updated chart:"
	@echo "     make push-chart"
	@echo ""

# Setup TLS with Smallstep + Vault integration
setup-tls-integrated: package-tls-charts push-tls-charts
	@echo ""
	@echo "=========================================="
	@echo "Integrated TLS setup (Smallstep + Vault) complete!"
	@echo "=========================================="
	@echo ""
	@echo "Next steps:"
	@echo "  1. Update values.yaml:"
	@echo "     tls:"
	@echo "       mode: smallstep-vault"
	@echo "       vault:"
	@echo "         install: true"
	@echo "       smallstep:"
	@echo "         ca:"
	@echo "           mode: ra"
	@echo ""
	@echo "  2. Push updated chart:"
	@echo "     make push-chart"
	@echo ""
	@echo "  3. Initialize Vault (after deployment):"
	@echo "     make vault-init"
	@echo ""
	@echo "  4. Unseal Vault (3 times with different keys):"
	@echo "     make vault-unseal"
	@echo ""

# Create TLS secret from certificate files (BYOC mode)
# Usage: make create-tls-secret TLS_CERT=/path/to/cert.pem TLS_KEY=/path/to/key.pem
create-tls-secret:
	@if [ -z "$(TLS_CERT)" ] || [ -z "$(TLS_KEY)" ]; then \
		echo "Error: TLS_CERT and TLS_KEY must be set"; \
		echo "Usage: make create-tls-secret TLS_CERT=/path/to/cert.pem TLS_KEY=/path/to/key.pem"; \
		exit 1; \
	fi
	@if [ ! -f "$(TLS_CERT)" ] || [ ! -f "$(TLS_KEY)" ]; then \
		echo "Error: Certificate or key file not found"; \
		exit 1; \
	fi
	@echo "Creating TLS secret genesis-tls..."
	@kubectl create secret tls genesis-tls \
		--cert=$(TLS_CERT) \
		--key=$(TLS_KEY) \
		-n devops --dry-run=client -o yaml | kubectl apply -f -
	@echo "Creating TLS secret in istio-system..."
	@kubectl create secret tls genesis-tls \
		--cert=$(TLS_CERT) \
		--key=$(TLS_KEY) \
		-n istio-system --dry-run=client -o yaml | kubectl apply -f -
	@echo "TLS secrets created successfully."

# Check TLS certificate information
check-tls:
	@echo "Checking TLS certificate in devops namespace..."
	@kubectl get secret genesis-tls -n devops -o jsonpath='{.data.tls\.crt}' 2>/dev/null | base64 -d | openssl x509 -noout -dates -subject 2>/dev/null || echo "No TLS secret found in devops namespace"
	@echo ""
	@echo "Checking TLS certificate in istio-system namespace..."
	@kubectl get secret genesis-tls -n istio-system -o jsonpath='{.data.tls\.crt}' 2>/dev/null | base64 -d | openssl x509 -noout -dates -subject 2>/dev/null || echo "No TLS secret found in istio-system namespace"

# ============================================
# Vault Operations
# ============================================

# Initialize Vault (run once after deployment)
vault-init:
	@echo "Initializing Vault..."
	@echo "IMPORTANT: Save the unseal keys and root token securely!"
	@echo ""
	kubectl exec -it vault-0 -n devops -- vault operator init -key-shares=5 -key-threshold=3

# Unseal Vault (run 3 times with different keys)
vault-unseal:
	@echo "Unsealing Vault..."
	@echo "You need to run this 3 times with different unseal keys."
	@read -p "Enter unseal key: " key; \
	kubectl exec -it vault-0 -n devops -- vault operator unseal $$key

# Check Vault status
vault-status:
	@echo "Vault Status:"
	@kubectl exec -it vault-0 -n devops -- vault status 2>/dev/null || echo "Vault not running or not accessible"
