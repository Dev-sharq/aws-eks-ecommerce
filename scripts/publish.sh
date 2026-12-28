#!/usr/bin/env bash
set -euo pipefail
[[ "$ACCOUNT" =~ ^[0-9]{12}$ && "$AWS_REGION" == us-east-1 ]]
[[ $(aws sts get-caller-identity --query Account --output text) == "$ACCOUNT" ]]
registry="$ACCOUNT.dkr.ecr.$AWS_REGION.amazonaws.com"
repo=commerce/store
tag="$GITHUB_SHA-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
image="$registry/$repo:$tag"
trap 'docker logout "$registry" >/dev/null 2>&1 || true' EXIT
aws ecr get-login-password | docker login --username AWS --password-stdin "$registry"
docker tag smart:release "$image"
docker push "$image"
digest=$(aws ecr describe-images --repository-name "$repo" --image-ids imageTag="$tag" --query 'imageDetails[0].imageDigest' --output text)
[[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]]
args=(--repository-name "$repo" --image-id "imageDigest=$digest")
aws ecr wait image-scan-complete "${args[@]}"
scan=$(aws ecr describe-image-scan-findings "${args[@]}" --output json)
critical=$(jq -er '.imageScanFindings.findingSeverityCounts.CRITICAL // 0' <<< "$scan")
{
  echo "### S-Mart release review"
  echo "Commit: $GITHUB_SHA"
  echo
  echo "Image digest: $digest"
  echo
  echo "Critical findings: $critical"
} >> "$GITHUB_STEP_SUMMARY"
jq -e '.imageScanStatus.status == "COMPLETE" and (.imageScanFindings != null)' <<< "$scan" >/dev/null
[[ "$critical" == 0 ]]
echo "digest=$digest" >> "$GITHUB_OUTPUT"
