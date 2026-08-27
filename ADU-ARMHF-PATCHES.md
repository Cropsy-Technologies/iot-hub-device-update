# ADU agent — 32-bit armhf (Raspberry Pi 4) build patch set

Patches to build the Azure Device Update agent (`Azure/iot-hub-device-update`) for
**Cropsy base stations**: Pi 4, ARMv8 hw, **aarch64 kernel + 32-bit armhf userland**,
Raspbian/Debian 13 (trixie), GCC 14. **Script-update only** (no DO, delta, swupdate, apt).

## Pin the upstream commit first

`develop` drifts and will re-break these. On a clean clone:

```bash
git remote add upstream https://github.com/Azure/iot-hub-device-update
git fetch upstream
# pin to the commit you validated against:
SHA=$(git -C ~/iot-hub-device-update rev-parse HEAD)   # capture from the working box
git checkout -b cropsy/armhf-pi4 "$SHA"
```

Then apply the commits below on `cropsy/armhf-pi4`.

---

## Commit 1 — install-deps: don't let packages-only / storage-sdk flags trigger install-all

The "no action specified → install everything" guard omits some flags, so
`--install-packages-only` and `--install-azure-storage-sdk` alone fall through to
`install_all_deps=true` (dragging in DeliveryOptimization + ShellCheck).
(`install_azure_iot_sdk` is already in the guard.)

`scripts/install-deps.sh`:
```diff
     $install_cmake != "true" && $install_shellcheck != "true" && \
-    $install_githooks != "true" && $install_delta != "true" ]]; then
+    $install_githooks != "true" && $install_delta != "true" && \
+    $install_packages_only != "true" && $install_azure_storage_sdk != "true" ]]; then
     install_all_deps=true
 fi
```

---

## Commit 2 — install-deps: use system cmake on armhf, skip the source build

armhf has no cmake binary path, so it builds 3.23.2 from a slow/failing `cmake.org`
fetch. System cmake (3.31) far exceeds the required 3.5.

`scripts/install-deps.sh`, top of `do_install_cmake_from_source()`:
```diff
 do_install_cmake_from_source() {
+    # armhf: skip slow/failing source fetch; system cmake (>= 3.5 required) is sufficient.
+    echo "Skipping CMake source build; falling back to system cmake."
+    return 1
+
     local ret_value
     local cmake_src_url
```

---

## Commit 3 — install-deps: write an absolute cmake path to .build-env

After falling back to system cmake the script writes `ADU_CMAKE_BIN=cmake` (bare name);
`build.sh` does `[ -f "$cmake_bin" ]` and dies with "No 'cmake' file."

`scripts/install-deps.sh`, system-cmake branch:
```diff
         echo "Using system cmake..."
-        cmake_bin="cmake"
+        cmake_bin="$(command -v cmake)"
```

---

## Commit 4 — install-deps: skip the delta processor on armhf

`do_install_delta` uses vcpkg with `arch=$(uname -m)` → `aarch64` (wrong triplet,
bootstrap download fails). Delta handler is off by default and unused for script updates.

`scripts/install-deps.sh`, top of `do_install_delta()`:
```diff
 do_install_delta() {
+    echo "Skipping delta processor (not needed; delta handler is off by default)."
+    return 0
+
     echo "Installing iot-hub-device-update-delta library ..."
```

---

## Commit 5 — install-deps: build the Azure Storage SDK with PIC

The agent links as a PIE; the storage SDK's static libs must be PIC or linking fails
with `R_ARM_MOVW_ABS_NC ... recompile with -fPIC`. `-fPIC` via CXXFLAGS alone does not
reliably reach the SDK's cmake — force it explicitly.

`scripts/install-deps.sh`, in `do_install_azure_storage_sdk()`:
```diff
-    cmake "${azure_storage_sdk_cmake_options[@]}" . || return
+    cmake -DCMAKE_POSITION_INDEPENDENT_CODE=ON "${azure_storage_sdk_cmake_options[@]}" . || return
```

---

## Commit 6 — build: disable warnings-as-errors for the 32-bit build

This 64-bit-tested codebase hits many `-Werror=conversion` (off_t/size_t→long
narrowing) on armhf. `build.sh` has no cmake passthrough, so append the option before
the generate step.

`scripts/build.sh`, immediately before the `cmake -G Ninja ...` invocation:
```diff
+    CMAKE_OPTIONS+=("-DADUC_WARNINGS_AS_ERRORS:BOOL=OFF")
     "$cmake_bin" -G Ninja "${CMAKE_OPTIONS[@]}" "$root_dir"
```

---

## Commit 7 — packaging: register only the handlers we ship

`register_reference_extensions()` hardcodes registration of apt + swupdate + the example
"contoso" component enumerator, none of which we build/want. The component enumerator is
the one that previously had to be `rm`'d by hand after each install.

`packages/debian/postinst`, in `register_reference_extensions()` — comment out:
```diff
-    $adu_bin_path -l 2 --extension-type updateContentHandler --extension-id "microsoft/apt:1" --register-extension $adu_extensions_sources_dir/$adu_apt_handler_file
-    $adu_bin_path -l 2 --extension-type updateContentHandler --extension-id "microsoft/swupdate:2" --register-extension $adu_extensions_sources_dir/$adu_swupdate_handler_2_file
+    # cropsy: apt/swupdate handlers not built in the script-only armhf build
     $adu_bin_path -l 2 --extension-type updateContentHandler --extension-id "microsoft/script:1" --register-extension $adu_extensions_sources_dir/$adu_script_handler_file
     ... (steps / update-manifest lines kept) ...
-    $adu_bin_path -l 2 --extension-type componentEnumerator --register-extension $adu_extensions_sources_dir/$adu_example_component_enumerator_file
+    # cropsy: example component enumerator intentionally not registered (avoids the manual rm)
```
Keep: `script`, `steps`, all `update-manifest`, and the curl content downloader.

---

## Build wrapper (commit as scripts/build-armhf-cropsy.sh)

```bash
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

export CFLAGS="-march=armv7-a -mfpu=neon-vfpv4 -mfloat-abi=hard -fPIC"
export CXXFLAGS="$CFLAGS"

./scripts/install-deps.sh --install-packages --install-aduc-deps
echo "ADU_CMAKE_BIN=$(command -v cmake)" > .workspace/.build-env   # belt & suspenders
./scripts/build.sh --type MinSizeRel --build-packages --step-handlers 'microsoft/script'

echo "Built: out/deviceupdate-agent_*_armhf.deb"
```

Verify storage SDK PIC if you ever rebuild it:
```bash
cd /tmp && ar x /usr/local/lib/libazure-core.a base64.cpp.o \
  && readelf -r base64.cpp.o | grep -c R_ARM_MOVW_ABS_NC; cd -   # must be 0
```

## Deploy

```bash
sudo dpkg -i out/deviceupdate-agent_*_armhf.deb     # first install
# configure /etc/adu/du-config.json with the device connection (required), then:
sudo systemctl enable --now deviceupdate-agent
```
Reinstalling over an existing version runs an upgrade health check that requires a valid
`du-config.json`; for dev iteration `sudo dpkg --remove deviceupdate-agent` first.
