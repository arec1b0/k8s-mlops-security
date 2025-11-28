.PHONY: help setup validate deploy-security deploy-workloads backup restore chaos-test clean

# Variables
CLUSTER_NAME ?= mlops-cluster
NAMESPACE_DEV = mlops-dev
NAMESPACE_STAGING = mlops-staging
NAMESPACE_PROD = mlops-prod

help: ## Show this help message
	@echo 'Usage: make [target]'
	@echo ''
	@echo 'Available targets:'
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-20s\033[0m %s\n", $$1, $$2}'

setup: ## Setup cluster and install required components
	@echo "Setting up cluster..."
	./scripts/setup-cluster.sh
	@echo "Setup complete!"

create-namespaces: ## Create all namespaces
	@echo "Creating namespaces..."
	kubectl apply -f infrastructure/namespaces/
	@echo "Namespaces created!"

deploy-security: create-namespaces ## Deploy security baseline (RBAC, network policies, PSS)
	@echo "Deploying security baseline..."
	./scripts/apply-security-baseline.sh
	@echo "Security baseline deployed!"

validate: ## Validate security configuration
	@echo "Validating security configuration..."
	./scripts/validate-security.sh

deploy-rbac: ## Deploy RBAC configuration
	@echo "Deploying RBAC..."
	kubectl apply -f infrastructure/rbac/service-accounts/
	kubectl apply -f infrastructure/rbac/roles/
	kubectl apply -f infrastructure/rbac/bindings/
	@echo "RBAC deployed!"

deploy-network-policies: ## Deploy network policies
	@echo "Deploying network policies..."
	kubectl apply -f infrastructure/network-policies/
	@echo "Network policies deployed!"

deploy-security-policies: ## Deploy pod security policies and quotas
	@echo "Deploying security policies..."
	kubectl apply -f infrastructure/security-policies/
	@echo "Security policies deployed!"

deploy-workloads: ## Deploy ML workloads (training, serving, monitoring)
	@echo "Deploying workloads..."
	kubectl apply -f workloads/training/ -n $(NAMESPACE_PROD)
	kubectl apply -f workloads/serving/ -n $(NAMESPACE_PROD)
	kubectl apply -f workloads/monitoring/ -n $(NAMESPACE_PROD)
	@echo "Workloads deployed!"

install-velero: ## Install Velero for backup/restore
	@echo "Installing Velero..."
	kubectl apply -f disaster-recovery/backup/velero-install.yaml
	@echo "Velero installed!"

configure-backup: install-velero ## Configure backup schedule
	@echo "Configuring backup schedule..."
	kubectl apply -f disaster-recovery/backup/backup-schedule.yaml
	kubectl apply -f disaster-recovery/backup/backup-storage-location.yaml
	@echo "Backup configured!"

backup: ## Trigger manual backup
	@echo "Creating backup..."
	./scripts/backup-cluster.sh
	@echo "Backup complete!"

restore: ## Restore from latest backup
	@echo "Restoring from backup..."
	@read -p "Enter backup name: " backup_name; \
	velero restore create --from-backup $$backup_name
	@echo "Restore initiated!"

install-litmus: ## Install LitmusChaos for chaos engineering
	@echo "Installing LitmusChaos..."
	kubectl apply -f chaos-engineering/litmus/litmus-install.yaml
	@echo "LitmusChaos installed!"

chaos-test: ## Run chaos engineering tests
	@echo "Running chaos tests..."
	./scripts/run-chaos-test.sh
	@echo "Chaos tests complete!"

deploy-monitoring: ## Deploy Prometheus and Grafana
	@echo "Deploying monitoring stack..."
	kubectl apply -f monitoring/prometheus/
	kubectl apply -f monitoring/grafana/
	@echo "Monitoring deployed!"

test-unit: ## Run unit tests
	@echo "Running unit tests..."
	python tests/unit/rbac-tests.py

test-integration: ## Run integration tests
	@echo "Running integration tests..."
	python tests/integration/network-policy-tests.py

test-e2e: ## Run end-to-end tests
	@echo "Running E2E tests..."
	python tests/e2e/disaster-recovery-tests.py

test-all: test-unit test-integration test-e2e ## Run all tests

check-pods-dev: ## Check pod status in dev namespace
	kubectl get pods -n $(NAMESPACE_DEV)

check-pods-staging: ## Check pod status in staging namespace
	kubectl get pods -n $(NAMESPACE_STAGING)

check-pods-prod: ## Check pod status in prod namespace
	kubectl get pods -n $(NAMESPACE_PROD)

check-all-pods: ## Check pod status in all namespaces
	kubectl get pods -A

check-rbac: ## Check RBAC configuration
	kubectl get roles,rolebindings,clusterroles,clusterrolebindings -A

check-network-policies: ## Check network policies
	kubectl get networkpolicies -A

check-security: ## Check security policies and quotas
	kubectl get psp,resourcequotas,limitranges -A

logs-training: ## View training job logs
	kubectl logs -n $(NAMESPACE_PROD) -l app=ml-training --tail=100

logs-serving: ## View model serving logs
	kubectl logs -n $(NAMESPACE_PROD) -l app=model-serving --tail=100

logs-monitoring: ## View monitoring logs
	kubectl logs -n $(NAMESPACE_PROD) -l app=prometheus --tail=100

clean-workloads: ## Delete all workloads
	@echo "Deleting workloads..."
	kubectl delete -f workloads/training/ -n $(NAMESPACE_PROD) --ignore-not-found
	kubectl delete -f workloads/serving/ -n $(NAMESPACE_PROD) --ignore-not-found
	kubectl delete -f workloads/monitoring/ -n $(NAMESPACE_PROD) --ignore-not-found
	@echo "Workloads deleted!"

clean-security: ## Delete security configurations
	@echo "Deleting security configurations..."
	kubectl delete -f infrastructure/network-policies/ --ignore-not-found
	kubectl delete -f infrastructure/security-policies/ --ignore-not-found
	kubectl delete -f infrastructure/rbac/ --ignore-not-found
	@echo "Security configurations deleted!"

clean-namespaces: ## Delete all namespaces
	@echo "Deleting namespaces..."
	kubectl delete -f infrastructure/namespaces/ --ignore-not-found
	@echo "Namespaces deleted!"

clean-all: clean-workloads clean-security clean-namespaces ## Clean everything
	@echo "Cleanup complete!"

port-forward-grafana: ## Port forward Grafana
	kubectl port-forward -n $(NAMESPACE_PROD) svc/grafana 3000:3000

port-forward-prometheus: ## Port forward Prometheus
	kubectl port-forward -n $(NAMESPACE_PROD) svc/prometheus 9090:9090

describe-chaos: ## Describe chaos experiments
	kubectl get chaosengine,chaosexperiment,chaosresult -A

audit-rbac: ## Audit RBAC permissions
	@echo "Auditing RBAC..."
	kubectl auth can-i --list --as=system:serviceaccount:$(NAMESPACE_PROD):ml-training-sa -n $(NAMESPACE_PROD)

security-scan: ## Run security scans (requires trivy)
	@echo "Running security scans..."
	trivy k8s --report summary cluster

info: ## Display cluster information
	@echo "Cluster: $(CLUSTER_NAME)"
	@echo "Namespaces: $(NAMESPACE_DEV), $(NAMESPACE_STAGING), $(NAMESPACE_PROD)"
	@echo ""
	kubectl cluster-info
	@echo ""
	kubectl get nodes
	@echo ""
	kubectl get ns

version: ## Display versions
	@echo "kubectl version:"
	@kubectl version --short
	@echo ""
	@echo "Helm version:"
	@helm version --short