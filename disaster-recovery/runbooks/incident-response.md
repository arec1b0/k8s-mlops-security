# Incident Response Runbook

## Overview

This runbook provides step-by-step procedures for responding to incidents in the MLOps Kubernetes cluster. Follow the severity-based response protocols.

## Severity Levels

| Severity | Impact | Response Time | Escalation |
|----------|--------|---------------|------------|
| **SEV-1** | Production down, complete service outage | Immediate (< 15 min) | Incident Commander + All hands |
| **SEV-2** | Degraded performance, partial outage | < 1 hour | On-call engineer + Team lead |
| **SEV-3** | Minor issue, no customer impact | < 4 hours | On-call engineer |
| **SEV-4** | Cosmetic issue, maintenance | Next business day | Standard support |

## Incident Response Team (IRT)

### Roles
- **Incident Commander (IC)**: Coordinates response, communication
- **Technical Lead**: Handles technical investigation and resolution
- **Communication Lead**: Manages stakeholder updates
- **Scribe**: Documents timeline and actions

### On-Call Rotation
```bash
# Check current on-call
kubectl get configmap oncall-schedule -n mlops-prod -o yaml

# Contact information stored in secrets
kubectl get secret oncall-contacts -n mlops-prod
```

## Incident Response Workflow
```
┌─────────────────┐
│  Incident       │
│  Detected       │
└────────┬────────┘
         │
         ▼
┌─────────────────┐
│  Assess         │
│  Severity       │
└────────┬────────┘
         │
         ▼
┌─────────────────┐
│  Assemble IRT   │
│  Create Channel │
└────────┬────────┘
         │
         ▼
┌─────────────────┐
│  Investigate    │
│  & Mitigate     │
└────────┬────────┘
         │
         ▼
┌─────────────────┐
│  Resolve &      │
│  Communicate    │
└────────┬────────┘
         │
         ▼
┌─────────────────┐
│  Post-Mortem    │
│  & Follow-up    │
└─────────────────┘
```

## SEV-1: Production Outage

### Symptoms
- All model serving endpoints returning 503/504
- Complete cluster unavailability
- Critical data loss

### Immediate Actions (First 15 minutes)

#### 1. Declare SEV-1 Incident
```bash
# Create incident channel
# Slack: /incident create sev-1 "Production cluster down"

# Page all responders
# PagerDuty: Trigger SEV-1 alert
```

#### 2. Assess Cluster Health
```bash
# Check cluster connectivity
kubectl cluster-info

# Check node status
kubectl get nodes -o wide

# Check critical pods
kubectl get pods -n mlops-prod -o wide | grep -v Running

# Check recent events
kubectl get events -n mlops-prod --sort-by='.lastTimestamp' | tail -20
```

#### 3. Check Control Plane
```bash
# API server status
kubectl get componentstatuses

# etcd health (if accessible)
kubectl exec -n kube-system etcd-master-1 -- \
  etcdctl --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt \
  --cert=/etc/kubernetes/pki/etcd/server.crt \
  --key=/etc/kubernetes/pki/etcd/server.key \
  endpoint health

# Check kube-apiserver logs
kubectl logs -n kube-system kube-apiserver-master-1 --tail=100
```

#### 4. Quick Mitigation Options

**Option A: Rollback Recent Changes**
```bash
# Check recent deployments
kubectl rollout history deployment -n mlops-prod

# Rollback if recent deployment caused issue
kubectl rollout undo deployment/fraud-detection-serving -n mlops-prod

# Monitor rollback
kubectl rollout status deployment/fraud-detection-serving -n mlops-prod
```

**Option B: Scale Up Critical Services**
```bash
# Scale up model serving
kubectl scale deployment fraud-detection-serving -n mlops-prod --replicas=10

# Force reschedule stuck pods
kubectl delete pods -n mlops-prod --field-selector=status.phase=Pending
```

**Option C: Failover to DR Cluster**
```bash
# Update DNS to point to DR cluster
# aws route53 change-resource-record-sets ...

# Or update load balancer
# kubectl patch service fraud-detection-service -n mlops-prod \
#   --type='json' -p='[{"op": "replace", "path": "/spec/externalIPs", "value": ["DR_CLUSTER_IP"]}]'
```

### Investigation Phase (15-60 minutes)

#### 1. Collect Diagnostic Data
```bash
# Capture cluster state snapshot
./scripts/collect-diagnostics.sh

# Export logs
kubectl logs -n mlops-prod --all-containers=true --timestamps=true \
  --since=2h > /tmp/incident-logs.txt

# Get resource utilization
kubectl top nodes
kubectl top pods -n mlops-prod
```

#### 2. Analyze Root Cause

**Check for Resource Exhaustion:**
```bash
# CPU pressure
kubectl describe nodes | grep -A 5 "Allocated resources"

# Memory pressure
kubectl get pods -n mlops-prod -o json | \
  jq '.items[] | {name: .metadata.name, memory: .status.containerStatuses[0].resources.requests.memory}'

# Disk pressure
kubectl get pvc -n mlops-prod
kubectl describe pvc
```

