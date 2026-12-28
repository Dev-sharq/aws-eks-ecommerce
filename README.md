# S-Mart · E-commerce infrastructure on Amazon EKS

An AWS DevOps project for deploying a private product catalog and order API. The operational goals are repeatable releases, least-privilege data access and recovery from a failed rollout. **Status: manifests prepared, AWS validation pending.**

## Marketplace workload

S-Mart is a private marketplace demo inspired by Amazon and Flipkart. The storefront at `/` supports product search, category filters, fictional sellers and a multi-item cart. Checkout submits one synthetic order to DynamoDB. The API calculates prices from the server catalog and accepts up to 20 units per product. No payments or deliveries occur.

During AWS acceptance testing, add one mug and one tote. Verify the $37 total and confirm both line items appear under the returned order ID. The cart lives in browser memory. Seller accounts, inventory reservations and fulfillment are outside this demo.

## Architecture

```mermaid
flowchart LR
  Git[GitHub] --> Runner[AWS deployment host]
  Runner -->|Build and push| ECR[Amazon ECR]
  Runner -->|Deploy by digest| EKS[Private EKS API]
  EKS --> Workers[Managed nodes across private subnets]
  ECR --> Workers
  Client[In-cluster client] --> Service[ClusterIP service]
  Service --> Pods[Store replicas]
  Workers --> Pods
  Pods -->|EKS Pod Identity| Orders[(DynamoDB orders)]
  EKS --> Logs[CloudWatch control plane logs]
```

## Deployment plan

1. Confirm the target account, region, budget and network access. The draft targets `us-east-1`. Use an AWS-hosted Linux deployment host with an IAM role, AWS CLI, eksctl, Docker, Git and kubectl. The private cluster endpoint requires VPC connectivity and DNS. Arrange connectivity before cluster creation or adapt the [cluster config](infra/cluster.yaml) to approved existing subnets.
2. Review [eksctl configuration](infra/cluster.yaml) for two managed nodes, private networking, Pod Identity and audit logging. A single NAT gateway introduces an availability tradeoff.
3. Provision [CloudFormation services](infra/services.yaml) after EKS is available. The workload role can insert orders only. Image tags are immutable and scanning runs on push.
4. Review the [release script](scripts/release.sh) and [Kubernetes manifests](k8s/store.yaml). The script checks the approved account, builds the image, resolves its digest, applies the workload and waits for readiness.

Run only on the approved AWS host after reviewing costs and network prerequisites.

```bash
export AWS_REGION=us-east-1
export EXPECTED_ACCOUNT=REPLACE_WITH_APPROVED_ACCOUNT_ID
test "$(aws sts get-caller-identity --query Account --output text)" = "$EXPECTED_ACCOUNT" || exit 1
eksctl create cluster -f infra/cluster.yaml
aws cloudformation deploy --stack-name commerce-services --template-file infra/services.yaml --capabilities CAPABILITY_IAM
bash scripts/release.sh
```

## Operations and acceptance criteria

Use `aws eks update-kubeconfig --name commerce` on the authorized host. Check `kubectl -n commerce get pods -o wide` for two ready replicas. Run the following from an API pod to exercise internal service discovery and write a synthetic order.

```bash
kubectl -n commerce exec deployment/store -- python -c 'import urllib.request as u; print(u.urlopen("http://store/products").read()); print(u.urlopen(u.Request("http://store/orders", data=b"{\"sku\":\"mug\",\"quantity\":2}", headers={"Content-Type":"application/json"})).read())'
```

Verify a 3,000-cent total and look up the returned order ID in DynamoDB with an authorized operator role. Delete one test pod and check replacement and order persistence. Record observed recovery time and events. The disruption budget covers voluntary evictions. Readiness checks the catalog independently of database availability.

For failed rollouts, inspect `kubectl -n commerce describe deployment store` and `kubectl -n commerce get events --sort-by=.lastTimestamp`. Review rollout history before using `kubectl -n commerce rollout undo deployment/store`. A previous healthy revision is required.

## Boundaries and cleanup

The API has no public ingress, payments or customer authentication. Each POST creates a new test order. Avoid automatic retries. No cloud resources are created by pushing this repository.

After the exercise, confirm account and cluster, remove the commerce namespace, preserve any required order data and empty the test ECR repository. Delete the commerce-services stack before deleting the commerce cluster with eksctl. Check remaining CloudWatch log groups and backups for charges.
