# Data Loss Recovery Runbook

## Overview

This runbook covers procedures for recovering from data loss scenarios in the MLOps platform, including:
- Model artifacts loss
- Training data corruption
- Database failures
- PVC deletion

## Data Loss Scenarios

### Scenario 1: Model Artifacts Lost

#### Symptoms
- Model serving returns 404/500 errors
- `/models` directory empty or corrupted
- Unable to load model weights

#### Recovery Procedure

**Step 1: Verify Data Loss**
```bash
# Check PVC status
kubectl get pvc -n mlops-prod | grep model-output

# Check PV status
kubectl get pv | grep model-output

# Exec into pod and check filesystem
kubectl exec -n mlops-prod deployment/fraud-detection-serving -- \
  ls -lh /models/
```

**Step 2: Restore from Backup**
```bash
# List available backups
velero backup get | grep mlops-prod

# Check backup contains model artifacts
velero backup describe mlops-prod-full-daily-20241128020000

# Restore specific PVC
velero restore create model-artifacts-restore \
  --from-backup mlops-prod-full-daily-20241128020000 \
  --include-resources persistentvolumeclaims,persistentvolumes \
  --selector data-type=model-output

# Monitor restore
velero restore describe model-artifacts-restore
velero restore logs model-artifacts-restore
```

**Step 3: Verify Model Integrity**
```bash
# Check restored files
kubectl exec -n mlops-prod deployment/fraud-detection-serving -- \
  find /models -type f -exec md5sum {} \;

# Compare with expected checksums
# Expected: model.pkl, metadata.json, requirements.txt

# Test model loading
kubectl exec -n mlops-prod deployment/fraud-detection-serving -- \
  python -c "import pickle; pickle.load(open('/models/model.pkl', 'rb'))"
```

**Step 4: Restart Services**
```bash
# Rolling restart to reload models
kubectl rollout restart deployment/fraud-detection-serving -n mlops-prod

# Wait for pods to be ready
kubectl rollout status deployment/fraud-detection-serving -n mlops-prod

# Verify serving
curl -X POST https://fraud-detection.example.com/predict \
  -H "Content-Type: application/json" \
  -d '{"transaction_amount": 150.00}'
```

**Step 5: Alternative - Fetch from Model Registry**
```bash
# If backup unavailable, fetch from MLflow
kubectl exec -n mlops-prod deployment/fraud-detection-serving -- \
  mlflow artifacts download \
  --run-id abc123def456 \
  --dst-path /models/

# Or from S3 directly
kubectl exec -n mlops-prod deployment/fraud-detection-serving -- \
  aws s3 cp s3://ml-models/fraud-detection/v1.0.0/ /models/ --recursive
```

### Scenario 2: Training Data Corruption

#### Symptoms
- Training jobs fail with data validation errors
- Inconsistent checksums
- File not found errors

#### Recovery Procedure

**Step 1: Assess Damage**
```bash
# Check data PVC
kubectl exec -n mlops-prod job/ml-training-job -- \
  ls -lh /data/training/

# Verify checksums
kubectl exec -n mlops-prod job/ml-training-job -- \
  md5sum /data/training/*.csv
```

**Step 2: Restore from Backup**
```bash
# Create restore for training data PVC
velero restore create training-data-restore \
  --from-backup mlops-prod-full-daily-20241127020000 \
  --include-resources persistentvolumeclaims \
  --selector data-type=training-input

# Monitor restore
watch velero restore get training-data-restore
```

**Step 3: Validate Restored Data**
```bash
# Run data validation job
kubectl apply -f - <<EOF
apiVersion: batch/v1
kind: Job
metadata:
  name: data-validation
  namespace: mlops-prod
spec:
  template:
    spec:
      restartPolicy: Never
      containers:
      - name: validator
        image: python:3.11-slim
        command:
        - python
        - -c
        - |
          import os
          import hashlib
          
          data_dir = "/data/training"
          expected_files = ["train.csv", "test.csv", "metadata.json"]
          
          for f in expected_files:
              path = os.path.join(data_dir, f)
              if not os.path.exists(path):
                  print(f"ERROR: Missing {f}")
                  exit(1)
              
              # Check file size
              size = os.path.getsize(path)
              print(f"{f}: {size} bytes")
          
          print("Data validation passed")
        volumeMounts:
        - name: training-data
          mountPath: /data
      volumes:
      - name: training-data
        persistentVolumeClaim:
          claimName: training-data-pvc
EOF

# Check validation results
kubectl logs job/data-validation -n mlops-prod
```

**Step 4: Alternative - Re-download from Source**
```bash
# If data is externally sourced
kubectl exec -n mlops-prod job/ml-training-job -- \
  python scripts/download_data.py \
  --source s3://ml-datasets/fraud-detection/ \
  --output /data/training/
```

### Scenario 3: PostgreSQL Database Failure

#### Symptoms
- Connection refused errors
- Data inconsistency
- Corrupt database files

#### Recovery Procedure

**Step 1: Assess Database State**
```bash
# Check PostgreSQL pod status
kubectl get pods -n mlops-prod -l app=postgres

# Check logs
kubectl logs -n mlops-prod deployment/postgres --tail=100

# Try to connect
kubectl exec -n mlops-prod deployment/postgres -- \
  psql -U postgres -c "SELECT version();"
```

**Step 2: Restore from Velero Backup**
```bash
# Create restore with pre-hook disabled
velero restore create postgres-restore \
  --from-backup mlops-prod-full-daily-20241128020000 \
  --include-resources deployment,pvc,service \
  --selector app=postgres

# Wait for restore
velero restore describe postgres-restore
```