**Check for Network Issues:**
```bash
# Network policy violations
kubectl get networkpolicies -n mlops-prod

# DNS resolution
kubectl run -it --rm debug --image=nicolaka/netshoot -n mlops-prod -- \
  nslookup kubernetes.default.svc.cluster.local

# Service connectivity
kubectl run -it --rm debug --image=nicolaka/netshoot -n mlops-prod -- \
  curl -v http://fraud-detection-service/health
```

**Check for Security Issues:**
```bash
# Recent RBAC changes
kubectl get events --all-namespaces | grep -i "forbidden\|unauthorized"

# Pod security violations
kubectl get events -n mlops-prod | grep -i "violates PodSecurity"

# Failed authentication attempts
kubectl logs -n kube-system kube-apiserver-master-1 | grep -i "authentication failed"
```

### Resolution & Communication

#### 1. Document Timeline
```markdown
## Incident Timeline

**Detection**: 2024-11-28 14:23 UTC - Monitoring alert triggered
**Response**: 2024-11-28 14:25 UTC - SEV-1 declared, IRT assembled
**Investigation**: 2024-11-28 14:30 UTC - Identified node failure
**Mitigation**: 2024-11-28 14:35 UTC - Pods rescheduled to healthy nodes
**Resolution**: 2024-11-28 14:50 UTC - All services operational
**Duration**: 27 minutes total downtime
```

#### 2. Stakeholder Updates
```bash
# Update incident status
# Statuspage.io: Post update "Investigating production issues"

# Internal communication
# Slack: Post in #incidents channel every 15 minutes

# Customer communication
# Email: Send status update if outage > 30 minutes
```

#### 3. Verify Recovery
```bash
# Run validation tests
kubectl apply -f disaster-recovery/restore/validation-tests.yaml

# Check all deployments healthy
kubectl get deployments -n mlops-prod

# Verify model serving
curl -X POST https://fraud-detection.example.com/predict \
  -H "Content-Type: application/json" \
  -d '{"transaction_amount": 150.00, "merchant_id": "12345"}'

# Check metrics
# Grafana: Verify request rate, latency, error rate
```

## SEV-2: Degraded Performance

### Symptoms
- Increased latency (p95 > 500ms)
- Elevated error rate (> 1%)
- Pod crash loops
- Training job failures

### Response Procedure

#### 1. Quick Assessment
```bash
# Check pod status
kubectl get pods -n mlops-prod | grep -v Running

# Check HPA status
kubectl get hpa -n mlops-prod

# Check resource utilization
kubectl top pods -n mlops-prod --sort-by=memory
```

#### 2. Common Issues & Fixes

**High Memory Usage:**
```bash
# Identify memory hogs
kubectl top pods -n mlops-prod --sort-by=memory | head -10

# Restart high-memory pods
kubectl rollout restart deployment/fraud-detection-serving -n mlops-prod

# Increase memory limits (if needed)
kubectl set resources deployment/fraud-detection-serving -n mlops-prod \
  --limits=memory=8Gi --requests=memory=4Gi
```

**Training Job Failures:**
```bash
# Check job status
kubectl get jobs -n mlops-prod

# Get job logs
kubectl logs job/ml-training-job -n mlops-prod

# Check data availability
kubectl exec -n mlops-prod deployment/fraud-detection-serving -- \
  ls -lh /data/training

# Restart failed job
kubectl delete job ml-training-job -n mlops-prod
kubectl apply -f workloads/training/ml-training-job.yaml
```

**Database Connection Issues:**
```bash
# Check database connectivity
kubectl exec -n mlops-prod deployment/fraud-detection-serving -- \
  nc -zv postgres 5432

# Check connection pool
kubectl logs -n mlops-prod deployment/fraud-detection-serving | \
  grep -i "connection pool"

# Scale database connections (if using connection pooler)
kubectl scale deployment/pgbouncer -n mlops-prod --replicas=3
```

## SEV-3: Minor Issues

### Symptoms
- Individual pod failures
- Non-critical component down
- Metrics gaps
- Warning alerts

### Response Procedure

#### 1. Triage
```bash
# Check affected components
kubectl get pods -n mlops-prod --field-selector=status.phase!=Running

# Review logs
kubectl logs <pod-name> -n mlops-prod --tail=100

# Check recent changes
kubectl rollout history deployment/<deployment-name> -n mlops-prod
```

#### 2. Standard Fixes

**Pod Restart:**
```bash
kubectl delete pod <pod-name> -n mlops-prod

# Or rolling restart
kubectl rollout restart deployment/<deployment-name> -n mlops-prod
```

**Configuration Update:**
```bash
# Update ConfigMap
kubectl edit configmap <config-name> -n mlops-prod

# Trigger pod reload
kubectl rollout restart deployment/<deployment-name> -n mlops-prod
```

**Scale Adjustment:**
```bash
# Scale up
kubectl scale deployment/<deployment-name> -n mlops-prod --replicas=5

# Scale down
kubectl scale deployment/<deployment-name> -n mlops-prod --replicas=2
```

