#!/usr/bin/env bash
# Prepare, but never execute, a change set for the current two ready pods.
set -euo pipefail
: "${EXPECTED_ACCOUNT:?Set the AWS account ID}" "${CLIENT_IPV4:?Set a single trusted IPv4 address}"
export AWS_REGION=us-east-1
[[ $(aws sts get-caller-identity --query Account --output text) == "$EXPECTED_ACCOUNT" ]]
python3 -c 'import ipaddress,sys; assert ipaddress.IPv4Address(sys.argv[1]).is_global' "$CLIENT_IPV4"
cluster=$(aws eks describe-cluster --name commerce --query cluster)
group=$(jq -er '.resourcesVpcConfig.clusterSecurityGroupId' <<<"$cluster")
endpoint=$(jq -er '.endpoint' <<<"$cluster")
kubectl config view --minify -o json | jq -e --arg ep "$endpoint" '
 .clusters[0].cluster | (.server == $ep or
 (.server == "https://127.0.0.1:18443" and .["tls-server-name"] == ($ep|ltrimstr("https://"))))' >/dev/null
subnet() {
  aws cloudformation describe-stack-resource --stack-name smart-network --logical-resource-id "$1" \
    --query StackResourceDetail.PhysicalResourceId --output text
}
kubectl -n commerce rollout status deployment/store --timeout=90s
targets=$(kubectl -n commerce get endpointslices -l kubernetes.io/service-name=store -o json |
  jq -ce '[.items[] | select(.addressType=="IPv4") | .endpoints[] |
    select(.conditions.ready==true and .targetRef.kind=="Pod") | {zone,ip:.addresses[0]}]
    | sort_by(.zone) | select(length==2 and (map(.zone)|unique|length)==2 and all(.zone!=null))')
aws cloudformation deploy --no-execute-changeset --stack-name smart-browser \
  --template-file infra/browser.yaml --tags Project=S-Mart --parameter-overrides \
  "Client=$CLIENT_IPV4/32" "PublicA=$(subnet PublicA)" "PublicB=$(subnet PublicB)" \
  "PodGroup=$group" "PodA=$(jq -r '.[0].ip' <<<"$targets")" "PodB=$(jq -r '.[1].ip' <<<"$targets")"
