# Operational Runbook: Orders Platform (ECS Fargate)

Conventions used below. Set them first:

```bash
export ENV=production                                  # or staging
export AWS_REGION=us-east-1
export CLUSTER=orders-platform-$ENV                    # ECS cluster name
export ORDERS_SVC=orders-platform-$ENV-orders-api      # ECS service names (= task definition families)
export NOTIFY_SVC=orders-platform-$ENV-notify-svc
export DB_ID=orders-platform-$ENV                      # RDS instance identifier
export APP_URL=https://app.example.com                 # staging: https://staging.example.com
export AWS_DEFAULT_REGION=$AWS_REGION
```

Alarms arrive through the SNS topic `orders-platform-$ENV-alerts`.

---

## Scenario 1: Failed application deployment

### 1. Identify a failed deployment

Signals, roughly in the order you'll see them:
- The **main** pipeline run is red at *Deploy* (migration task failed, or the ECS deployment circuit
  breaker rolled back) or at *Smoke tests* (the pipeline rolled back).
- If the run is red earlier, at *ci-checks* (for example the Trivy image scan), nothing was deployed.
  Fix the finding (usually a base image or dependency bump) and push again. No rollback is needed.
- Alarms: `orders-platform-$ENV-<svc>-unhealthy-targets`, `-<svc>-5xx-rate`.
- Users report 5xx / 502 / 503 errors.

```bash
# Deployment state of both services: rolloutState FAILED / IN_PROGRESS, running vs desired
aws ecs describe-services --cluster $CLUSTER --services $ORDERS_SVC $NOTIFY_SVC \
  --query "services[].{name:serviceName,running:runningCount,desired:desiredCount,taskDef:taskDefinition,deployments:deployments[].[status,rolloutState,taskDefinition,rolloutStateReason]}"

# Recent service events (failed health checks, tasks that couldn't start, circuit breaker)
aws ecs describe-services --cluster $CLUSTER --services $ORDERS_SVC \
  --query "services[0].events[:15].[createdAt,message]" --output table

# Why did tasks stop? (image pull error, essential container exited, OOM, failed health check)
for t in $(aws ecs list-tasks --cluster $CLUSTER --service-name $ORDERS_SVC --desired-status STOPPED --query "taskArns[:5]" --output text); do
  aws ecs describe-tasks --cluster $CLUSTER --tasks $t \
    --query "tasks[0].[stoppedAt,stoppedReason,containers[0].exitCode,containers[0].reason]"
done

# Which image tag is running right now?
for svc in $ORDERS_SVC $NOTIFY_SVC; do
  TD=$(aws ecs describe-services --cluster $CLUSTER --services $svc --query "services[0].taskDefinition" --output text)
  aws ecs describe-task-definition --task-definition $TD --query "taskDefinition.containerDefinitions[0].image" --output text
done
```

ALB view:

```bash
for tg in $(aws elbv2 describe-target-groups \
  --query "TargetGroups[?starts_with(TargetGroupName,'$ENV-')].TargetGroupArn" --output text); do
  echo "$tg"; aws elbv2 describe-target-health --target-group-arn "$tg" \
    --query "TargetHealthDescriptions[].[Target.Id,TargetHealth.State,TargetHealth.Reason]" --output table
done
```

### 2. Investigate CloudWatch logs and metrics

```bash
# Application logs (JSON). One log group per service and environment.
aws logs tail /ecs/$CLUSTER/orders-api --since 30m
aws logs tail /ecs/$CLUSTER/notify-svc --since 30m --follow

# Only errors from orders-api in the last hour (Logs Insights)
QID=$(aws logs start-query \
  --log-group-name /ecs/$CLUSTER/orders-api \
  --start-time $(date -d '-1 hour' +%s) --end-time $(date +%s) \
  --query-string 'fields @timestamp, level, message, exception | filter level = "ERROR" or status >= 500 | sort @timestamp desc | limit 50' \
  --query queryId --output text)
sleep 5; aws logs get-query-results --query-id "$QID"

# Alarm state
aws cloudwatch describe-alarms --alarm-name-prefix orders-platform-$ENV \
  --query "MetricAlarms[].[AlarmName,StateValue,StateReason]" --output table

# CPU of each service, last 30 minutes
aws cloudwatch get-metric-statistics --namespace AWS/ECS --metric-name CPUUtilization \
  --dimensions Name=ClusterName,Value=$CLUSTER Name=ServiceName,Value=$ORDERS_SVC \
  --start-time $(date -u -d '-30 min' +%FT%TZ) --end-time $(date -u +%FT%TZ) \
  --period 60 --statistics Average
```

