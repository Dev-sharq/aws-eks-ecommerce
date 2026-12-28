#!/usr/bin/env bash
# Run only from the trusted operator shell after reviewing the release.
set -euo pipefail
export AWS_REGION=us-east-1
: "${EXPECTED_ACCOUNT:?Approved account ID required}"
[[ $(aws sts get-caller-identity --query Account --output text) == "$EXPECTED_ACCOUNT" ]]
repo=Dev-sharq/aws-eks-ecommerce
id=${1:?Pass the approved release workflow run ID}
[[ "$id" =~ ^[0-9]+$ ]]
run=$(gh api "repos/$repo/actions/runs/$id")
jq -e '.head_branch=="main" and .event=="workflow_dispatch" and .path==".github/workflows/release.yml" and (.status=="in_progress" or .status=="queued")' <<< "$run" >/dev/null
gh api "repos/$repo/actions/runs/$id/approvals" | jq -e 'any(.[]; .state=="approved" and any(.environments[]; .name=="production"))' >/dev/null
key="$id-$(jq -r .run_attempt <<< "$run")"
gh api "repos/$repo/actions/runs/$id/jobs" --jq '.jobs[] | select(.name=="Deploy" and .status=="queued") | .name' | grep -qx Deploy
version=$(aws eks describe-cluster --name commerce --query cluster.version --output text)
umask 077
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
gh api -X POST "repos/$repo/actions/runners/generate-jitconfig" \
  -f name="smart-$key" -F runner_group_id=1 -f "labels[]=smart-$key" \
  --jq .encoded_jit_config > "$tmp"
test -s "$tmp"
aws ssm put-parameter --name "/smart/jit/$key" --type SecureString --tier Intelligent-Tiering --value "file://$tmp"
aws cloudformation deploy --stack-name "smart-runner-$key" --template-file infra/runner.yaml \
  --capabilities CAPABILITY_IAM --parameter-overrides RunId="$key" KubernetesVersion="$version"
echo "After the job, run bash scripts/remove-runner.sh $key"
