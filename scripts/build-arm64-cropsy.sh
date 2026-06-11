#!/usr/bin/env bash

set -euo pipefail

cd "$(dirname "$0")/.."

mkdir -p .workspace

./scripts/install-deps.sh --install-packages --install-aduc-deps
echo "ADU_CMAKE_BIN=$(command -v cmake)" > .workspace/.build-env
./scripts/build.sh --type MinSizeRel --build-packages --step-handlers "microsoft/script"

echo "Built: out/deviceupdate-agent_*_arm64.deb"
