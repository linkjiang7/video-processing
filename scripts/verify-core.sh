#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -f "$scratch/core-tests"; rmdir "$scratch"' EXIT
swiftc -swift-version 5 YingXia/Model.swift YingXia/PhotoDesign.swift YingXia/RepairMask.swift YingXia/RepairMotion.swift YingXia/VideoTiming.swift scripts/CoreChecks.swift -o "$scratch/core-tests"
"$scratch/core-tests"
