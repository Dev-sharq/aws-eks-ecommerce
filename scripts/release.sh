#!/usr/bin/env bash
set -euo pipefail
: "${AWS_REGION:?Set AWS_REGION}"
: "${EXPECTED_ACCOUNT:?Set approved AWS account ID}"
account=$(aws sts get-caller-identity --query Account --output text)
[[ "$account" == "$EXPECTED_ACCOUNT" && "$AWS_REGION" == us-east-1 ]] || exit 1
repo=$(aws ecr describe-repositories --repository-names commerce/store --query 'repositories[0].repositoryUri' --output text)
tag="$(git rev-parse --short=12 HEAD)-$(date +%s)"
work=$(mktemp -d)
export KUBECONFIG="$work/kubeconfig" DOCKER_CONFIG="$work"
trap 'docker logout "${repo%%/*}" >/dev/null 2>&1 || true; rm -f "$work/kubeconfig" "$work/config.json"; rmdir "$work" || true' EXIT
aws eks update-kubeconfig --name commerce --region "$AWS_REGION"
aws ecr get-login-password | docker login --username AWS --password-stdin "${repo%%/*}"
docker build --platform linux/amd64 -t "$repo:$tag" app
docker push "$repo:$tag"
digest=$(aws ecr describe-images --repository-name commerce/store --image-ids imageTag="$tag" --query 'imageDetails[0].imageDigest' --output text)
[[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]]
sed "s|COMMERCE_IMAGE|$repo@$digest|g" k8s/store.yaml | kubectl apply -f -
kubectl -n commerce rollout status deployment/store --timeout=5m
