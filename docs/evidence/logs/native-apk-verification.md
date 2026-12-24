# PointTrail Flutter debug APK — native verification (read-only checks, 2026-12-22 22:45–22:47)

APK: `G:\NewCapture\PointTrail-Flutter\build\app\outputs\flutter-apk\app-debug.apk`
(size 127,341,804 bytes = 121.44 MiB; mtime 2026-12-22 22:45:06; a byte-identical copy is
`build\app\outputs\apk\debug\app-debug.apk`)
SHA-256: `6A29D46967767A06F97AF988E3271A3D64A2AB4A923CD2BA932CB8847175B2B6`

Built by lead via `cd android; .\gradlew.bat --offline :app:assembleDebug --console=plain`
→ `BUILD SUCCESSFUL in 1m 30s`, 51 actionable tasks: 22 executed, 29 up-to-date
(log: `build\native-logs\assembleDebug-lead.log`). Native tasks in that run:
configureCMakeDebug/buildCMakeDebug for arm64-v8a + x86_64 only.

## lib/ entries in APK (148 zip entries total; all native libs stored uncompressed, method 0)

| entry | bytes |
| --- | ---: |
| lib/arm64-v8a/libpointtrail_jni.so | 6,725,752 |
| lib/arm64-v8a/libc++_shared.so | 1,292,896 |
| lib/arm64-v8a/libflutter.so | 36,364,048 |
| lib/arm64-v8a/libVkLayer_khronos_validation.so (debug engine layer) | 14,827,032 |
| lib/x86_64/libpointtrail_jni.so | 7,348,704 |
| lib/x86_64/libc++_shared.so | 1,252,080 |
| lib/x86_64/libflutter.so | 37,480,072 |

ABIs present: arm64-v8a, x86_64. No armeabi-v7a / x86 entries.

## ELF checks on the .so extracted from the APK

- `libpointtrail_jni.so` (both ABIs): 15 exported `Java_com_pointtrail_android_NativeBridge_*`
  symbols (identical set and count to the unstripped CMake output; 6211 / 6212 total dynamic
  defined symbols). NEEDED: liblog, libandroid, libm, libc++_shared, libdl, libc; SONAME
  libpointtrail_jni.so; BIND_NOW / FLAGS_1 NOW.
- LOAD alignment: every LOAD segment of libpointtrail_jni.so is `0x4000` in both ABIs;
  libc++_shared.so `0x4000` both; libflutter.so `0x10000` both; libVkLayer `0x10000`.
- `zipalign -c -P 16 -v 4 app-debug.apk` → exit 0, "Verification successful" (all 7 libs OK).
- `apksigner verify`: v2 signature true, signer "C=US, O=Android, CN=Android Debug",
  cert SHA-256 944513869862ad4d3eef51ea8146f86847cd310fb0cd74da6929a5f5b1b5cab0.
- aapt2 badging: package com.pointtrail.flutter; versionCode 1, versionName 1.0 (!);
  minSdk 26, targetSdk 35, compileSdk 36; launchable-activity
  com.pointtrail.android.MainActivity; native-code 'arm64-v8a' 'x86_64';
  label '点迹 · PointTrail'.

Note: versionCode/Name are 1 / 1.0 because plain `gradlew` reads
`flutter.versionCode`/`flutter.versionName` from `android/local.properties`
(defaults "1"/"1.0", FlutterPlugin.kt:136-139) and that file currently has no version
keys. The Flutter tool writes them from pubspec (`0.12.0+21`) when invoked via
`flutter build apk` / `flutter run` (flutter_tools lib/src/android/gradle_utils.dart:1144,1150).

## Native build (from source)

- `:app:externalNativeBuildDebug` (first run, 3 ABIs because Flutter plugin pre-fills
  buildType abiFilters): BUILD SUCCESSFUL in 12m 22s (745.3 s), exit 0.
  Log: `build\native-logs\externalNativeBuildDebug.clean.log`; 0 `error:` / FAILED lines.
  libs landed: arm64-v8a 22:34:15, armeabi-v7a 22:37:47, x86_64 22:41:30.
  Unstripped outputs: build\app\intermediates\cxx\debug\1s5np13h\obj\<abi>\libpointtrail_jni.so.
- After the ABI-filter fix the same task re-ran only arm64-v8a + x86_64 (objects reused),
  and the lead's assembleDebug finished in 1m 30s.
- Warnings only, from vendored code: rapidjson `-Wunknown-warning-option` ×~208,
  `-Wnon-c-typedef-for-linkage` ×43, `std::move` ×4, extraneous parentheses ×2.
  Javac notes: LidarLan deprecated API; PointTrailBridge unchecked ops.
- CMake cache (both ABIs): ANDROID_STL=c++_shared, CMAKE_CXX_FLAGS=-std=c++17,
  POINTTRAIL_BUILD_TESTS=OFF, ANDROID_NDK=27.0.12077973, ANDROID_PLATFORM=android-26;
  link line contains `-Wl,-z,max-page-size=16384 -Wl,--no-undefined`.

## Source copy integrity

- third_party+native+cmake: 6446 files copied, 6446 present, 0 missing / 0 extra /
  0 SHA-256 differences vs original; root CMakeLists.txt byte-identical too.
- 32 license/notice-like files (LICENSE/COPYING/NOTICE/...) in original third_party+native:
  32 copied, all SHA-256 identical (e.g. third_party/2fast2lamaa/LICENSE,
  external_lib/{cxxopts,happly,ioctree}/LICENSE, ceres/LICENSE, eigen/COPYING.*,
  livox_sdk2 licenses, native/vendor licenses).
- native/README.md added (3821 bytes).
