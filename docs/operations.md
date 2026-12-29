# S-Mart AWS operator guide

These steps reproduce the two-zone lab. Set a budget and teardown time before provisioning. Alerts do not stop spending. The repository does not contain an AWS account number, an active runner registration or a deployment schedule. The numeric IDs in the GitHub trust template identify the GitHub owner and repository.

## 1. Prepare the account

Use a dedicated sandbox in `us-east-1`. Check budget alerts, EC2 capacity in two standard Availability Zones, available Elastic IPs and the EKS version in standard support. Confirm that ECR uses basic scan-on-push. Confirm that the names `commerce`, `commerce-orders` and `commerce/store` are unused.

Use AWS CloudShell or another trusted AWS admin host. Start in a clean checkout of main with AWS CLI v2, Bash, jq, GitHub CLI and a compatible kubectl. Choose an existing, tightly controlled IAM operator role for cluster administration. Alternatively, deploy infra/operator.yaml with CAPABILITY_IAM and the trusted same-account IAM user ARN as OperatorUserArn. Use its OperatorRoleArn output. The EKS access entry grants that role cluster administration on commerce. Use its IAM role ARN, not a temporary STS session ARN. Do not assign it to the runner.

```bash
export AWS_REGION=us-east-1
aws sts get-caller-identity
aws ec2 describe-availability-zones --filters Name=zone-type,Values=availability-zone
aws eks describe-cluster-versions --query 'clusterVersions[].clusterVersion'
aws iam list-open-id-connect-providers
```

The lab used us-east-1a, us-east-1b and Kubernetes 1.36. Check current support and worker eligibility before launching. Set `EXPECTED_ACCOUNT`, `ZONE_A`, `ZONE_B`, `K8S_VERSION` and `OPERATOR_ROLE_ARN` for the selected account. Confirm the account before every provisioning or deletion session.

```bash
test "$(aws sts get-caller-identity --query Account --output text)" = "${EXPECTED_ACCOUNT:?}" || exit 1
```

## 2. Provision in dependency order

Create and review **one change set at a time**. The commands below prepare change sets without executing them. Use CloudFormation to inspect security groups, permissions, replacements and costs, then execute only the approved change set. Wait for completion before preparing the next stack.

```bash
aws cloudformation deploy --no-execute-changeset --stack-name smart-network \
  --template-file infra/network.yaml --parameter-overrides ZoneA="$ZONE_A" ZoneB="$ZONE_B"

aws cloudformation deploy --no-execute-changeset --stack-name smart-cluster \
  --template-file infra/cluster.yaml --capabilities CAPABILITY_IAM \
  --parameter-overrides KubernetesVersion="$K8S_VERSION" OperatorRoleArn="$OPERATOR_ROLE_ARN"

aws cloudformation deploy --no-execute-changeset --stack-name smart-services \
  --template-file infra/services.yaml --capabilities CAPABILITY_IAM

# Optional for GitHub releases only
aws cloudformation deploy --no-execute-changeset --stack-name smart-github \
  --template-file infra/github.yaml --capabilities CAPABILITY_IAM
```

If the account already trusts `token.actions.githubusercontent.com`, add `--parameter-overrides ExistingProviderArn="$PROVIDER_ARN"` to the final command. Avoid a duplicate provider. Confirm the repository subject prefix with `gh api repos/Dev-sharq/aws-eks-ecommerce/actions/oidc/customization/sub`. A fork or rename requires an explicit trust review.

## 3. Bootstrap Kubernetes

Use an AWS CloudShell VPC environment or equivalent private administration host attached to `smart-PrivateA` and the `smart-Management` security group from the network stack outputs. The NAT route provides outbound access. The EKS API accepts private HTTPS from this group. Use the operator role, then check the account, context and node zones.

```bash
aws eks update-kubeconfig --name commerce --region us-east-1
kubectl config current-context
kubectl get nodes -L topology.kubernetes.io/zone
kubectl -n kube-system get daemonset eks-pod-identity-agent
kubectl apply -f k8s/platform.yaml
kubectl apply -f k8s/release-access.yaml
```

The namespace enforces restricted pod security. The release role maps to `smart-release`. It can create Deployments in commerce and update the store Deployment. Treat this as privileged application access. It cannot change the namespace, service account, Service, disruption budget or RBAC. Do not apply `k8s/store.yaml` directly with its image placeholder.

### Manual lab deployment

The temporary [build host](../infra/build-host.yaml) is an alternative to CloudShell. Deploy it as smart-build with CAPABILITY_IAM after smart-services. It has no public IP or SSH listener. Check that the instance is online in Systems Manager. Its two-hour shutdown is a fallback, not stack cleanup. Keep the operator credentials on the workstation.

On the host, use Session Manager to check out a reviewed commit of this repository or transfer the tracked app and tests directories. Check Docker is running. Supply EXPECTED_ACCOUNT and a unique immutable TAG. Run from the checkout root.

