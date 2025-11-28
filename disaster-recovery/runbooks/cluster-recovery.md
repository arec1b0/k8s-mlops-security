# Cluster Recovery Runbook

## Overview

This runbook provides procedures for recovering from catastrophic cluster failures, including:
- Complete cluster loss
- Control plane failure
- Multi-node failure
- Disaster recovery site activation

## Disaster Scenarios

### Scenario 1: Complete Cluster Loss

#### Symptoms
- Cannot connect to cluster API
- All nodes unreachable
- Cloud provider infrastructure failure
- Data center outage

#### Recovery Strategy

**RTO Target**: 2 hours for production cluster

**Recovery Steps:**

##### Phase 1: Assessment (0-15 minutes)

**Step 1: Verify Outage Scope**
```bash
# Test cluster connectivity
kubectl cluster-info
# Expected: Connection timeout or refused

# Check cloud provider status
# AWS: https://status.aws.amazon.com
# GCP: https://status.cloud.google.com
# Azure: https://status.azure.com

# Ping nodes directly (if accessible)
for node in node1 node2 node3; do
  ping -c 3 $node
done
```

**Step 2: Declare Disaster**
```bash
# Activate incident response
# 1. Page all senior engineers
# 2. Create war room: Zoom/Slack/Teams
# 3. Notify stakeholders
# 4. Activate DR procedures

# Document decision
cat > /tmp/dr-declaration.txt <<EOF
Disaster Declaration: $(date)
Reason: Complete cluster loss - $(hostname)
Authorized by: [NAME]
DR Site: [LOCATION]
Estimated Recovery: 2 hours
EOF
```

**Step 3: Assess Backup Status**
```bash
# Check latest successful backup (from monitoring/logs)
# Expected: Daily backup within last 24 hours

# Verify backup storage accessibility
aws s3 ls s3://mlops-velero-backups/kubernetes/ --recursive | tail -20

# List available backups
velero backup get --kubeconfig=/path/to/dr-kubeconfig

# Check backup completeness
velero backup describe mlops-prod-full-daily-20241128020000 \
  --kubeconfig=/path/to/dr-kubeconfig
```

##### Phase 2: DR Cluster Activation (15-45 minutes)

**Step 1: Provision New Cluster**

**Option A: Terraform (Infrastructure as Code)**
```bash
cd ci-cd/terraform/

# Initialize Terraform
terraform init

# Select DR region workspace
terraform workspace select dr-us-east-1

# Review plan
terraform plan -var="cluster_name=mlops-dr-cluster" \
               -var="node_count=10" \
               -var="instance_type=m5.2xlarge"

# Apply (auto-approve in emergency)
terraform apply -auto-approve \
  -var="cluster_name=mlops-dr-cluster" \
  -var="node_count=10"

# Get kubeconfig
aws eks update-kubeconfig --name mlops-dr-cluster --region us-east-1
```

**Option B: Managed Kubernetes (Manual)**

**AWS EKS:**
```bash
# Create EKS cluster
eksctl create cluster \
  --name mlops-dr-cluster \
  --region us-east-1 \
  --nodegroup-name standard-workers \
  --node-type m5.2xlarge \
  --nodes 10 \
  --nodes-min 5 \
  --nodes-max 20 \
  --managed

# Get credentials
aws eks update-kubeconfig --name mlops-dr-cluster --region us-east-1
```

**GCP GKE:**
```bash
# Create GKE cluster
gcloud container clusters create mlops-dr-cluster \
  --region us-central1 \
  --num-nodes 10 \
  --machine-type n1-standard-8 \
  --disk-size 100 \
  --enable-autoscaling \
  --min-nodes 5 \
  --max-nodes 20

# Get credentials
gcloud container clusters get-credentials mlops-dr-cluster --region us-central1
```

**Azure AKS:**
```bash
# Create resource group
az group create --name mlops-dr-rg --location eastus

# Create AKS cluster
az aks create \
  --resource-group mlops-dr-rg \
  --name mlops-dr-cluster \
  --node-count 10 \
  --node-vm-size Standard_D8s_v3 \
  --enable-cluster-autoscaler \
  --min-count 5 \
  --max-count 20

# Get credentials
az aks get-credentials --resource-group mlops-dr-rg --name mlops-dr-cluster
```

**Step 2: Install Core Components**
```bash
# Set context to DR cluster
kubectl config use-context mlops-dr-cluster

# Install Velero
kubectl apply -f disaster-recovery/backup/velero-install.yaml

# Wait for Velero to be ready
kubectl wait --for=condition=available --timeout=300s \
  deployment/velero -n velero

# Install cert-manager
kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.13.0/cert-manager.yaml

# Install metrics-server
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml

# Install ingress-controller
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/main/deploy/static/provider/cloud/deploy.yaml
```

