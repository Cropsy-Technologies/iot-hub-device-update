#!/usr/bin/env bash

set -euo pipefail

cd "$(dirname "$0")/.."

mkdir -p .workspace

export CFLAGS="-march=armv7-a -mfpu=neon-vfpv4 -mfloat-abi=hard -fPIC"
export CXXFLAGS="$CFLAGS"
export ADUC_WARNINGS_AS_ERRORS=OFF
# Demo component enumerator must not ship: when registered, the agent treats
# reference steps as proxy (component) updates and deployments fail with
# "Missing selected components".
export ADUC_BUILD_EXAMPLE_COMPONENT_ENUMERATOR=OFF

./scripts/install-deps.sh --install-packages --install-aduc-deps
echo "ADU_CMAKE_BIN=$(command -v cmake)" > .workspace/.build-env
./scripts/build.sh --type MinSizeRel --build-packages --step-handlers "microsoft/script"

echo "Built: out/deviceupdate-agent_*_armhf.deb"