```bash
set -euo pipefail
export AWS_REGION=us-east-1
registry="${EXPECTED_ACCOUNT:?}.dkr.ecr.us-east-1.amazonaws.com"
image="$registry/commerce/store:${TAG:?}"
docker build -t "$image" app
docker run --rm --network none -i "$image" python - < tests/store_test.py
trap 'docker logout "$registry" >/dev/null 2>&1 || true' EXIT
aws ecr get-login-password | docker login --username AWS --password-stdin "$registry"
docker push "$image"
```

From the operator workstation, install the Session Manager plugin and kubectl. Use the build host Instance output for HOST_ID. Start this tunnel in a separate terminal and leave it running through verification.

```bash
endpoint=$(aws eks describe-cluster --name commerce --query cluster.endpoint --output text)
aws ssm start-session --target "$HOST_ID" --document-name AWS-StartPortForwardingSessionToRemoteHost \
  --parameters "host=${endpoint#https://},portNumber=443,localPortNumber=18443"
```

In another Bash terminal with the same AWS region and profile, verify the digest for the tag just pushed. Review all findings. Abort on an incomplete scan or any critical finding. Use a separate kubeconfig with the original TLS hostname.

```bash
set -euo pipefail
test "$(aws sts get-caller-identity --query Account --output text)" = "${EXPECTED_ACCOUNT:?}"
export KUBECONFIG="$(mktemp -d)/config"
endpoint=$(aws eks describe-cluster --name commerce --query cluster.endpoint --output text)
aws eks update-kubeconfig --name commerce --role-arn "$OPERATOR_ROLE_ARN" --alias smart-commerce
kubectl config set-cluster "arn:aws:eks:us-east-1:$EXPECTED_ACCOUNT:cluster/commerce" \
  --server=https://127.0.0.1:18443 --tls-server-name="${endpoint#https://}"
kubectl get nodes -L topology.kubernetes.io/zone
kubectl -n kube-system get daemonset eks-pod-identity-agent
kubectl apply -f k8s/platform.yaml
digest=$(aws ecr describe-images --repository-name commerce/store --image-ids "imageTag=${TAG:?}" --query 'imageDetails[0].imageDigest' --output text)
args=(--repository-name commerce/store --image-id "imageDigest=$digest")
aws ecr wait image-scan-complete "${args[@]}"
aws ecr describe-image-scan-findings "${args[@]}" | jq -e '.imageScanStatus.status=="COMPLETE" and .imageScanFindings!=null and ((.imageScanFindings.findingSeverityCounts.CRITICAL // 0)==0)'
image="$EXPECTED_ACCOUNT.dkr.ecr.us-east-1.amazonaws.com/commerce/store@$digest"
sed "s|COMMERCE_IMAGE|$image|g" k8s/store.yaml | kubectl apply -f -
kubectl -n commerce rollout status deployment/store --timeout=6m
kubectl -n commerce get pods -o wide
```

### Temporary browser access

Use synthetic data only. The lab listener is HTTP with no user authentication. Set CLIENT_IPV4 to one trusted public IPv4 address, without a prefix. Export EXPECTED_ACCOUNT and CLIENT_IPV4 and run the helper from the repository root with Python 3, jq and the operator context active.

```bash
bash scripts/prepare-browser.sh
# Inspect the proposed IPs, security groups and listener before executing the returned change set.
aws cloudformation describe-change-set --change-set-name "$CHANGE_SET_ARN"
aws cloudformation execute-change-set --change-set-name "$CHANGE_SET_ARN"
aws cloudformation wait stack-create-complete --stack-name smart-browser
outputs=$(aws cloudformation describe-stacks --stack-name smart-browser --query 'Stacks[0].Outputs')
tg=$(jq -r '.[]|select(.OutputKey=="Targets").OutputValue' <<<"$outputs")
dns=$(jq -r '.[]|select(.OutputKey=="Address").OutputValue' <<<"$outputs")
aws elbv2 wait target-in-service --target-group-arn "$tg"
aws elbv2 describe-target-health --target-group-arn "$tg"
curl -fsS "http://$dns/health"
curl -fsS "http://$dns/products"
```

Set CHANGE_SET_ARN to the helper's returned ARN before reviewing it. Require two healthy targets. Re-run the helper after any pod IP change, including the recovery exercise below. Use stack-update-complete for updates. Remove browser access if you cannot refresh stale targets. Close the tunnel and delete smart-build after verification. The operator can re-create it for later maintenance.

## 4. Protect GitHub before enabling releases

