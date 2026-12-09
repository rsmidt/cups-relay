#!/bin/sh
# End-to-end smoke test: run the relay exactly as in Kubernetes (uid 1000,
# read-only rootfs, no capabilities), submit test/transparency.pdf over IPP
# and assert that a raw TCP "printer" receives PCL XL.
#
# Usage: test/smoke.sh <image>
set -eu

image="${1:?usage: $0 <image>}"
net="cups-relay-smoke-$$"
sink="sink-$$"
relay="relay-$$"

cleanup() {
  docker rm -f "$relay" "$sink" >/dev/null 2>&1 || true
  docker network rm "$net" >/dev/null 2>&1 || true
}
trap cleanup EXIT

docker network create "$net" >/dev/null
docker run -d --name "$sink" --network "$net" docker.io/library/busybox:stable \
  sh -c 'nc -l -p 9100 > /tmp/job.bin; sleep 600' >/dev/null

# Volumes are root-owned and group/world-writable, like a Kubernetes emptyDir
# with fsGroup: cupsd must not need to own the mount points themselves.
docker run -d --name "$relay" --network "$net" \
  --user 1000:1000 --read-only --cap-drop ALL --security-opt no-new-privileges \
  --tmpfs /var/lib/cups-relay:mode=2777 --tmpfs /tmp:mode=1777 \
  -e PRINTER_NAME=smoke -e PRINTER_URI="socket://$sink:9100" \
  -e PRINTER_UUID=00000000-0000-4000-8000-000000000000 \
  "$image" >/dev/null

echo "waiting for scheduler"
for _ in $(seq 1 30); do
  docker exec "$relay" lpstat -r >/dev/null 2>&1 && break
  sleep 1
done
docker exec "$relay" lpstat -r -p
if docker logs "$relay" 2>&1 | grep -E '^E '; then
  echo "cupsd logged errors at startup" >&2; exit 1
fi

echo "checking AirPrint attributes"
attrs="$(docker exec "$relay" ipptool -tv ipp://localhost:6310/printers/smoke \
  /usr/share/cups/ipptool/get-printer-attributes.test)"
echo "$attrs" | grep -q 'document-format-supported.*application/pdf' || { echo "no application/pdf" >&2; exit 1; }
echo "$attrs" | grep -q 'urf-supported' || { echo "no urf-supported" >&2; exit 1; }
echo "$attrs" | grep -q 'printer-uuid (uri) = urn:uuid:00000000-0000-4000-8000-000000000000' || { echo "wrong uuid" >&2; exit 1; }

echo "submitting test/transparency.pdf"
docker exec -i "$relay" sh -c 'cat > /tmp/t.pdf && ipptool -t -f /tmp/t.pdf \
  ipp://localhost:6310/printers/smoke /usr/share/cups/ipptool/print-job.test' \
  < "$(dirname "$0")/transparency.pdf"

echo "waiting for job completion"
for _ in $(seq 1 90); do
  [ -n "$(docker exec "$relay" lpstat -W completed -o 2>/dev/null)" ] && break
  sleep 2
done
docker exec "$relay" lpstat -W completed -o | grep -q smoke-1 || {
  docker logs "$relay" >&2; echo "job did not complete" >&2; exit 1; }

size="$(docker exec "$sink" sh -c 'wc -c < /tmp/job.bin')"
docker exec "$sink" grep -q 'HP-PCL XL' /tmp/job.bin || { echo "sink did not receive PCL XL" >&2; exit 1; }
echo "OK: printer received $size bytes of PCL XL"
