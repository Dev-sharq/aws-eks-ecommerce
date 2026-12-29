#!/usr/bin/env bash
set -euo pipefail
[[ "$ACCOUNT" =~ ^[0-9]{12}$ && "$AWS_REGION" == us-east-1 ]]
[[ "$DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]]
[[ $(aws sts get-caller-identity --query Account --output text) == "$ACCOUNT" ]]
export KUBECONFIG="$RUNNER_TEMP/commerce-config"
trap 'rm -f "$KUBECONFIG"' EXIT
aws eks update-kubeconfig --name commerce --region "$AWS_REGION"
image="$ACCOUNT.dkr.ecr.$AWS_REGION.amazonaws.com/commerce/store@$DIGEST"
sed "s|COMMERCE_IMAGE|$image|g" k8s/store.yaml | kubectl -n commerce apply -f -
if ! kubectl -n commerce rollout status deployment/store --timeout=6m; then
  kubectl -n commerce get pods -o wide
  kubectl -n commerce get events --sort-by=.lastTimestamp
  exit 1
fi
actual=$(kubectl -n commerce get deployment store -o jsonpath='{.spec.template.spec.containers[0].image}')
[[ "$actual" == "$image" ]]
kubectl -n commerce get deployment store -o json | jq -e '
  .status.observedGeneration == .metadata.generation and
  .spec.replicas == 2 and .status.readyReplicas == 2 and
  .status.updatedReplicas == 2 and .status.availableReplicas == 2' >/dev/null
{
  echo "### EKS rollout verified"
  echo "Commit: $GITHUB_SHA"
  echo "Digest: $DIGEST"
  echo "Two updated store replicas are ready and available."
  echo "Operator handoff: refresh static ALB targets and check browser health per docs/operations.md."
} >> "$GITHUB_STEP_SUMMARY"
