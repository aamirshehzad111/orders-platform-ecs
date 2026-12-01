#!/usr/bin/env bash
# Required env: AWS_REGION, ECS_CLUSTER_NAME
set -euo pipefail

ENVIRONMENT="${1:?usage: rollback.sh <staging|production> [revision]}"
REVISION="${2:-}"
if [ -n "$REVISION" ] && ! [[ "$REVISION" =~ ^[0-9]+$ ]]; then
  echo "Revision must be a number, got: $REVISION"
  exit 1
fi
: "${AWS_REGION:?}" "${ECS_CLUSTER_NAME:?}"
export AWS_DEFAULT_REGION="$AWS_REGION"

PREFIX="orders-platform-$ENVIRONMENT"

for app in orders-api notify-svc; do
  SERVICE="$PREFIX-$app"
  CURRENT="$(aws ecs describe-services --cluster "$ECS_CLUSTER_NAME" --services "$SERVICE" \
    --query 'services[0].taskDefinition' --output text)"

  echo "$app history (newest first):"
  aws ecs list-task-definitions --family-prefix "$SERVICE" --sort DESC \
    --query 'taskDefinitionArns[:5]' --output text | tr '\t' '\n'

  if [ -n "$REVISION" ]; then
    TARGET="$SERVICE:$REVISION"
  else
    TARGET="$(aws ecs list-task-definitions --family-prefix "$SERVICE" --sort DESC \
      --query 'taskDefinitionArns' --output text | tr '\t' '\n' \
      | awk -v cur="$CURRENT" 'found {print; exit} $0 == cur {found = 1}')"
  fi
  if [ -z "$TARGET" ]; then
    echo "No previous revision found for $SERVICE."
    exit 1
  fi

  echo "Rolling $SERVICE back: $CURRENT -> $TARGET"
  aws ecs update-service --cluster "$ECS_CLUSTER_NAME" --service "$SERVICE" \
    --task-definition "$TARGET" --query 'service.serviceName' --output text
done

echo "Waiting for both services to become stable..."
aws ecs wait services-stable --cluster "$ECS_CLUSTER_NAME" \
  --services "$PREFIX-orders-api" "$PREFIX-notify-svc"

echo "Now running images:"
for app in orders-api notify-svc; do
  TD="$(aws ecs describe-services --cluster "$ECS_CLUSTER_NAME" --services "$PREFIX-$app" \
    --query 'services[0].taskDefinition' --output text)"
  aws ecs describe-task-definition --task-definition "$TD" \
    --query 'taskDefinition.containerDefinitions[0].image' --output text
done
