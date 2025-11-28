#!/bin/bash

# Kubernetes Security: MLOps Cluster Setup Script
# This script initializes a Kubernetes cluster with security baseline

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Configuration
CLUSTER_NAME="${CLUSTER_NAME:-mlops-cluster}"
CLOUD_PROVIDER="${CLOUD_PROVIDER:-local}" # local, aws, gcp, azure
KUBERNETES_VERSION="${KUBERNETES_VERSION:-1.28}"

log_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

check_prerequisites() {
    log_info "Checking prerequisites..."
    
    # Check kubectl
    if ! command -v kubectl &> /dev/null; then
        log_error "kubectl not found. Please install kubectl."
        exit 1
    fi
    
    # Check helm
    if ! command -v helm &> /dev/null; then
        log_error "helm not found. Please install Helm 3.x."
        exit 1
    fi
    
    # Check cluster connectivity
    if ! kubectl cluster-info &> /dev/null; then
        log_error "Cannot connect to Kubernetes cluster. Please configure kubectl."
        exit 1
    fi
    
    log_info "Prerequisites check passed!"
}

create_namespaces() {
    log_info "Creating namespaces..."
    kubectl apply -f infrastructure/namespaces/
    log_info "Namespaces created successfully!"
}

install_cert_manager() {
    log_info "Installing cert-manager for TLS certificate management..."
    
    # Check if cert-manager is already installed
    if kubectl get namespace cert-manager &> /dev/null; then
        log_warn "cert-manager namespace already exists, skipping installation."
        return 0
    fi
    
    # Install cert-manager CRDs
    kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.13.0/cert-manager.crds.yaml
    
    # Add Jetstack Helm repository
    helm repo add jetstack https://charts.jetstack.io
    helm repo update
    
    # Install cert-manager
    helm install cert-manager jetstack/cert-manager \
        --namespace cert-manager \
        --create-namespace \
        --version v1.13.0 \
        --set installCRDs=false \
        --wait
    
    log_info "cert-manager installed successfully!"
}

install_sealed_secrets() {
    log_info "Installing Sealed Secrets for secret management..."
    
    # Check if sealed-secrets is already installed
    if kubectl get namespace sealed-secrets &> /dev/null; then
        log_warn "sealed-secrets namespace already exists, skipping installation."
        return 0
    fi
    
    # Install Sealed Secrets controller
    kubectl apply -f https://github.com/bitnami-labs/sealed-secrets/releases/download/v0.24.0/controller.yaml
    
    # Wait for controller to be ready
    kubectl wait --for=condition=available --timeout=300s \
        deployment/sealed-secrets-controller -n kube-system
    
    log_info "Sealed Secrets installed successfully!"
}

install_metrics_server() {
    log_info "Installing Metrics Server for resource metrics..."
    
    # Check if metrics-server is already installed
    if kubectl get deployment metrics-server -n kube-system &> /dev/null; then
        log_warn "metrics-server already exists, skipping installation."
        return 0
    fi
    
    # Install Metrics Server
    kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
    
    # Patch for local development (allows insecure TLS)
    if [ "$CLOUD_PROVIDER" = "local" ]; then
        kubectl patch deployment metrics-server -n kube-system --type='json' \
            -p='[{"op": "add", "path": "/spec/template/spec/containers/0/args/-", "value": "--kubelet-insecure-tls"}]'
    fi
    
    log_info "Metrics Server installed successfully!"
}

setup_audit_logging() {
    log_info "Configuring audit logging..."
    
    # This is a placeholder - actual implementation depends on cloud provider
    # For production, enable audit logging at the cluster level
    
    case $CLOUD_PROVIDER in
        aws)
            log_warn "For EKS, enable audit logging via AWS CloudWatch."
            log_warn "Run: aws eks update-cluster-config --name $CLUSTER_NAME --logging '{\"clusterLogging\":[{\"types\":[\"api\",\"audit\",\"authenticator\"],\"enabled\":true}]}'"
            ;;
        gcp)
            log_warn "For GKE, audit logging is enabled by default in Cloud Logging."
            ;;
        azure)
            log_warn "For AKS, enable diagnostic settings via Azure Monitor."
            ;;
        local)
            log_warn "For local clusters, configure kube-apiserver with --audit-log-path."
            ;;
    esac
}

verify_installation() {
    log_info "Verifying installation..."
    
    # Check namespaces
    log_info "Checking namespaces..."
    kubectl get namespaces mlops-dev mlops-staging mlops-prod
    
    # Check cert-manager
    log_info "Checking cert-manager..."
    kubectl get pods -n cert-manager
    
    # Check sealed-secrets
    log_info "Checking sealed-secrets..."
    kubectl get pods -n kube-system -l name=sealed-secrets-controller
    
    # Check metrics-server
    log_info "Checking metrics-server..."
    kubectl get deployment metrics-server -n kube-system
    
    log_info "Verification complete!"
}

display_next_steps() {
    log_info "=========================================="
    log_info "Cluster setup complete!"
    log_info "=========================================="
    echo ""
    echo "Next steps:"
    echo "1. Deploy security baseline: make deploy-security"
    echo "2. Validate security configuration: make validate"
    echo "3. Install Velero for backups: make configure-backup"
    echo "4. Install LitmusChaos: make install-litmus"
    echo "5. Deploy monitoring: make deploy-monitoring"
    echo ""
    echo "For manual steps:"
    echo "- Deploy RBAC: make deploy-rbac"
    echo "- Deploy network policies: make deploy-network-policies"
    echo "- Deploy workloads: make deploy-workloads"
    echo ""
}

main() {
    log_info "Starting Kubernetes MLOps cluster setup..."
    log_info "Cluster: $CLUSTER_NAME"
    log_info "Cloud Provider: $CLOUD_PROVIDER"
    
    check_prerequisites
    create_namespaces
    install_cert_manager
    install_sealed_secrets
    install_metrics_server
    setup_audit_logging
    verify_installation
    display_next_steps
    
    log_info "Setup script completed successfully!"
}

# Run main function
main