**Step 3: Configure Backup Storage Location**
```bash
# Apply backup storage location (pointing to existing backups)
kubectl apply -f disaster-recovery/backup/backup-storage-location.yaml

# Verify Velero can access backups
velero backup get

# Expected output: List of existing backups from failed cluster
```

##### Phase 3: Restore from Backup (45-90 minutes)

**Step 1: Restore Cluster-Level Resources**
```bash
# Restore namespaces, RBAC, CRDs
velero restore create cluster-resources-restore \
  --from-backup cluster-resources-daily-20241128010000 \
  --include-cluster-resources=true

# Monitor restore
velero restore describe cluster-resources-restore

# Wait for completion
velero restore logs cluster-resources-restore
```

**Step 2: Restore Production Namespace**
```bash
# Restore full production environment
velero restore create mlops-prod-full-restore \
  --from-backup mlops-prod-full-daily-20241128020000 \
  --restore-volumes=true

# Monitor progress
watch velero restore get mlops-prod-full-restore

# Check restored resources
kubectl get all -n mlops-prod
```

**Step 3: Restore Staging and Dev**
```bash
# Restore staging
velero restore create mlops-staging-restore \
  --from-backup mlops-staging-daily-20241128030000

# Restore dev
velero restore create mlops-dev-restore \
  --from-backup mlops-dev-daily-20241128040000
```

**Step 4: Restore Monitoring Stack**
```bash
# Restore Prometheus, Grafana, AlertManager
velero restore create monitoring-restore \
  --from-backup mlops-prod-full-daily-20241128020000 \
  --include-resources deployment,service,configmap,pvc \
  --selector component=monitoring

# Wait for Prometheus to be ready
kubectl wait --for=condition=available --timeout=600s \
  deployment/prometheus -n mlops-prod
```

##### Phase 4: Validation & Verification (90-105 minutes)

**Step 1: Run Automated Tests**
```bash
# Apply validation job
kubectl apply -f disaster-recovery/restore/validation-tests.yaml

# Monitor validation
kubectl logs -f job/restore-validation -n velero

# Expected: All tests PASS
```

**Step 2: Manual Verification Checklist**
```bash
# 1. Check all namespaces exist
kubectl get namespaces | grep mlops

# 2. Verify all pods are running
kubectl get pods -A | grep -v Running | grep -v Completed

# 3. Check PVCs are bound
kubectl get pvc -A | grep -v Bound

# 4. Verify services have endpoints
kubectl get endpoints -n mlops-prod

# 5. Test DNS resolution
kubectl run -it --rm debug --image=nicolaka/netshoot -- \
  nslookup kubernetes.default.svc.cluster.local

# 6. Check network policies
kubectl get networkpolicies -A

# 7. Verify RBAC
kubectl auth can-i --list --as=system:serviceaccount:mlops-prod:ml-training-sa -n mlops-prod

# 8. Test ingress
curl -k https://$(kubectl get ingress fraud-detection-ingress -n mlops-prod -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')/health

# 9. Verify secrets exist
kubectl get secrets -n mlops-prod | grep -v "service-account-token"

# 10. Check resource quotas
kubectl get resourcequotas -n mlops-prod
```

**Step 3: Application-Level Tests**
```bash
# Test model serving
curl -X POST https://fraud-detection.example.com/predict \
  -H "Content-Type: application/json" \
  -d '{
    "transaction_amount": 150.00,
    "merchant_id": "12345",
    "customer_id": "67890"
  }'

# Expected: 200 OK with prediction response

# Test training job
kubectl apply -f workloads/training/ml-training-job.yaml -n mlops-prod

# Monitor training job
kubectl get jobs -n mlops-prod -w

# Check metrics
# Grafana: Verify dashboards are populating
# Prometheus: Check targets are being scraped
```

**Step 4: Performance Validation**
```bash
# Check resource utilization
kubectl top nodes
kubectl top pods -n mlops-prod

# Verify autoscaling works
kubectl get hpa -n mlops-prod

# Check persistent volume performance
kubectl exec -n mlops-prod deployment/fraud-detection-serving -- \
  dd if=/dev/zero of=/models/test bs=1M count=100

# Measure model serving latency
ab -n 1000 -c 10 -p predict-request.json -T application/json \
  https://fraud-detection.example.com/predict
```

##### Phase 5: DNS & Traffic Cutover (105-120 minutes)

