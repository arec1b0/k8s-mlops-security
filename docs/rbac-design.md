# RBAC Design for MLOps on Kubernetes

## Overview

This document describes the Role-Based Access Control (RBAC) architecture for the MLOps platform. The design follows the **principle of least privilege**, ensuring that each persona and workload has only the minimum permissions required to perform their tasks.

## Security Principles

### 1. Least Privilege
- Service accounts have minimal permissions
- Users receive role-based access tied to their job function
- Production environments have stricter controls than dev/staging

### 2. Separation of Duties
- Data Scientists: Read-only access to models and metrics
- ML Engineers: Can create and manage training jobs
- MLOps Admins: Full namespace administration
- Service Accounts: Minimal runtime permissions

### 3. Defense in Depth
- Namespace isolation
- Network policies (separate layer)
- Pod Security Standards (separate layer)
- RBAC as identity/authorization layer

### 4. Auditability
- All RBAC changes are version-controlled
- Kubernetes audit logs capture authorization decisions
- Regular RBAC permission reviews

## Personas and Roles

### ML Engineer
**Purpose**: Create and manage ML training jobs, experiments, and artifacts

**Permissions by Environment**:

**Production (mlops-prod)**:
- ✅ Create/manage Jobs and CronJobs
- ✅ Create/delete Pods (training)
- ✅ Execute into Pods (debugging)
- ✅ Create/update ConfigMaps (training configs)
- ✅ Read Secrets (for credentials)
- ✅ Manage PVCs (datasets, artifacts)
- ✅ Create Services (TensorBoard, metrics)
- ✅ Read Events (debugging)
- ✅ Create/manage StatefulSets (distributed training)
- ✅ Update Deployments (A/B testing)
- ✅ Create HPAs (serving optimization)
- ❌ Delete Deployments in production
- ❌ Modify RBAC
- ❌ Access Secrets in other namespaces

**Staging (mlops-staging)**:
- ✅ All production permissions
- ✅ Delete Deployments

**Dev (mlops-dev)**:
- ✅ Full permissions (wildcard `*`)
- ❌ Still cannot modify RBAC

### Data Scientist
**Purpose**: Read-only access to models, metrics, and experiment results

**Permissions by Environment**:

**Production (mlops-prod)**:
- ✅ Read Pods, Jobs, CronJobs
- ✅ Read Pod logs
- ✅ Read ConfigMaps
- ✅ Read PVCs (datasets)
- ✅ Read Services (endpoints)
- ✅ Read Deployments, StatefulSets
- ✅ Read HPAs
- ❌ Create/modify any resources
- ❌ Read Secrets
- ❌ Execute into Pods

**Staging (mlops-staging)**:
- Same as production

**Dev (mlops-dev)**:
- ✅ All read permissions from prod
- ✅ Create Jobs (experimentation)
- ✅ Create/update ConfigMaps
- ❌ Still cannot read Secrets
- ❌ Cannot modify Deployments

### MLOps Admin
**Purpose**: Full namespace administration and infrastructure management

**Permissions (All Environments)**:
- ✅ Full control over all workloads (Deployments, Jobs, Pods, etc.)
- ✅ Full control over networking (Services, Ingresses, NetworkPolicies)
- ✅ Full control over autoscaling (HPAs, VPAs)
- ✅ Manage RBAC within namespace (Roles, RoleBindings)
- ✅ Manage policies (ResourceQuotas, LimitRanges, PodSecurityPolicies)
- ❌ Cannot access cluster-wide resources without ClusterRole
- ❌ Cannot modify other namespaces

### Model Service (Service Account)
**Purpose**: Runtime permissions for model serving pods

**Permissions (All Environments)**:
- ✅ Read own Pod information
- ✅ Read ConfigMaps (model configuration)
- ✅ Read Secrets (model registry credentials)
- ✅ Read Services/Endpoints (service discovery)
- ✅ Read PVCs (model artifacts)
- ❌ Create/modify any resources
- ❌ List all Pods (only own pod)

### ML Training Job (Service Account)
**Purpose**: Runtime permissions for training jobs