**Step 3: Restore Database Dump**
```bash
# If database dump was created by backup hook
kubectl exec -n mlops-prod deployment/postgres -- \
  psql -U postgres mlops < /tmp/backup.sql

# Or restore from external backup
kubectl cp postgres-backup-20241128.sql \
  mlops-prod/postgres-0:/tmp/backup.sql

kubectl exec -n mlops-prod postgres-0 -- \
  psql -U postgres mlops < /tmp/backup.sql
```

**Step 4: Verify Data Integrity**
```bash
# Check table counts
kubectl exec -n mlops-prod deployment/postgres -- \
  psql -U postgres -d mlops -c "
    SELECT schemaname, tablename, n_live_tup 
    FROM pg_stat_user_tables 
    ORDER BY n_live_tup DESC;"

# Check recent records
kubectl exec -n mlops-prod deployment/postgres -- \
  psql -U postgres -d mlops -c "
    SELECT COUNT(*) FROM predictions 
    WHERE created_at > NOW() - INTERVAL '1 day';"
```

### Scenario 4: Accidental PVC Deletion

#### Symptoms
- PVC not found
- Data suddenly missing
- Pods in CrashLoopBackOff

#### Recovery Procedure

**Step 1: Check PVC Status**
```bash
# List all PVCs
kubectl get pvc -n mlops-prod

# Check PV status (may still exist)
kubectl get pv | grep mlops-prod

# Check recent events
kubectl get events -n mlops-prod --sort-by='.lastTimestamp' | \
  grep -i "persistentvolumeclaim"
```

**Step 2: Immediate Actions**
```bash
# If PV still exists and not deleted
kubectl patch pv <pv-name> -p '{"spec":{"persistentVolumeReclaimPolicy":"Retain"}}'

# Create new PVC pointing to existing PV
kubectl apply -f - <<EOF
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: recovered-model-output-pvc
  namespace: mlops-prod
spec:
  accessModes:
  - ReadWriteOnce
  storageClassName: fast-ssd
  volumeName: <pv-name>
  resources:
    requests:
      storage: 50Gi
EOF
```

**Step 3: Restore from Backup**
```bash
# If PV is gone, restore from Velero
velero restore create pvc-recovery \
  --from-backup mlops-prod-full-daily-20241128020000 \
  --include-resources persistentvolumeclaims,persistentvolumes

# For specific PVC
velero restore create specific-pvc-recovery \
  --from-backup mlops-prod-full-daily-20241128020000 \
  --include-resources persistentvolumeclaims \
  --selector volume=model-output
```

**Step 4: Update Deployments**
```bash
# Update deployment to use recovered PVC
kubectl patch deployment fraud-detection-serving -n mlops-prod \
  --type='json' \
  -p='[{"op": "replace", "path": "/spec/template/spec/volumes/0/persistentVolumeClaim/claimName", "value": "recovered-model-output-pvc"}]'

# Restart pods
kubectl rollout restart deployment/fraud-detection-serving -n mlops-prod
```

## Data Loss Prevention

### 1. Enable Volume Snapshots
```yaml
apiVersion: snapshot.storage.k8s.io/v1
kind: VolumeSnapshot
metadata:
  name: model-output-snapshot
  namespace: mlops-prod
spec:
  volumeSnapshotClassName: csi-snapclass
  source:
    persistentVolumeClaimName: model-output-pvc
```

### 2. Implement Immutable Backups
```bash
# Configure S3 bucket with Object Lock
aws s3api put-object-lock-configuration \
  --bucket mlops-velero-backups \
  --object-lock-configuration 'ObjectLockEnabled=Enabled,Rule={DefaultRetention={Mode=GOVERNANCE,Days=90}}'
```

### 3. Automated Integrity Checks
```yaml
apiVersion: batch/v1
kind: CronJob
metadata:
  name: data-integrity-check
  namespace: mlops-prod
spec:
  schedule: "0 */6 * * *"  # Every 6 hours
  jobTemplate:
    spec:
      template:
        spec:
          containers:
          - name: integrity-checker
            image: python:3.11-slim
            command:
            - python
            - /scripts/check_integrity.py
```

### 4. Replication Strategy
```yaml
# Multi-region replication for critical data
apiVersion: v1
kind: ConfigMap
metadata:
  name: replication-config
data:
  primary-region: us-west-2
  replica-regions: us-east-1,eu-west-1
  replication-interval: "15m"
```

## Recovery Time Objectives (RTO)

| Data Type | RTO | Recovery Method |
|-----------|-----|-----------------|
| Model Artifacts | 15 minutes | Velero restore or MLflow fetch |
| Training Data | 1 hour | Velero restore or re-download |
| PostgreSQL Database | 30 minutes | Velero restore + SQL dump |
| ConfigMaps/Secrets | 5 minutes | Velero restore |
| PVCs | 30 minutes | Velero restore or snapshot |

## Validation Checklist

After recovery, verify:

- [ ] All PVCs are bound
- [ ] Data integrity checksums match
- [ ] Applications can read data
- [ ] No permission errors
- [ ] Monitoring shows normal metrics
- [ ] End-to-end tests pass
- [ ] Stakeholders notified
- [ ] Incident documented

## Emergency Contacts

- **Data Team Lead**: [NAME] - [PHONE]
- **Database Administrator**: [NAME] - [PHONE]
- **Cloud Storage Support**: [VENDOR] - [SUPPORT NUMBER]