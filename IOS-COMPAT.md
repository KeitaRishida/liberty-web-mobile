# Experimental iOS / WebKit compatibility branch

This branch is for testing the existing web port on Apple devices while leaving `main` unchanged. It is not a playable iOS release. Keep your own legally obtained disc and title update on your device; do not upload them to this repository.

## Observed on an iPhone 16 Pro (iOS 27.3)

- The device capability check passed shared memory64, WebGPU, BC textures, float32 features and browser storage.
- Chrome on iOS initialized the existing engine and renderer, then stopped at disc reading. The local server finished transmitting the first 1 MiB range; sampled direct reads beyond 4 GiB also succeeded.
- The standalone I/O check subsequently passed sampled HTTP ranges at 0, 2 GiB, 4 GiB and the end of the disc, parallel range requests, dedicated worker isolation/shared memory availability, and a small synchronous OPFS write/read. This excludes basic failures in these tested paths, not runtime-specific deadlocks or large storage allocations.
- Safari rejected v0.1.9 with an Emscripten message that it was built without Safari support. This is separate from the Chrome hang; the cause of the hang is not yet established.

- A GitHub-hosted standalone Emscripten 7.0.5 build targeted Safari 27.3; the compiler emitted a MEMORY64 compatibility warning, but the generated binary ran successfully on this iPhone in **both Safari and Chrome**. The test confirmed an 8-byte pointer size, proxied main, pthread/shared memory, and temporary WasmFS file I/O. It did not test game launch, large memory growth, or the port's asynchronous fetch backend.

- Both standalone compiled WasmFS fetch tests (stock and conservative JS-library override) subsequently reported `ALL FETCH TESTS PASSED` in Safari on the iPhone. Each reported disc length 7,835,492,352 bytes and successful 65,536-byte `pread` operations at offsets 0, 1 MiB, 2 MiB, 2 GiB, 4 GiB and the last 64 KiB of the disc. This confirms sampled read access through the real fetch backend; it does not exercise installation, sustained streaming, full-size allocations, or gameplay.

- The dependency-only GitHub Actions preflight passed after generating FFmpeg's native wasm64 cross-target configuration in the CI checkout. This validates compilation of supporting static libraries, not the final game executable or linking.
- **2026-12-18 on-device result:** Safari on the iPhone 16 Pro reported `ALL NESTED I/O TESTS PASSED (not a game launch)` using the standalone diagnostic served from the existing local iSH server. Nested worker reads of 1 MiB succeeded at the sampled offsets, including 2 GiB, 4 GiB, and near the end of the disc. The nested WasmFS OPFS test also wrote and verified 16 MiB of synthetic data. This confirms the tested nested-worker fetch/write path; it does not prove sustained multi-gigabyte installation, final game initialization, or acceptable memory usage.
- **2026-12-18 CI result:** [iOS compatibility platform build 50273774683](https://github.com/KeitaRishida/liberty-web-mobile/actions/runs/50273774683) succeeded with 232/232 public runtime source files compiled, including the previously failing LZX unit. The workflow now applies the pinned libmspack dependency patch before either library or runtime compilation. The result is a public compatibility runtime build, not a linked playable game binary. The installed v0.1.9 browser engine still shows Safari's unsupported-target error.

## What this branch changes

- `GTA4_WEB_IOS_COMPAT=1` adds `-sMIN_SAFARI_VERSION=270300` at link time. This requests Safari 27.3 as the minimum target, not a runtime UA-check bypass. The toolchain may still reject or override this target if its feature matrix does not recognize the necessary features.
- Apple WebKit's mobile / unreported-memory path uses a smaller fetch cache (96 MiB), fewer parallel transfers (2), single-block requests, and less look-ahead (8 MiB). This is an experiment to reduce memory and I/O pressure, **not a proven fix** for the first-range freeze. Chromium on non-Apple platforms retains the existing limits.
- `web/scripts/ios-io-check.html` is a small standalone test for the local server. It reads only a few bounded HTTP ranges, tests a dedicated worker and tests a temporary 64 KiB OPFS file. It does not extract or modify the source disc, or upload anything. Close the running game tab before testing.

## Test the existing v0.1.9 installation without a rebuild

Copy `web/scripts/ios-io-check.html` from this branch to the existing port's served directory, `web/build/link/`. Keep the local Python launcher running, then open `http://localhost:8765/ios-io-check.html` in Chrome and Safari independently. This page does not require loading the game engine. Only run it with the server bound to localhost, not a public origin. Send the report, not the disc. A timeout or failure distinguishes a browser I/O issue from a failure specific to the engine, but passing does not prove the engine works.

Example on the iSH setup already used in testing (stop the server with Ctrl+C beforehand):

```sh
cd ~/gta4-web-v0.1.9/gta4-web-v0.1.9
wget -O web/build/link/ios-io-check.html https://raw.githubusercontent.com/KeitaRishida/liberty-web-mobile/ios-compat/web/scripts/ios-io-check.html
python3 play.py "/mnt/gta4/Grand Theft Auto IV.iso" /mnt/gta4/TU_*
```

If needed, mount the original Files folder again before restarting. This uses your existing files; no duplicate ISO is needed.

## Building for WebKit (developer note)

The existing upstream build instructions and prerequisites still apply, including its Emscripten SDK, generated inputs and third-party build. After preparing the build directory as upstream describes, use the updated scripts from this branch and set `GTA4_WEB_IOS_COMPAT=1` when invoking the existing rebuild / link process. Check `link/link.log` for target incompatibility warnings or errors. Do not suppress a toolchain incompatibility by simply deleting browser checks.

The [WebKit linker regression (50277251622)](https://github.com/KeitaRishida/liberty-web-mobile/actions/runs/50277251622) linked unrelated synthetic objects and the public SHA256 utility using the existing platform link script with Safari's requested minimum version, memory64, SIMD, pthreads, WasmFS, zlib, and offscreen canvas support. An intentional duplicate-symbol failure returned a nonzero status and verified that both previous output files were byte-for-byte unchanged. This checks the actual platform link configuration and failure handling, not the game-specific object set or its execution on iOS.

No rebuilt binary, game files, or successful gameplay validation is included in this branch. Keep the existing installation until a compatible build is independently verified.
