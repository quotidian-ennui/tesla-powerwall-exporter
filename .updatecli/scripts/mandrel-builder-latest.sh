#!/usr/bin/env bash
# Prints the newest jdk-25 tag of the Mandrel builder image on quay.io.
# Revisions (jdk-25.0.6_3, jdk-25.0.5.1) are ordered numerically by
# splitting on "." and "_" and comparing number arrays; the original tag is printed.
set -euo pipefail

readonly TAGS_URL="https://quay.io/api/v1/repository/quarkus/ubi-quarkus-mandrel-builder-image/tag/?limit=100&onlyActiveTags=true"
readonly MIN_AGE_SECONDS=$((3 * 24 * 60 * 60))
readonly CUTOFF=$(($(date +%s) - MIN_AGE_SECONDS))
# $cutoff is a jq variable, bound by --argjson
# shellcheck disable=SC2016
readonly JQ_FILTER='
  [.tags[] | select(.start_ts <= $cutoff) | .name | select(test("^jdk-25\\.[0-9]+\\.[0-9]+([_.][0-9]+)?$"))]
  | sort_by(sub("^jdk-"; "") | split("[._]"; null) | map(tonumber))
  | last'

# Current pin, e.g. jdk-25.0.6_5. Empty if not found.
current=$(grep -h -m1 -oP '^quarkus\.native\.builder-image=\S+:\K\S+' "src/main/resources/application.properties" | head -n1 || true)
candidate=$(curl -sfSL "$TAGS_URL" | jq -r --argjson cutoff "$CUTOFF" "$JQ_FILTER")

# mandrel can re-push tags, which changes the date. That means age gate hurts us.
if [[ -n "$current" && "$candidate" != "$current" ]]; then
  newest=$(printf '%s\n%s\n' "${current#jdk-}" "${candidate#jdk-}" | sort -V | tail -n1)
  if [[ "jdk-$newest" == "$current" ]]; then
    candidate=$current
  fi
fi
echo "$candidate"