**ClusterRole Permissions** (for distributed training):
- ✅ Read Pods across namespaces (coordination)
- ✅ Read Services/Endpoints (inter-pod communication)
- ✅ Read ConfigMaps (training config)
- ❌ Modify any resources

**Namespace Role Permissions**:
- Same as ML Engineer role (inherited via RoleBinding)

### Monitoring (Service Account)
**Purpose**: Cross-namespace metrics collection for Prometheus/Grafana

**ClusterRole Permissions**:
- ✅ Read Nodes and metrics
- ✅ Read all Services/Endpoints
- ✅ Read all Pods
- ✅ Read all Namespaces
- ✅ Read ConfigMaps (for configuration)
- ✅ Read Ingresses
- ✅ Access /metrics endpoints
- ❌ Modify any resources

## RBAC Matrix

| Resource | Data Scientist (Prod) | ML Engineer (Prod) | MLOps Admin | Model Service SA | Training Job SA |
|----------|----------------------|-------------------|-------------|-----------------|----------------|
| Pods | Read | CRUD | CRUD | Read (own) | CRUD |
| Jobs | Read | CRUD | CRUD | - | CRUD |
| ConfigMaps | Read | CRUD | CRUD | Read | Read |
| Secrets | ❌ | Read | CRUD | Read | - |
| PVCs | Read | CRUD | CRUD | Read | CRUD |
| Services | Read | CRUD | CRUD | Read | CRUD |
| Deployments | Read | Update | CRUD | - | Update |
| StatefulSets | Read | CRUD | CRUD | - | CRUD |
| HPAs | Read | CRUD | CRUD | - | CRUD |
| NetworkPolicies | - | - | CRUD | - | - |
| Roles/RoleBindings | - | - | CRUD | - | - |

## Service Account to Role Mapping

```
ml-training-sa (all namespaces)
  └─ RoleBinding → ml-engineer-role (namespace-scoped)
  └─ ClusterRoleBinding → ml-training-job-clusterrole (cluster-scoped)

model-serving-sa (all namespaces)
  └─ RoleBinding → model-service-role (namespace-scoped)

monitoring-sa (all namespaces)
  └─ ClusterRoleBinding → prometheus-monitoring-clusterrole
  └─ ClusterRoleBinding → grafana-viewer-clusterrole
```

## User Group to Role Mapping (Example)

```
ml-engineers@company.com
  └─ RoleBinding → ml-engineer-role (mlops-prod, mlops-staging, mlops-dev)

data-scientists@company.com
  └─ RoleBinding → data-scientist-role (mlops-prod, mlops-staging, mlops-dev)

mlops-admins@company.com
  └─ RoleBinding → mlops-admin-role (mlops-prod, mlops-staging, mlops-dev)

security-team@company.com
  └─ ClusterRoleBinding → view (read-only cluster-wide)
```

## Testing RBAC

### Test as Service Account
```bash
# Check what ml-training-sa can do in mlops-prod
kubectl auth can-i --list \
  --as=system:serviceaccount:mlops-prod:ml-training-sa \
  -n mlops-prod

# Test specific action
kubectl auth can-i create jobs \
  --as=system:serviceaccount:mlops-prod:ml-training-sa \
  -n mlops-prod
```

### Test as User
```bash
# Check what a user can do (requires user authentication)
kubectl auth can-i --list --as=user@company.com -n mlops-prod

# Test specific action
kubectl auth can-i delete deployments \
  --as=user@company.com \
  -n mlops-prod
```

### Impersonate Service Account (for debugging)
```bash
# Run command as service account
kubectl get pods \
  --as=system:serviceaccount:mlops-prod:ml-training-sa \
  -n mlops-prod
```

## Common RBAC Scenarios

### Scenario 1: ML Engineer Deploys Training Job
```bash
# ML Engineer creates a Job
kubectl apply -f training-job.yaml -n mlops-prod

# Job pod uses ml-training-sa service account
# Service account has permissions to:
# - Read ConfigMaps (training config)
# - Read Secrets (dataset credentials)
# - Create PVCs (checkpoints)
```