Questions to answer: did the error start at the deploy time (service events show it)? Is it one
service or both? Is it a code error (stack traces), a configuration error (DB_HOST, secret not
readable: `ResourceInitializationError` in the stopped reason), or capacity (OOM, CPU alarm)?

### 3. Identify the previous working version

```bash
# Newest first. Every deploy adds one revision per service.
aws ecs list-task-definitions --family-prefix $ORDERS_SVC --sort DESC --query "taskDefinitionArns[:5]"
#  ...:orders-platform-production-orders-api:13   <- bad one (currently running or rolled back)
#  ...:orders-platform-production-orders-api:12   <- last known good

# Image tag (git SHA) of a revision
aws ecs describe-task-definition --task-definition $ORDERS_SVC:12 \
  --query "taskDefinition.containerDefinitions[0].image" --output text

# The image must still exist in ECR (lifecycle keeps the last 50)
aws ecr describe-images --repository-name orders-platform/orders-api \
  --image-ids imageTag=<sha> --query "imageDetails[0].imagePushedAt"
```

### 4. Initiate the rollback

Preferred: **GitHub → Actions → rollback → Run workflow** → environment = `$ENV`, revision =
blank (previous) or `12`. Production asks for approval. The workflow runs smoke tests afterwards.

From a terminal (same script the pipeline uses):

```bash
export ECS_CLUSTER_NAME=$CLUSTER
scripts/rollback.sh $ENV          # previous revision of each service
scripts/rollback.sh $ENV 12       # specific revision
```

Other options:

```bash
# Re-deploy a specific known-good SHA (no rebuild, the image is already in ECR)
export ECR_REGISTRY=<account>.dkr.ecr.$AWS_REGION.amazonaws.com
scripts/deploy.sh $ENV <good-sha>

# Emergency, one service only, straight with the AWS CLI
aws ecs update-service --cluster $CLUSTER --service $ORDERS_SVC --task-definition $ORDERS_SVC:12
```

If the bad release contained a **database migration**, check whether the old code still works
with the new schema (see *Database schema changes and rollback* in the README). If it doesn't, keep the
new version running and roll forward with a fix, or restore the database (Scenario 2).

### 5. Verify service recovery

```bash
aws ecs wait services-stable --cluster $CLUSTER --services $ORDERS_SVC $NOTIFY_SVC
aws ecs describe-services --cluster $CLUSTER --services $ORDERS_SVC $NOTIFY_SVC \
  --query "services[].{name:serviceName,running:runningCount,desired:desiredCount,taskDef:taskDefinition}"
scripts/smoke-test.sh $APP_URL                       # /orders and /notify return 200
# Target groups healthy (command from step 1), alarms back to OK:
aws cloudwatch describe-alarms --alarm-name-prefix orders-platform-$ENV --state-value ALARM
```

Afterwards, revert or fix the bad commit on `main` so the next push doesn't redeploy it, and write a short incident note.

---

## Scenario 2: Database failure or data loss

### 1. Identify database-related issues

Symptoms: `/orders` returns **503 `{"error": "database unavailable"}`** while `/health` is still OK
(by design, the health check doesn't depend on the DB, so ECS doesn't replace tasks in a loop).
Alarms: `orders-api-5xx-rate`, `rds-high-cpu`, `rds-low-storage`.

