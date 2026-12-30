#!/usr/bin/env bash
# Build the version named in status.yaml, send it to the Pi's registry over SSH,
# and deploy it. Needs Docker on this PC and the login from apps/registry/setup.sh.
set -euo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "${BASH_SOURCE[0]}")"
version=$(tr -d '\r' <status.yaml | sed -n 's#.*image: 127\.0\.0\.1:5000/pilab-status:##p')
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "No version found in status.yaml"; exit 1; }
login=$(cat "$HOME/.pilab/registry-login")
port=15000

tmp=$(mktemp -d "$HOME/.pilab/release.XXXXXX")
tunnel=""
trap '[ -n "$tunnel" ] && kill "$tunnel" 2>/dev/null; rm -rf "$tmp"' EXIT

ssh -o BatchMode=yes -o ExitOnForwardFailure=yes -N -L "127.0.0.1:$port:127.0.0.1:5000" flircpi &
tunnel=$!
api() { printf 'user = "%s"\n' "$login" | curl -sS -m 10 -o /dev/null -w '%{http_code}' -K - \
  -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' "http://127.0.0.1:$port/v2/$1" 2>/dev/null; }
for _ in $(seq 20); do code=$(api "") && [ "$code" = 200 ] && break; sleep 0.5; done
[ "$code" = 200 ] || { echo "Can't log in to the registry (answer: $code)"; exit 1; }
if [ "$(api "pilab-status/manifests/$version")" = 200 ]; then
  echo "Version $version is already in the registry. Raise the version in status.yaml to release a change."
  exit 1
fi

docker buildx build --platform linux/arm64 --provenance=false --output "type=docker,dest=$(cygpath -m "$tmp")/image.tar" app
# host.docker.internal is this PC as seen from a container, so this goes through the tunnel.
printf '{"auths":{"host.docker.internal:%s":{"auth":"%s"}}}' "$port" "$(printf '%s' "$login" | base64 -w0)" >"$tmp/config.json"
docker run --rm -v "$(cygpath -m "$tmp"):/work:ro" -e DOCKER_CONFIG=/work gcr.io/go-containerregistry/crane:latest \
  push --insecure /work/image.tar "host.docker.internal:$port/pilab-status:$version"
bash ../apply.sh status