### Scenario 2: Data Scientist Views Experiment Results
```bash
# Data Scientist queries pod logs
kubectl logs <training-pod> -n mlops-prod

# Data Scientist views model serving deployment
kubectl get deployment model-serving -n mlops-prod -o yaml

# Data Scientist CANNOT create resources
kubectl create job test-job --image=busybox -n mlops-prod
# Error: User lacks create permission
```

### Scenario 3: Model Serving Accesses Artifacts
```bash
# Model serving pod runs with model-serving-sa
# At runtime, pod can:
# - Read ConfigMap for model version
# - Read Secret for S3/GCS credentials
# - Mount PVC for model files
```

### Scenario 4: Prometheus Scrapes Metrics
```bash
# Prometheus pod runs with monitoring-sa
# ClusterRole allows:
# - List all pods in all namespaces
# - Scrape /metrics endpoints
# - Discover services via endpoints
```

## Security Best Practices

### DO ✅
- Use service accounts for all workloads (never user credentials)
- Apply least privilege principle
- Regularly audit RBAC permissions
- Use separate service accounts per workload type
- Version control all RBAC manifests
- Test RBAC changes in dev before production
- Use Groups for user management (not individual users)

### DON'T ❌
- Grant wildcard `*` permissions in production service accounts
- Use cluster-admin role for regular operations
- Share service accounts across different workload types
- Hardcode user names in RoleBindings
- Grant write access to Secrets unless absolutely necessary
- Use `automountServiceAccountToken: true` if not needed

## Troubleshooting

### Issue: "User X cannot perform action Y"
```bash
# 1. Check user's permissions
kubectl auth can-i <verb> <resource> --as=<user> -n <namespace>

# 2. Check RoleBindings
kubectl get rolebindings -n <namespace> -o yaml | grep -A 10 <user>

# 3. Check ClusterRoleBindings
kubectl get clusterrolebindings -o yaml | grep -A 10 <user>

# 4. Describe the role
kubectl describe role <role-name> -n <namespace>
```

### Issue: "Service Account lacks permissions"
```bash
# 1. Find service account's roles
kubectl get rolebindings -n <namespace> -o json | \
  jq '.items[] | select(.subjects[].name=="<sa-name>")'

# 2. Check what SA can do
kubectl auth can-i --list \
  --as=system:serviceaccount:<namespace>:<sa-name> \
  -n <namespace>

# 3. Test specific permission
kubectl auth can-i <verb> <resource> \
  --as=system:serviceaccount:<namespace>:<sa-name> \
  -n <namespace>
```

## RBAC Review Checklist

Monthly review:
- [ ] Audit unused service accounts (delete if not in use)
- [ ] Review service account permissions (remove unnecessary verbs)
- [ ] Check for overly permissive bindings (wildcard `*`)
- [ ] Verify production restrictions are enforced
- [ ] Update documentation for role changes
- [ ] Test RBAC changes in dev environment
- [ ] Review Kubernetes audit logs for denied requests

## Integration with Identity Providers

### AWS EKS with IAM
```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: aws-auth
  namespace: kube-system
data:
  mapRoles: |
    - rolearn: arn:aws:iam::123456789012:role/MLEngineerRole
      username: ml-engineer
      groups:
        - ml-engineers
```

### GKE with Google Workspace
```bash
gcloud container clusters update mlops-cluster \
  --enable-google-cloud-access \
  --workload-pool=project-id.svc.id.goog
```

### AKS with Azure AD
```bash
az aks update \
  --resource-group mlops-rg \
  --name mlops-cluster \
  --enable-aad \
  --aad-admin-group-object-ids <group-id>
```

## References

- [Kubernetes RBAC Documentation](https://kubernetes.io/docs/reference/access-authn-authz/rbac/)
- [Using RBAC Authorization](https://kubernetes.io/docs/reference/access-authn-authz/rbac/)
- [Service Account Tokens](https://kubernetes.io/docs/tasks/configure-pod-container/configure-service-account/)