## Communication Templates

### Internal Status Update (Slack)
```
🚨 Incident Update - [TIMESTAMP]

Status: [INVESTIGATING / IDENTIFIED / MONITORING / RESOLVED]
Severity: SEV-[1/2/3]
Impact: [Brief description]
Current Action: [What we're doing now]
Next Update: [Time]

Incident Channel: #incident-[ID]
```

### Customer Status Update (Email)
```
Subject: [ACTION REQUIRED / UPDATE] Service Disruption - [Service Name]

Dear Customer,

We are currently experiencing [brief issue description] affecting [impact scope].

Timeline:
- Issue detected: [TIME]
- Current status: [STATUS]
- Estimated resolution: [TIME or "investigating"]

We apologize for any inconvenience and will provide updates every [INTERVAL].

For real-time updates: [STATUS PAGE URL]

Best regards,
[TEAM NAME]
```

### Post-Incident Update
```
Subject: Post-Incident Report - [DATE] [SERVICE]

Summary: [One-sentence description]

Impact:
- Duration: [X minutes/hours]
- Affected users: [Number or percentage]
- Services impacted: [List]

Root Cause: [Technical explanation]

Resolution: [What fixed it]

Prevention:
1. [Action item 1]
2. [Action item 2]
3. [Action item 3]

Full post-mortem: [LINK]
```

## Post-Incident Activities

### 1. Post-Mortem Meeting
- Schedule within 48 hours
- Invite all IRT members
- Review timeline
- Identify root cause
- Define action items

### 2. Post-Mortem Document Template
```markdown
# Post-Mortem: [INCIDENT TITLE]

Date: [DATE]
Authors: [NAMES]
Severity: SEV-[X]

## Summary
[2-3 sentence overview]

## Timeline
[Detailed timeline with timestamps]

## Root Cause
[Technical analysis]

## Impact
- Downtime: [Duration]
- Users affected: [Number]
- Revenue impact: [$Amount]
- SLA breach: [Yes/No]

## What Went Well
- [Positive aspect 1]
- [Positive aspect 2]

## What Went Wrong
- [Issue 1]
- [Issue 2]

## Action Items
| Action | Owner | Due Date | Priority |
|--------|-------|----------|----------|
| [Action 1] | [Name] | [Date] | High |
| [Action 2] | [Name] | [Date] | Medium |

## Lessons Learned
- [Lesson 1]
- [Lesson 2]
```

### 3. Follow-up Actions
```bash
# Create GitHub issues for action items
gh issue create --title "Post-incident: Improve monitoring" \
  --body "As identified in incident [ID], we need to..."

# Update runbooks
git add disaster-recovery/runbooks/
git commit -m "Update runbooks based on incident [ID]"

# Schedule retrospective
# Calendar: Schedule team retrospective
```

## Emergency Contacts

### On-Call Engineers
```
Primary: [NAME] - [PHONE] - [EMAIL]
Secondary: [NAME] - [PHONE] - [EMAIL]
Escalation: [MANAGER] - [PHONE] - [EMAIL]
```

### Vendor Support
```
Cloud Provider: [SUPPORT NUMBER]
Monitoring: [DATADOG/NEWRELIC SUPPORT]
Database: [VENDOR SUPPORT]
```

### Internal Escalation
```
Engineering Director: [NAME] - [PHONE]
CTO: [NAME] - [PHONE]
CEO: [NAME] - [PHONE]
```

## Tools & Access

### Required Access
- kubectl configured for production cluster
- AWS/GCP/Azure CLI access
- VPN connection to production network
- PagerDuty account
- Slack workspace
- GitHub repository access

### Essential Commands
```bash
# Quick cluster health check
alias k8s-health='kubectl get nodes && kubectl get pods -A | grep -v Running'

# Get all events
alias k8s-events='kubectl get events --all-namespaces --sort-by=.lastTimestamp'

# Top resource consumers
alias k8s-top='kubectl top nodes && kubectl top pods -A'

# Check recent changes
alias k8s-changes='kubectl rollout history -A'
```

## Appendix

### A. Common Error Codes

| Error | Meaning | Common Cause |
|-------|---------|--------------|
| CrashLoopBackOff | Container keeps crashing | Application error, missing dependencies |
| ImagePullBackOff | Cannot pull image | Wrong image name, auth issues |
| Pending | Pod not scheduled | Resource constraints, node affinity |
| OOMKilled | Out of memory | Memory limit too low |
| Error | Generic failure | Check logs for details |

### B. Useful Dashboards
- Cluster Overview: `https://grafana.example.com/d/cluster-overview`
- Model Serving Metrics: `https://grafana.example.com/d/model-serving`
- Training Jobs: `https://grafana.example.com/d/training-jobs`
- Network Policies: `https://grafana.example.com/d/network-policies`

### C. Documentation Links
- Kubernetes Docs: https://kubernetes.io/docs/
- Velero Docs: https://velero.io/docs/
- Prometheus Docs: https://prometheus.io/docs/
- Internal Wiki: https://wiki.example.com/mlops