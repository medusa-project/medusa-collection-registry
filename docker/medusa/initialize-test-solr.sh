#!/usr/bin/env bash

set -euo pipefail

SOLR_URL="http://sunspot:8983/solr"
ADMIN_URL="${SOLR_URL}/admin/cores"

echo "Waiting for Solr to become available..."

ready=false

for attempt in $(seq 1 60); do
  if curl -fsS --max-time 5 \
    "${ADMIN_URL}?action=STATUS&wt=json" \
    >/dev/null 2>&1; then

    ready=true
    break
  fi

  sleep 2
done

if [[ "$ready" != "true" ]]; then
  echo "ERROR: Solr did not become available."
  exit 1
fi

echo "Solr is available."

# Check whether the test core already exists.
core_status=$(curl -fsS --max-time 10 \
  "${ADMIN_URL}?action=STATUS&wt=json")

if printf '%s' "$core_status" | ruby -rjson -e '
  status = JSON.parse(STDIN.read).fetch("status")
  exit(status.key?("test") ? 0 : 1)
'; then
  echo "Solr test core already exists."
else
  echo "Creating Solr test core..."

  curl -fsS --max-time 60 \
    "${ADMIN_URL}?action=CREATE&name=test&instanceDir=test&wt=json"

  echo
fi

echo "Verifying Solr test core..."

curl -fsS --max-time 15 \
  "${SOLR_URL}/test/admin/ping?wt=json"

echo
echo "Solr test core is ready."
