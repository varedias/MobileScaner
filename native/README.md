# Native SLAM core (copied from PointTrail 0.11.1)

Everything under `native/`, `cmake/`, `third_party/` and the root `CMakeLists.txt` was
copied **unchanged** from the original PointTrail 0.11.1 Android project
(`FAST-LIO/` backup). All 6446 copied files are SHA-256 identical to the originals;
only VCS metadata (`.git/`, `.github/`, `.gitignore`, `.gitmodules`, `.gitattributes`)
and caches were left out. `CMakeLists.txt` and `cmake/PointTrailCeres.cmake` are
byte-identical as well, so `native/...`, `third_party/...` and `cmake/...` resolve
relative to the source dir exactly as before.

Since the copy, only `native/src` (and `native/include/slam_engine.h`) has been edited
for the Flutter app: `runtime.cpp`/`jni.cpp` gained the ingest path in 0.24, and the
gravity/orientation output described below was added in 0.25. `CMakeLists.txt`,
`cmake/`, `native/vendor/` and `third_party/` are still untouched originals.

Contents:

| CMake target | Sources |
| --- | --- |
| `fastlio_core` | `native/src/engine.cpp`, `kd_registration_map.cpp`, `native/vendor/ikd_Tree.cpp` (FAST-LIO2) |
| `fasterlio_core` | `native/src/fasterlio_engine.cpp` + `native/vendor/faster_lio` |
| `smallpoint_core` | `native/src/smallpoint_engine.cpp`, `native/vendor/small_point_lio/estimator.cpp` |
| `twofast_core` | `native/src/twofast_engine.cpp` + `third_party/2fast2lamaa` + Ceres (`cmake/PointTrailCeres.cmake`) |
| `pointtrail_core` | `native/src/{packet,engine_registry,slam_pipeline}.cpp` |
| `livox_sdk` | `third_party/livox_sdk2/sdk_core/*.cpp` (Unix subset), `FastCRCsw.cpp` |
| `pointtrail_jni` (SHARED) | `native/src/{runtime,jni,pcap_recorder}.cpp` → `libpointtrail_jni.so` |

`third_party/livox_sdk2` already contains the patches from the original
`scripts/patch-sdk.cjs` (libc++ `char8_t` fmt shim, datagram bounds checks, unicast
discovery), so no re-patching was needed.

## NDK 27 build adaptation

The original project pinned NDK **28.2.13676358**; this machine only has NDK
**27.0.12077973** installed and is offline. The Android build therefore uses NDK 27
(`ndkVersion = "27.0.12077973"` in `android/app/build.gradle.kts`).

**No C/C++ source changes were required to compile with NDK 27.** The C++ tree was
built from source for `arm64-v8a` and `x86_64` with `-DANDROID_STL=c++_shared`,
`-DPOINTTRAIL_BUILD_TESTS=OFF`, `-std=c++17`; it produced `libpointtrail_jni.so` and
`libc++_shared.so` for both ABIs with all 17 `Java_com_pointtrail_android_NativeBridge_*`
entry points exported (15 original + `ingest` / `startIngest` added in 0.24). Only warnings came from vendored code (Livox SDK / rapidjson /
spdlog diagnostic pragmas, `-Wnon-c-typedef-for-linkage`; a few `std::move` /
extraneous-parentheses warnings); there were no errors and no undefined symbols
(`-Wl,--no-undefined` is in effect). The original `-Wl,-z,max-page-size=16384` link
option in `CMakeLists.txt` is untouched, and the linked `libpointtrail_jni.so` has
`LOAD` segments aligned to `0x4000` (16 KB) for both ABIs. `libc++_shared.so` from
NDK 27 is also 16 KB aligned.

Remaining difference vs. the original build: only the NDK/toolchain version (r27 vs
r28) and the Flutter Gradle wrapper around CMake; the native sources and CMake
scripts are the original ones. NDK 28 was not available, so a build with it was not
compared.

## Gravity & orientation output (v0.25)

`SlamResult` (`native/include/slam_engine.h`) carries two extra fields, filled by every engine:

- `Eigen::Vector3d gravityWorld` — gravity **acceleration** in the same world frame as
  `position` / `orientation` / preview points, in m/s², pointing **down** (for a level
  z-up world ≈ `(0, 0, -9.81)`; not transformed into viewer axes).
- `bool gravityValid` — false until the engine has a real gravity/world state.

| Engine | Source | Notes |
| --- | --- | --- |
| `fastlio2` (`engine.cpp`) | `state_ikfom::grav` (S2 manifold, world frame; `get_f` adds it to `rot*(acc-ba)`) | set after `filter.get_x()` on every result that has filter state; invalid on early returns before the filter state exists |
| `fasterlio` | delegates to `fastlio::Engine::process` | inherited unchanged |
| `smallpointlio` (`smallpoint_engine.cpp`) | `estimator.kf.x.gravity` (world-frame ESKF state; `velocity += rotation*acceleration + gravity`) | invalid until initialized (first 200 IMU samples); then `allFinite()` |
| `twofast2lamaa` (`twofast_engine.cpp`) | constant `(0,0,-9.81)` once `worldLeveled` | `registerScan` levels the map with `Quaterniond::FromTwoVectors(initialAcceleration, UnitZ())`, so the world is +Z-up; invalid before that |

Telemetry JSON (`Runtime::telemetryJson`) adds three keys next to `position`; all existing
keys are unchanged: `"orientation":[qx,qy,qz,qw]` (identity `[0,0,0,1]` before the first
result), `"gravityWorld":[gx,gy,gz]` (zeros when invalid), `"gravityValid":true|false`.

Trajectory CSV (`slam_pipeline.cpp`) appends `gx_mps2,gy_mps2,gz_mps2` after the original
12 columns: `scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,imu_gaps,matches,processing_ms,gx_mps2,gy_mps2,gz_mps2`.
Rows write `0,0,0` when gravity is invalid. Old 12-column CSVs remain valid input for Dart.
The pipeline's non-finite guard rejects a result only when `gravityValid` is true and
`gravityWorld` is non-finite; invalid gravity does not reject a result.

## Build

```powershell
cd G:\NewCapture\PointTrail-Flutter\android
.\gradlew.bat --offline :app:externalNativeBuildDebug --console=plain   # native only
.\gradlew.bat --offline :app:assembleDebug --console=plain             # full debug APK
```

CMake build tree: `build/.cxx/debug/<config-hash>/<abi>/`.
JNI outputs: `build/app/intermediates/cxx/debug/<config-hash>/obj/<abi>/`.

ABI notes (`android/app/build.gradle.kts`): `defaultConfig.ndk.abiFilters` is
`arm64-v8a` + `x86_64`, and because Flutter's Gradle plugin pre-fills
`buildType.ndk.abiFilters` with its three default ABIs, the `buildTypes` block also
clears and re-applies that list. `packaging.jniLibs.excludes` drops the stray
`armeabi-v7a` / `x86` engine libraries Flutter still pulls by default. The JNI wrapper
and the Java `NativeBridge` class live in package `com.pointtrail.android`
(`System.loadLibrary("pointtrail_jni")`).