**Step 1: Update DNS Records**

**Route53 (AWS):**
```bash
# Get new load balancer hostname
NEW_LB=$(kubectl get ingress fraud-detection-ingress -n mlops-prod \
  -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')

# Update Route53 record
aws route53 change-resource-record-sets \
  --hosted-zone-id Z1234567890ABC \
  --change-batch '{
    "Changes": [{
      "Action": "UPSERT",
      "ResourceRecordSet": {
        "Name": "fraud-detection.example.com",
        "Type": "CNAME",
        "TTL": 60,
        "ResourceRecords": [{"Value": "'$NEW_LB'"}]
      }
    }]
  }'

# Verify DNS propagation
dig fraud-detection.example.com
```

**CloudFlare:**
```bash
# Update DNS via API
curl -X PUT "https://api.cloudflare.com/client/v4/zones/{zone_id}/dns_records/{record_id}" \
  -H "Authorization: Bearer ${CF_API_TOKEN}" \
  -H "Content-Type: application/json" \
  --data '{
    "type": "CNAME",
    "name": "fraud-detection",
    "content": "'$NEW_LB'",
    "ttl": 60,
    "proxied": true
  }'
```

**Step 2: Verify Traffic Flow**
```bash
# Monitor ingress traffic
kubectl logs -n ingress-nginx deployment/ingress-nginx-controller -f

# Check request metrics
kubectl exec -n mlops-prod deployment/prometheus -- \
  promtool query instant 'rate(http_requests_total[5m])'

# Verify end-to-end
for i in {1..10}; do
  curl -s -w "\n%{http_code} - %{time_total}s\n" \
    -X POST https://fraud-detection.example.com/predict \
    -H "Content-Type: application/json" \
    -d '{"transaction_amount": 150.00}'
done
```

**Step 3: Update Status Page**
```bash
# Update incident status
# Statuspage.io: "Services restored on DR cluster"

# Internal communication
# Slack: Post in #general "Production services restored. Monitoring for issues."

# Customer communication
# Email: "Service restoration complete. All systems operational."
```

##### Phase 6: Post-Recovery Monitoring (2+ hours)

**Step 1: Enhanced Monitoring**
```bash
# Create monitoring dashboard for DR cluster
kubectl apply -f - <<EOF
apiVersion: v1
kind: ConfigMap
metadata:
  name: dr-recovery-dashboard
  namespace: mlops-prod
data:
  dashboard.json: |
    {
      "dashboard": {
        "title": "DR Recovery Monitoring",
        "panels": [
          {"title": "Request Rate", "targets": ["rate(http_requests_total[5m])"]},
          {"title": "Error Rate", "targets": ["rate(http_errors_total[5m])"]},
          {"title": "Latency p95", "targets": ["histogram_quantile(0.95, http_request_duration_seconds)"]},
          {"title": "Pod Restarts", "targets": ["kube_pod_container_status_restarts_total"]}
        ]
      }
    }
EOF
```

**Step 2: Set Up Alerts**
```bash
# Create temporary alerts for DR cluster
kubectl apply -f - <<EOF
apiVersion: v1
kind: ConfigMap
metadata:
  name: dr-recovery-alerts
  namespace: mlops-prod
data:
  alerts.yaml: |
    groups:
    - name: dr_recovery
      interval: 30s
      rules:
      - alert: HighErrorRate
        expr: rate(http_errors_total[5m]) > 0.01
        for: 5m
        annotations:
          summary: "High error rate on DR cluster"
      
      - alert: PodCrashLoop
        expr: rate(kube_pod_container_status_restarts_total[15m]) > 0
        for: 5m
        annotations:
          summary: "Pod crash loop detected on DR cluster"
      
      - alert: HighLatency
        expr: histogram_quantile(0.95, http_request_duration_seconds) > 1
        for: 10m
        annotations:
          summary: "High latency on DR cluster"
EOF
```

**Step 3: Watch for Issues**
```bash
# Monitor for 24-48 hours
watch -n 30 'kubectl get pods -A | grep -v Running'

# Check logs for errors
kubectl logs -n mlops-prod --all-containers=true --since=1h | grep -i error

# Monitor metrics
# Set up on-call rotation with enhanced alerting
```

### Scenario 2: Control Plane Failure

#### Symptoms
- API server unresponsive
- etcd corruption
- Certificate expiration
- Controller manager failure

#### Recovery Procedure

**Step 1: Diagnose Control Plane Issue**
```bash
# Check control plane components
kubectl get componentstatuses

# Check API server
kubectl logs -n kube-system kube-apiserver-master-1

# Check etcd
kubectl logs -n kube-system etcd-master-1

# Check controller manager
kubectl logs -n kube-system kube-controller-manager-master-1

# Check scheduler
kubectl logs -n kube-system kube-scheduler-master-1
```