```bash
# Instance status, Multi-AZ, latest restorable time
aws rds describe-db-instances --db-instance-identifier $DB_ID \
  --query "DBInstances[0].[DBInstanceStatus,MultiAZ,Endpoint.Address,LatestRestorableTime,BackupRetentionPeriod]"

# Recent RDS events (failover, reboot, storage-full, etc.)
aws rds describe-events --source-type db-instance --source-identifier $DB_ID \
  --duration 360 --query "Events[].[Date,Message]" --output table

# DB metrics
aws cloudwatch get-metric-statistics --namespace AWS/RDS \
  --metric-name DatabaseConnections --dimensions Name=DBInstanceIdentifier,Value=$DB_ID \
  --start-time $(date -u -d '-1 hour' +%FT%TZ) --end-time $(date -u +%FT%TZ) --period 300 --statistics Maximum

# Application-side errors
aws logs tail /ecs/$CLUSTER/orders-api --since 30m | grep -i -E "database|mysql|error"

# RDS error log
aws logs tail /aws/rds/instance/$DB_ID/error --since 1h
```

Decide which case you're in:
- **Instance or AZ failure** (production, Multi-AZ): RDS fails over automatically in 1–2 minutes and
  the endpoint is unchanged. Wait, then verify (step 5). Nothing to restore.
- **Data loss or corruption** (bad migration, accidental delete) or a lost single-AZ instance: do a
  **point-in-time restore** (steps 2–5).

### 2. Pick the restore time and take a safety snapshot

```bash
aws rds describe-db-instances --db-instance-identifier $DB_ID \
  --query "DBInstances[0].[EarliestRestorableTime,LatestRestorableTime]"

# Preserve the current (bad) state for forensics
aws rds create-db-snapshot \
  --db-instance-identifier $DB_ID --db-snapshot-identifier $DB_ID-pre-restore-$(date +%Y%m%d%H%M)
```

Find the time just *before* the incident, using the deploy time from the ECS service events and
application logs. Times are UTC.

To stop further damage, you can scale orders-api to 0 while you restore
(notify-svc keeps running):

```bash
aws ecs update-service --cluster $CLUSTER --service $ORDERS_SVC --desired-count 0
```

### 3. Restore to a new RDS instance (PITR)

A restore always creates a **new** instance. Reuse the existing subnet group, security group and
parameter group, so the new instance is just as private and only reachable from orders-api:

```bash
SUBNET_GROUP=$(aws rds describe-db-instances --db-instance-identifier $DB_ID --query "DBInstances[0].DBSubnetGroup.DBSubnetGroupName" --output text)
SG_ID=$(aws rds describe-db-instances --db-instance-identifier $DB_ID --query "DBInstances[0].VpcSecurityGroups[0].VpcSecurityGroupId" --output text)
PARAM_GROUP=$(aws rds describe-db-instances --db-instance-identifier $DB_ID --query "DBInstances[0].DBParameterGroups[0].DBParameterGroupName" --output text)
CLASS=$(aws rds describe-db-instances --db-instance-identifier $DB_ID --query "DBInstances[0].DBInstanceClass" --output text)
export NEW_DB_ID=$DB_ID-restored

aws rds restore-db-instance-to-point-in-time \
  --source-db-instance-identifier $DB_ID \
  --target-db-instance-identifier $NEW_DB_ID \
  --restore-time 2026-11-30T10:15:00Z \
  --db-subnet-group-name "$SUBNET_GROUP" \
  --vpc-security-group-ids "$SG_ID" \
  --db-parameter-group-name "$PARAM_GROUP" \
  --db-instance-class "$CLASS" \
  --no-publicly-accessible \
  --multi-az \
  --copy-tags-to-snapshot \
  --deletion-protection
# (staging: use --no-multi-az. Use --use-latest-restorable-time instead of --restore-time if the old instance is simply lost.)

aws rds wait db-instance-available --db-instance-identifier $NEW_DB_ID   # ~15-40 min
```

**Credentials:** the restored database contains the users and passwords *as they were at the restore
time*. RDS-managed secrets rotate (every 7 days by default), so the password in the existing secret
may be newer. Set the restored instance's master password to the **current** secret value, so the
orders-api task definition (which references that secret) keeps working unchanged:

```bash
SECRET_ARN=$(aws rds describe-db-instances --db-instance-identifier $DB_ID --query "DBInstances[0].MasterUserSecret.SecretArn" --output text)
aws rds modify-db-instance --db-instance-identifier $NEW_DB_ID --apply-immediately \
  --master-user-password "$(aws secretsmanager get-secret-value --secret-id "$SECRET_ARN" --query SecretString --output text | jq -r .password)"
aws rds wait db-instance-available --db-instance-identifier $NEW_DB_ID
```

