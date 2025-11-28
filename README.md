# Kubernetes Security: AI-ready MLOps Template

Production-ready Kubernetes security baseline for MLOps workloads with RBAC, network isolation, disaster recovery, and chaos engineering.

## Architecture Principles

### Security Layers
1. **Identity & Access Control**: RBAC with least privilege
2. **Network Isolation**: Zero-trust network policies
3. **Workload Security**: Pod Security Standards + runtime protection
4. **Data Protection**: Encryption at rest/transit + sealed secrets
5. **Observability**: Audit logging + security monitoring
6. **Resilience**: Automated backup/restore + chaos validation

### MLOps-Specific Features
- GPU/CPU quota enforcement for training jobs
- Secure model serving with mTLS
- Automated artifact versioning with rollback capability
- Model drift detection with security alerts
- Isolated environments (dev/staging/prod)

## Project Structure

```
k8s-mlops-security/
├── infrastructure/       # Core K8s security configurations
├── workloads/           # ML training, serving, monitoring
├── disaster-recovery/   # Backup, restore, runbooks
├── chaos-engineering/   # Litmus chaos experiments
├── monitoring/          # Prometheus, Grafana, logging
└── ci-cd/              # Security scanning, policy validation
```

## Quick Start

### Prerequisites
- Kubernetes cluster 1.24+ (EKS/GKE/AKS/minikube)
- kubectl configured
- Helm 3.x
- (Optional) Terraform for cluster provisioning

### Installation

```bash
# 1. Setup cluster with security baseline
./scripts/setup-cluster.sh

# 2. Apply security policies
./scripts/apply-security-baseline.sh

# 3. Validate security configuration
./scripts/validate-security.sh

# 4. (Optional) Run chaos tests
./scripts/run-chaos-test.sh
```

## Security Baseline

### RBAC Roles
- **ml-engineer**: Training jobs, experiment tracking
- **data-scientist**: Read-only access to models and metrics
- **mlops-admin**: Full cluster management
- **model-service**: Service account for model serving

### Network Policies
- Default deny all ingress/egress
- Explicit allow rules for ML workloads
- Monitoring namespace communication
- External ingress only through ingress controller

### Pod Security Standards
- **Privileged**: Monitoring and system components
- **Baseline**: ML training jobs
- **Restricted**: Model serving deployments

## Disaster Recovery

### Backup Strategy
- Automated daily backups via Velero
- Retention: 7 daily, 4 weekly, 3 monthly
- Off-cluster storage (S3/GCS/Azure Blob)
- Encrypted backups with KMS

### Recovery Time Objectives (RTO)
- Dev environment: 4 hours
- Staging environment: 2 hours
- Production environment: 30 minutes

### Recovery Point Objectives (RPO)
- Configuration: 1 hour (continuous backup)
- Model artifacts: 15 minutes (versioned storage)
- Training data: 24 hours (external backup)

## Chaos Engineering

### Test Scenarios
1. **Pod failures**: Random pod deletion during training
2. **Node failures**: Node drain simulation
3. **Network issues**: Latency injection, packet loss
4. **Resource pressure**: Memory/CPU/disk stress
5. **Storage failures**: PV corruption simulation

### Validation Criteria
- Training job auto-restart within 2 minutes
- Model serving 99.9% availability during chaos
- Zero data loss during node failures
- Alerts triggered within 30 seconds

## Monitoring & Observability

### Metrics
- RBAC authorization attempts (success/failure)
- Network policy violations
- Pod security policy violations
- Backup success rate
- Chaos experiment results

### Dashboards
- Security overview
- RBAC audit trail
- Network policy enforcement
- Chaos experiment timeline

### Alerts
- Unauthorized access attempts
- Network policy violations
- Backup failures
- Abnormal resource usage

## Usage Examples

### Deploy ML Training Job
```bash
kubectl apply -f workloads/training/ml-training-job.yaml -n mlops-prod
```

### Deploy Model Serving
```bash
kubectl apply -f workloads/serving/model-deployment.yaml -n mlops-prod
```

### Run Chaos Experiment
```bash
kubectl apply -f chaos-engineering/test-scenarios/training-interruption.yaml
```

### Trigger Backup
```bash
velero backup create manual-backup-$(date +%Y%m%d-%H%M%S) \
  --include-namespaces mlops-prod
```

### Restore from Backup
```bash
velero restore create --from-backup <backup-name>
```

## Testing

```bash
# Unit tests (RBAC validation)
python tests/unit/rbac-tests.py

# Integration tests (network policies)
python tests/integration/network-policy-tests.py

# E2E tests (disaster recovery)
python tests/e2e/disaster-recovery-tests.py
```

## CI/CD Integration

GitHub Actions workflows:
- Security scanning (Trivy, Kubesec)
- Policy validation (OPA/Gatekeeper)
- Automated chaos tests on PR
- Backup validation tests

## Best Practices

### Security
- ✅ Always use service accounts, never user credentials
- ✅ Apply network policies before deploying workloads
- ✅ Use sealed secrets or external secrets operator
- ✅ Enable audit logging
- ✅ Regularly rotate credentials
- ❌ Never run pods as root
- ❌ Never use hostPath volumes
- ❌ Never disable security contexts

### MLOps
- ✅ Version all model artifacts
- ✅ Implement gradual rollout for model updates
- ✅ Monitor model performance and drift
- ✅ Automate backup of training checkpoints
- ✅ Test disaster recovery procedures monthly

### Operations
- ✅ Document incident response procedures
- ✅ Run chaos tests in non-prod weekly
- ✅ Validate backups weekly
- ✅ Review RBAC permissions quarterly
- ✅ Update security policies with CVE fixes

## Troubleshooting

### Common Issues

**RBAC Access Denied**
```bash
# Check user/service account permissions
kubectl auth can-i <verb> <resource> --as=<user> -n <namespace>
```

**Network Policy Blocking Traffic**
```bash
# Test connectivity
kubectl run -it --rm debug --image=nicolaka/netshoot -n <namespace> -- bash
```

**Backup Failures**
```bash
# Check Velero logs
kubectl logs -n velero deployment/velero
```

## Contributing

1. Follow security best practices
2. Add tests for new features
3. Update documentation
4. Run validation before PR

## License

MIT License - See LICENSE file

## Support

For issues and questions:
- GitHub Issues: [project-repo]/issues
- Documentation: docs/
- Runbooks: disaster-recovery/runbooks/

## References

- [Kubernetes Security Best Practices](https://kubernetes.io/docs/concepts/security/)
- [Pod Security Standards](https://kubernetes.io/docs/concepts/security/pod-security-standards/)
- [RBAC Documentation](https://kubernetes.io/docs/reference/access-authn-authz/rbac/)
- [Network Policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/)
- [Velero Documentation](https://velero.io/docs/)
- [LitmusChaos](https://litmuschaos.io/)