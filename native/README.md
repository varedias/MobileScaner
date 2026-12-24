# Native SLAM core (copied from PointTrail 0.11.1)

Everything under `native/`, `cmake/`, `third_party/` and the root `CMakeLists.txt` was
copied **unchanged** from the original PointTrail 0.11.1 Android project
(`FAST-LIO/` backup). All 6446 copied files are SHA-256 identical to the originals;
only VCS metadata (`.git/`, `.github/`, `.gitignore`, `.gitmodules`, `.gitattributes`)
and caches were left out. `CMakeLists.txt` and `cmake/PointTrailCeres.cmake` are
byte-identical as well, so `native/...`, `third_party/...` and `cmake/...` resolve
relative to the source dir exactly as before.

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
`libc++_shared.so` for both ABIs with all 15 `Java_com_pointtrail_android_NativeBridge_*`
entry points exported. Only warnings came from vendored code (Livox SDK / rapidjson /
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
