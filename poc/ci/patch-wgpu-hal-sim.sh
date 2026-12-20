#!/usr/bin/env bash
# CI only: wgpu-hal 31.0.1 aborts on the iOS Simulator in its render ICB
# probe (gfx-rs/wgpu#11504, fixed on trunk by gfx-rs/wgpu#11209; the v31
# backport, gfx-rs/wgpu#11365, is not released yet). Copy wgpu-hal 31.0.1
# from the registry, apply the backport's two lines, and patch the crate in
# the current folder to use the copy.
#
#   patch-wgpu-hal-sim.sh   (run in poc/ or example/)
set -euo pipefail
cargo fetch --target aarch64-apple-ios-sim > /dev/null
src=$(ls -d "${CARGO_HOME:-$HOME/.cargo}"/registry/src/*/wgpu-hal-31.0.1 | head -1)
rm -rf target/patched/wgpu-hal
mkdir -p target/patched
cp -R "$src" target/patched/wgpu-hal
python3 - target/patched/wgpu-hal/src/metal/adapter.rs <<'PY'
import sys, pathlib
path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = "let indirect_command_buffers_rendering = probe_allowed\n"
new = old + "            // MTLSimDevice aborts on `newIndirectCommandBufferWithDescriptor`\n            && !cfg!(target_abi = \"sim\")\n"
assert text.count(old) == 1, "wgpu-hal changed; the patch no longer applies"
path.write_text(text.replace(old, new))
PY
cat >> Cargo.toml <<'TOML'

[patch.crates-io]
wgpu-hal = { path = "target/patched/wgpu-hal" }
TOML
cargo tree --target aarch64-apple-ios-sim -i wgpu-hal | head -3