**Step 2: etcd Recovery**

**Option A: Restore from etcd Snapshot**
```bash
# SSH to master node
ssh master-node-1

# Stop API server
sudo systemctl stop kube-apiserver

# Restore etcd from snapshot
ETCDCTL_API=3 etcdctl snapshot restore /var/lib/etcd-backup/snapshot-20241128.db \
  --data-dir /var/lib/etcd-restored \
  --name master-1 \
  --initial-cluster master-1=https://10.0.0.1:2380 \
  --initial-advertise-peer-urls https://10.0.0.1:2380

# Update etcd config to use restored data
sudo mv /var/lib/etcd /var/lib/etcd-old
sudo mv /var/lib/etcd-restored /var/lib/etcd

# Restart etcd
sudo systemctl restart etcd

# Verify etcd health
ETCDCTL_API=3 etcdctl --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt \
  --cert=/etc/kubernetes/pki/etcd/server.crt \
  --key=/etc/kubernetes/pki/etcd/server.key \
  endpoint health

# Restart API server
sudo systemctl start kube-apiserver
```

**Option B: Rebuild etcd Cluster**
```bash
# For multi-master setup
# On each master node:

# Remove old etcd member
ETCDCTL_API=3 etcdctl member remove <member-id>

# Add new member
ETCDCTL_API=3 etcdctl member add master-1 \
  --peer-urls=https://10.0.0.1:2380

# Start etcd with --initial-cluster-state=existing
```

**Step 3: Certificate Renewal**
```bash
# Check certificate expiration
kubeadm certs check-expiration

# Renew all certificates
kubeadm certs renew all

# Restart control plane pods
kubectl -n kube-system delete pod -l component=kube-apiserver
kubectl -n kube-system delete pod -l component=kube-controller-manager
kubectl -n kube-system delete pod -l component=kube-scheduler
```

**Step 4: Verify Control Plane**
```bash
# Check all components
kubectl get componentstatuses

# Verify API server
kubectl get --raw /healthz

# Check nodes
kubectl get nodes

# Test creating resource
kubectl run test --image=nginx --rm -it -- /bin/bash
```

### Scenario 3: Multi-Node Failure

#### Symptoms
- Multiple nodes NotReady
- Widespread pod evictions
- Cluster instability

#### Recovery Procedure

**Step 1: Assess Node Failure Scope**
```bash
# List failed nodes
kubectl get nodes | grep NotReady

# Check node conditions
kubectl describe nodes | grep -A 10 Conditions

# Check cloud provider for infrastructure issues
# AWS: EC2 instance status
# GCP: Compute Engine status
# Azure: VM status
```

**Step 2: Cordon Healthy Nodes (Prevent Further Scheduling)**
```bash
# Cordon all healthy nodes temporarily
kubectl get nodes -o name | grep -v NotReady | xargs kubectl cordon

# This prevents new pods from being scheduled during recovery
```

**Step 3: Drain Failed Nodes**
```bash
# Get list of failed nodes
FAILED_NODES=$(kubectl get nodes -o json | jq -r '.items[] | select(.status.conditions[] | select(.type=="Ready" and .status!="True")) | .metadata.name')

# Drain each failed node
for node in $FAILED_NODES; do
  kubectl drain $node --ignore-daemonsets --delete-emptydir-data --force
done
```

**Step 4: Replace Nodes**

**Auto Scaling Group (AWS):**
```bash
# Terminate unhealthy instances
for node in $FAILED_NODES; do
  INSTANCE_ID=$(aws ec2 describe-instances \
    --filters "Name=private-dns-name,Values=$node" \
    --query 'Reservations[0].Instances[0].InstanceId' \
    --output text)
  
  aws ec2 terminate-instances --instance-ids $INSTANCE_ID
done

# ASG will automatically launch replacements
# Wait for new nodes to join
watch kubectl get nodes
```

**Manual Node Replacement:**
```bash
# Provision new nodes
# (use same procedure as cluster creation)

# Wait for nodes to join
kubectl get nodes -w

# Verify new nodes are Ready
kubectl get nodes | grep Ready
```

**Step 5: Uncordon Nodes**
```bash
# Uncordon all nodes
kubectl get nodes -o name | xargs kubectl uncordon

# Verify pods are rescheduling
kubectl get pods -A -o wide
```