1. Protect main and require review for workflows, infrastructure, scripts and manifests. Restrict who can edit Actions variables and repository settings.
2. Create an environment named `production`. Limit deployments to main, require an independent reviewer and prevent self-review and bypass where available. The deploy role trusts this environment. Branch restrictions on the environment are essential.
3. Read the role ARNs from `aws cloudformation describe-stacks --stack-name smart-github --query 'Stacks[0].Outputs'`. Set repository Actions variables `AWS_ACCOUNT_ID`, `PUBLISH_ROLE_ARN` and `DEPLOY_ROLE_ARN`. Do not save AWS access keys in GitHub.
4. This is a public repo. Require approval for all outside contributors, review pending workflows and never authorize untrusted code on a private runner. A unique label routes a job but is not an authorization boundary. If access cannot be isolated, leave releases disabled and use a restricted private delivery repository with separately reviewed OIDC trust.
5. Only after these checks, set `RELEASE_ENABLED=true`. Leave it absent or false otherwise. Verification needs no AWS or GitHub deployment variables.

## 5. Release an approved commit

Run **Actions → Release → Run workflow** on main and type `RELEASE`. This publishes an image before deployment approval. Verify must pass first. The release job pushes a unique commit/run/attempt tag, waits for ECR basic scanning and fails on an incomplete scan or a critical finding. Review the summary and ECR report before approving production.

After approval, wait until Deploy is queued. From a trusted AWS operator session authenticated to GitHub with repository runner administration permission, run the following. The run ID is the number in the Actions run URL.

```bash
bash scripts/start-runner.sh "$RUN_ID"
```

This is an explicit, billable provisioning step. It checks the workflow, branch, approval and queued job, creates a one-job GitHub runner configuration and stores it in an SSM SecureString. The instance profile can only read that parameter. The runner uses a separate OIDC role for EKS. No inbound SSH, Docker daemon or permanent GitHub credential is required on the runner.

The runner image uses Amazon Linux 2023 and a pinned GitHub runner archive. Before a future release, check GitHub's supported runner versions and update the archive URL and SHA-256 together if needed. The instance terminates on job exit or after a 45-minute watchdog. Check boot logs if it never registers. Do not print the registration configuration.

After **every** attempt, including failures, remove the transient stack and SecureString. The key combines the run ID and attempt number, for example `123456789-1`.

```bash
bash scripts/remove-runner.sh "$RUN_ID-$ATTEMPT"
```

Use a fresh dispatch for a new release. Disable `RELEASE_ENABLED` at the end of the exercise.

## 6. Verify and recover

```bash
kubectl -n commerce get pods -o wide
kubectl -n commerce rollout status deployment/store
kubectl -n commerce exec -i deployment/store -- python - <<'PY'
import json
from urllib.request import urlopen
base = 'http://store'
print(urlopen(base + '/products', timeout=10).status)
cart = {'items': [{'sku': sku, 'quantity': 1} for sku in ('mug', 'tote')]}
headers = {'Content-Type': 'application/json'}
from urllib.request import Request
order = json.load(urlopen(Request(base + '/orders', json.dumps(cart).encode(), headers), timeout=15))
assert order['totalCents'] == 3700
print(order['orderId'])
PY
```

Check the returned key in DynamoDB with an authorized operator role. Record pod names, worker zones, approved digest and UTC time. Delete one test pod by name, watch the replacement and check the original item again. Do not claim uninterrupted availability from a single pod replacement.

| Symptom | Investigation |
| --- | --- |
| Runner cannot reach EKS | Check private DNS, management security group, NAT routes and runner boot logs. |
| AWS denies the GitHub role | Compare the immutable subject, audience, branch and environment against the trust template. |
| Pod pending | Inspect scheduler events, node capacity and zone labels. Strict placement can block a replacement during a zone outage. |
| Order returns 503 | Inspect pod logs, Pod Identity agent, service account association and table name. Readiness checks the catalog independently of storage. |
| Rollout stalls | Inspect events and ReplicaSets. Check the digest, ECR pull access and probes. |

For rollback, review `kubectl -n commerce rollout history deployment/store`. With a known healthy prior revision, run `kubectl -n commerce rollout undo deployment/store --to-revision=NUMBER` and verify readiness and the running digest. Use the operator role. A first failed deployment has no prior revision.

## 7. Teardown

Remove smart-browser first and wait for stack-delete-complete. Confirm the ALB, listener, targets and browser security group are gone. Close active Session Manager tunnels and remove smart-build after any final Kubernetes checks. Disable releases, cancel any queued jobs and remove the runner stack and parameter. Confirm AWS identity and context. Delete the commerce namespace only after the exercise is complete. Remove private CloudShell environments and their network interfaces when done.

Preserve order data if necessary. Removing the services stack deletes the table. Empty only the exercise ECR repository after reviewing its digests. Delete stacks in this order, waiting for each deletion to finish: `smart-github`, `smart-services`, `smart-cluster`, `smart-network`. Remove any dedicated operator stack after the cluster. Check dependencies before deleting a shared GitHub provider. The lab used a separate scheduled cleanup on the operator workstation. Cloning this repository creates no schedule. Review remaining backups, log groups, IP addresses and NAT charges.
