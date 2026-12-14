#!/bin/bash
# Checks a desktop-release.json request and prints it as workflow outputs.
set -euo pipefail

jq -er '
  def version: type == "string" and test("\\A[0-9]+\\.[0-9]+\\.[0-9]+\\z");
  def digest: type == "string" and test("\\A[0-9a-f]{64}\\z");
  if (.version | version) and (
    (.step == "sign" and (.sha256 | digest)) or (.step == "publish" and .sha256 == null)
  ) then "step=\(.step)", "version=\(.version)", "sha256=\(.sha256 // "")"
  else error("Invalid release request") end' "$1"
