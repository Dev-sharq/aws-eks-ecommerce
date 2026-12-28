#!/usr/bin/env bash
set -euo pipefail
export AWS_REGION=us-east-1
: "${EXPECTED_ACCOUNT:?Approved account ID required}"
[[ $(aws sts get-caller-identity --query Account --output text) == "$EXPECTED_ACCOUNT" ]]
key=${1:?Pass run ID and attempt joined by a hyphen}
[[ "$key" =~ ^[0-9]+-[0-9]+$ ]]
aws cloudformation delete-stack --stack-name "smart-runner-$key"
aws cloudformation wait stack-delete-complete --stack-name "smart-runner-$key"
aws ssm delete-parameter --name "/smart/jit/$key"
