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

curl -sfSL "$TAGS_URL" | jq -r --argjson cutoff "$CUTOFF" "$JQ_FILTER"
