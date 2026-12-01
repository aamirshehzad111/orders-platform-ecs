#!/usr/bin/env bash
set -euo pipefail

ENVIRONMENT="${1:?usage: deploy.sh <staging|production> <image-tag>}"
IMAGE_TAG="${2:?usage: deploy.sh <staging|production> <image-tag>}"
: "${AWS_REGION:?}" "${ECS_CLUSTER_NAME:?}" "${ECR_REGISTRY:?}"
export AWS_DEFAULT_REGION="$AWS_REGION"

PREFIX="orders-platform-$ENVIRONMENT"
WORKDIR="$(mktemp -d)"

register_revision() {
  local app="$1"
  local image="$ECR_REGISTRY/orders-platform/$app:$IMAGE_TAG"

  aws ecs describe-task-definition --task-definition "$PREFIX-$app" \
    --query taskDefinition --output json > "$WORKDIR/$app-current.json"

  # Set the new image and drop the read-only fields ECS adds to a registered revision.
  jq --arg image "$image" --arg app "$app" '
    (.containerDefinitions[] | select(.name == $app) | .image) = $image
    | del(.taskDefinitionArn, .revision, .status, .requiresAttributes,
          .compatibilities, .registeredAt, .registeredBy)
  ' "$WORKDIR/$app-current.json" > "$WORKDIR/$app-new.json"

  aws ecs register-task-definition --cli-input-json "file://$WORKDIR/$app-new.json" \
    --query taskDefinition.taskDefinitionArn --output text
}

echo "Deploying image tag $IMAGE_TAG to $ENVIRONMENT (cluster $ECS_CLUSTER_NAME)"

ORDERS_TD="$(register_revision orders-api)"
NOTIFY_TD="$(register_revision notify-svc)"
echo "New task definitions:"
echo "  $ORDERS_TD"
echo "  $NOTIFY_TD"

# 1) Database migrations: run the NEW orders-api image once as a one-off task, before any service is updated.
NETWORK="$(aws ecs describe-services --cluster "$ECS_CLUSTER_NAME" --services "$PREFIX-orders-api" \
  --query 'services[0].networkConfiguration' --output json)"

MIGRATE_TASK="$(aws ecs run-task --cluster "$ECS_CLUSTER_NAME" \
  --task-definition "$ORDERS_TD" --launch-type FARGATE \
  --network-configuration "$NETWORK" \
  --overrides '{"containerOverrides":[{"name":"orders-api","command":["python","manage.py","migrate","--noinput"]}]}' \
  --started-by "deploy-migrate" \
  --query 'tasks[0].taskArn' --output text)"
echo "Running migrations in task $MIGRATE_TASK"
aws ecs wait tasks-stopped --cluster "$ECS_CLUSTER_NAME" --tasks "$MIGRATE_TASK"

EXIT_CODE="$(aws ecs describe-tasks --cluster "$ECS_CLUSTER_NAME" --tasks "$MIGRATE_TASK" \
  --query 'tasks[0].containers[0].exitCode' --output text)"
if [ "$EXIT_CODE" != "0" ]; then
  echo "Migrations failed (exit code $EXIT_CODE). Nothing was deployed. Check log group /ecs/$PREFIX/orders-api."
  exit 1
fi
echo "Migrations finished."

# 2) Rolling deployment of both services. ECS starts new tasks, waits for them to pass the ALB health checks, then stops the old ones.
aws ecs update-service --cluster "$ECS_CLUSTER_NAME" --service "$PREFIX-orders-api" \
  --task-definition "$ORDERS_TD" --query 'service.serviceName' --output text
aws ecs update-service --cluster "$ECS_CLUSTER_NAME" --service "$PREFIX-notify-svc" \
  --task-definition "$NOTIFY_TD" --query 'service.serviceName' --output text

echo "Waiting for both services to become stable..."
aws ecs wait services-stable --cluster "$ECS_CLUSTER_NAME" \
  --services "$PREFIX-orders-api" "$PREFIX-notify-svc"

# 3) "Stable" is also reached after an automatic rollback
check_running() {
  local app="$1" expected="$2" running
  running="$(aws ecs describe-services --cluster "$ECS_CLUSTER_NAME" --services "$PREFIX-$app" \
    --query 'services[0].taskDefinition' --output text)"
  if [ "$running" != "$expected" ]; then
    echo "$app is running $running, not $expected: the deployment failed and ECS rolled back automatically."
    exit 1
  fi
}
check_running orders-api "$ORDERS_TD"
check_running notify-svc "$NOTIFY_TD"

echo "Deployed $IMAGE_TAG to $ENVIRONMENT."