### 4. Update application configuration and connectivity

The orders-api task definition contains `DB_HOST` (written by Terraform). The simplest cut-over
keeps that hostname: **swap the instance identifiers**, so the restored instance takes over the
original endpoint. This means a short outage, but nothing in ECS or Terraform has to change.

```bash
aws rds modify-db-instance --db-instance-identifier $DB_ID --new-db-instance-identifier $DB_ID-old --apply-immediately
aws rds wait db-instance-available --db-instance-identifier $DB_ID-old
aws rds modify-db-instance --db-instance-identifier $NEW_DB_ID --new-db-instance-identifier $DB_ID --apply-immediately
aws rds wait db-instance-available --db-instance-identifier $DB_ID

# Start fresh tasks so no connection to the old host is kept (and scale back up if you scaled to 0)
aws ecs update-service --cluster $CLUSTER --service $ORDERS_SVC --force-new-deployment --desired-count 3   # staging: 2
aws ecs wait services-stable --cluster $CLUSTER --services $ORDERS_SVC
```

Django reconnects automatically (`CONN_HEALTH_CHECKS`), so the new deployment only speeds things up.

**Reconcile Terraform afterwards.** Don't delete the old instance yet: deleting an instance with a
managed master secret also deletes that secret, which the app is still using.

```bash
cd infra   # after init for $ENV, with TF_VAR_github_sub_prefix exported
terraform state rm 'module.database.module.rds.module.db_instance.aws_db_instance.this[0]'
terraform import -var-file=environments/$ENV/terraform.tfvars \
  'module.database.module.rds.module.db_instance.aws_db_instance.this[0]' $DB_ID
terraform plan -var-file=environments/$ENV/terraform.tfvars   # review drift carefully, then apply
```

Once Terraform manages the restored instance (and re-enables `manage_master_user_password` on it,
which creates a new secret), apply so the task definition and execution role point at the new
secret, deploy the current tag again, and only then delete the old instance (final snapshot recommended).

### 5. Verify database integrity and application functionality

The database is only reachable from the orders-api security group, so run the checks as a
one-off orders-api task (same subnets and security group as the service). The output goes to the
orders-api log group:

```bash
TD=$(aws ecs describe-services --cluster $CLUSTER --services $ORDERS_SVC --query "services[0].taskDefinition" --output text)
NETWORK=$(aws ecs describe-services --cluster $CLUSTER --services $ORDERS_SVC --query "services[0].networkConfiguration" --output json)
aws ecs run-task --cluster $CLUSTER --task-definition $TD --launch-type FARGATE \
  --network-configuration "$NETWORK" \
  --overrides '{"containerOverrides":[{"name":"orders-api","command":["python","manage.py","shell","-c","from orders.models import Order; from django.db import connection; print(\"orders:\", Order.objects.count(), \"latest:\", Order.objects.order_by(\"-created_at\").values_list(\"created_at\", flat=True).first()); c = connection.cursor(); c.execute(\"SELECT name FROM django_migrations WHERE app = %s ORDER BY id DESC LIMIT 3\", [\"orders\"]); print(\"migrations:\", c.fetchall())"]}]}'
aws logs tail /ecs/$CLUSTER/orders-api --since 5m | grep -E "orders:|migrations:"
# expected: the row count / last write before the restore time, and the migration the running app needs
```

Application checks:

```bash
aws ecs describe-services --cluster $CLUSTER --services $ORDERS_SVC --query "services[0].[runningCount,desiredCount]"
aws logs tail /ecs/$CLUSTER/orders-api --since 10m        # no DB errors
scripts/smoke-test.sh $APP_URL
curl -s $APP_URL/orders | jq '.count'
aws cloudwatch describe-alarms --alarm-name-prefix orders-platform-$ENV --state-value ALARM   # empty
```

Finally, record the data-loss window (restore time → incident time) and tell stakeholders. Re-apply any
writes from that window from upstream sources if possible.
