#!/usr/bin/env bash
# Test the actual image with the same non-root and temporary storage constraints as EKS.
set -euo pipefail
image=${1:?Pass a local image reference}
docker run --rm -i --network none "$image" python - < tests/store_test.py
cid=$(docker run --detach --network none --read-only --user 10001 --cap-drop ALL \
  --security-opt no-new-privileges --tmpfs /tmp:rw,nosuid,nodev,size=16m,mode=1777 "$image")
trap 'docker rm -f "$cid" >/dev/null' EXIT
for attempt in {1..20}; do
  if docker exec "$cid" python -c '
import json
from urllib.request import urlopen
def read(path):
    with urlopen("http://127.0.0.1:8080" + path, timeout=2) as response:
        assert response.status == 200
        return response.read()
assert b"S-Mart" in read("/")
assert json.loads(read("/health"))["status"] == "ok"
assert len(json.loads(read("/products"))["products"]) == 6
' 2>/dev/null; then
    echo "Gunicorn served storefront, health and six products with a read-only root."
    exit 0
  fi
  [[ $(docker inspect --format '{{.State.Running}}' "$cid") == true ]] || break
  sleep 1
done
docker logs "$cid" >&2
exit 1