**Step 6: Rebalance Workloads**
```bash
# Trigger rolling restart to redistribute pods
kubectl rollout restart deployment -n mlops-prod

# Check pod distribution
kubectl get pods -n mlops-prod -o wide | \
  awk '{print $7}' | sort | uniq -c
```

### Scenario 4: Network Partition

#### Symptoms
- Nodes can't communicate
- Split-brain scenarios
- etcd quorum loss

#### Recovery Procedure

**Step 1: Identify Network Partition**
```bash
# Check node connectivity
for node in $(kubectl get nodes -o name); do
  kubectl debug $node -it --image=nicolaka/netshoot -- \
    ping -c 3 api-server-ip
done

# Check inter-node communication
kubectl get nodes -o json | jq -r '.items[].status.addresses[] | select(.type=="InternalIP") | .address' | \
  while read ip; do
    kubectl run test-$RANDOM --image=nicolaka/netshoot --rm -it -- ping -c 3 $ip
  done
```

**Step 2: Restore Network Connectivity**
```bash
# Check network plugin (Calico/Cilium/Flannel)
kubectl get pods -n kube-system | grep -E 'calico|cilium|flannel'

# Restart network plugin
kubectl rollout restart daemonset/calico-node -n kube-system

# Or
kubectl delete pods -n kube-system -l k8s-app=cilium
```

**Step 3: Restore etcd Quorum**
```bash
# If etcd lost quorum, force new election
# SSH to etcd leader node
ETCDCTL_API=3 etcdctl move-leader <new-leader-id>

# Or restart etcd cluster entirely (last resort)
```

**Step 4: Verify Cluster Health**
```bash
# Check all nodes Ready
kubectl get nodes

# Verify pod networking
kubectl run test-net --image=nicolaka/netshoot --rm -it -- \
  nslookup kubernetes.default.svc.cluster.local

# Test service connectivity
kubectl run test-svc --image=nicolaka/netshoot --rm -it -- \
  curl http://fraud-detection-service.mlops-prod/health
```

## Prevention Strategies

### 1. Multi-Region Deployment
```yaml
# Deploy in multiple regions
primary_region: us-west-2
dr_regions:
  - us-east-1
  - eu-west-1

# Automated DR cluster sync
sync_interval: 1h
sync_method: velero
```

### 2. Control Plane HA
```bash
# 3+ master nodes across availability zones
# etcd cluster with 3-5 members
# Load-balanced API server

eksctl create cluster \
  --name mlops-prod \
  --control-plane-size=3 \
  --zones=us-west-2a,us-west-2b,us-west-2c
```

### 3. Automated Health Checks
```yaml
apiVersion: batch/v1
kind: CronJob
metadata:
  name: cluster-health-check
spec:
  schedule: "*/5 * * * *"
  jobTemplate:
    spec:
      template:
        spec:
          containers:
          - name: health-checker
            image: cluster-health:v1
            command:
            - /scripts/health-check.sh
```

### 4. Chaos Engineering
```bash
# Regular chaos tests to validate recovery procedures
kubectl apply -f chaos-engineering/test-scenarios/node-failure.yaml

# Monthly DR drills
# Quarterly full cluster recovery tests
```

## Recovery Time Objectives

| Scenario | RTO | RPO | Recovery Method |
|----------|-----|-----|-----------------|
| Complete cluster loss | 2 hours | 24 hours | New cluster + Velero restore |
| Control plane failure | 30 minutes | 1 hour | etcd restore |
| Multi-node failure | 1 hour | N/A | Node replacement |
| Network partition | 15 minutes | N/A | Network plugin restart |

## Post-Recovery Checklist

- [ ] All validation tests pass
- [ ] Monitoring dashboards operational
- [ ] Alerting configured
- [ ] DNS updated and verified
- [ ] Traffic flowing correctly
- [ ] Performance benchmarks met
- [ ] Stakeholders notified
- [ ] Incident documented
- [ ] Post-mortem scheduled
- [ ] DR cluster costs reviewed

## Documentation & Training

### Required Documentation
1. Network topology diagrams
2. Control plane architecture
3. Backup/restore procedures
4. Contact information (current)
5. Access credentials (vault)

### Training Schedule
- Quarterly DR drills
- Monthly runbook reviews
- Annual tabletop exercises
- New hire DR orientation

## Emergency Contacts

### Escalation Path
1. On-call engineer
2. Senior SRE
3. Engineering Manager
4. VP Engineering
5. CTO

### Vendor Support
- **Cloud Provider**: [24/7 SUPPORT NUMBER]
- **Kubernetes Support**: [RANCHER/RED HAT/etc]
- **Networking**: [VENDOR SUPPORT]