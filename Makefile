.PHONY: bootstrap push-chart lint template clean push-base-charts

CHART_NAME := genesis-platform-blueprint
CHART_VERSION := $(shell grep '^version:' Chart.yaml | awk '{print $$2}')
CHART_FILE := $(CHART_NAME)-$(CHART_VERSION).tgz

# Bootstrap the cluster with Argo CD and Zot
bootstrap:
	kubectl apply -k bootstrap

# Lint the Helm Chart
lint:
	helm lint .

# Render the Chart locally (Dry Run)
template:
	helm template .

# Package and push the blueprint chart to the in-cluster Zot registry
push-chart: lint
	@echo "Packaging chart version $(CHART_VERSION)..."
	helm package .
	@echo "Port-forwarding Zot..."
	# Use a temporary background port-forward (requires Zot to be running)
	@kubectl port-forward svc/zot -n devops 5000:5000 > /dev/null 2>&1 & PID=$$!; \
	echo "Waiting for port-forward (PID $$PID)..."; \
	sleep 3; \
	echo "Pushing $(CHART_FILE) to OCI registry..."; \
	if helm push $(CHART_FILE) oci://localhost:5000/devops --plain-http; then \
		echo "Push successful."; \
	else \
		echo "Push failed."; \
		kill $$PID; \
		exit 1; \
	fi; \
	kill $$PID
	@rm -f $(CHART_FILE)
	@echo "Done."

# Push pre-packaged charts from packages/ to the in-cluster Zot registry
push-base-charts:
	@echo "Pushing pre-packaged charts from packages/ to the in-cluster Zot registry..."
	@kubectl port-forward svc/zot -n devops 5000:5000 > /dev/null 2>&1 & PID=$$!; \
	echo "Waiting for port-forward (PID $$PID)..."; \
	sleep 3; \
	for chart in bootstrap/oci-repos/packages/*.tgz; do \
		echo "Pushing $$chart to OCI registry..."; \
		if helm push $$chart oci://localhost:5000/devops --plain-http; then \
			echo "Push successful."; \
		else \
			echo "Push failed."; \
			kill $$PID; \
			exit 1; \
			fi; \
	done; \
	kill $$PID

clean:
	rm -f *.tgz
