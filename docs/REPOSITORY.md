# GitHub 仓库连接与上传范围（PointTrail-Flutter）

- 仓库：<https://github.com/varedias/MobileScaner>（public）
- 已推送：`main` → `origin/main`（初始导入 `0304622`，0.14.0 核心）。**0.15.0 融合版在本地分支 `feature/live-capture-fusion`，尚未推送；推送必须等用户明确同意。**
- 备注：0.15 的 README/架构/验证见 `FUSION_ARCHITECTURE.md`、`evidence/0.15/`
- 本地项目目录：`G:\NewCapture\PointTrail-Flutter`（该目录本身是一个独立 Git 仓库；工作区 `G:\NewCapture` 下另有 `Capture_github/`、`TestData/`、`PointTrail-0.11.1-Full-.../` 等，**不在本仓库内**）
- 本仓库根目录内容 = `PointTrail-Flutter` 0.14.0+23 的**核心源码**（不是再套一层 `PointTrail-Flutter/` 子目录）：克隆后可直接 `flutter pub get` / `flutter test` / 构建 Android。

## 1. 本次上传了什么（核心部分）

- `lib/` — Flutter 应用源码（0.14：Capture PCD 查看器融合、查看器设置、HUD/dock 等）
- `test/` — 单元 / Widget 测试（260 项）与测试支持代码
- `android/` — Android 工程（Gradle 配置、Kotlin/Java 桥与原生视图源码、Manifest、资源、Gradle wrapper）
- `native/`、`cmake/`、`CMakeLists.txt` — C++ SLAM/回放/JNI 内核与 CMake 构建
- `third_party/` — 原生内核构建依赖的 vendored 第三方源码/头文件（Eigen、Ceres、FAST-LIO/Faster-LIO/Point-LIO/2FAST-LIO2 等，约 106 MB）
- `assets/`、`pubspec.yaml`、`pubspec.lock`、`analysis_options.yaml`、`.metadata` — 资源、依赖与工程配置
- `docs/`、`README.md` — 0.12–0.14 的说明、选型对比、桥契约、验证证据（`docs/evidence/` 约 30 MB，含截图/日志/导出 PCD）
- `.gitignore`、`android/.gitignore`、本文件

## 2. 明确没有上传的内容

- `build/`（约 4.9 GB，构建中间产物）、`.dart_tool/`（约 126 MB，pub 缓存/工具状态）、`android/.gradle/`、`android/.kotlin/`
- `releases/`（约 425 MB 的 debug APK：0.12.0 / 0.13.0 / 0.14.0；二进制发布物不放进 Git 源码仓库；如需 GitHub Releases 另行安排）
- 本机配置：`android/local.properties`（本机 SDK/Flutter 路径）、`.idea/`、`*.iml`、`android/gradlew` 之外的 keystore 等（无签名密钥）
- 不属于项目的目录：`G:\NewCapture\Capture_github\`（Capture 原软件）、`G:\NewCapture\TestData\`（测试录包）、`PointTrail-0.11.1-Full-...\FAST-LIO` 备份
- 本机路径、绝对路径只存在于文档/README 的说明文字中；构建配置不含本机绝对路径（`local.properties` 需在克隆后生成本机版本）

## 3. 上传规则（重要）

- **本次（初始导入）是用户在本轮明确要求后执行的一次上传。**
- **之后的任何上传（`git push`、GitHub Release、改远端内容等）都必须等用户明确安排/指示后才可执行。**
- 本仓库**没有**配置任何自动上传机制：没有 GitHub Actions / CI workflow、没有 git hook、没有定时任务或自动同步脚本；`origin` 只是普通远端，供用户日后主动安排上传。
- 若后续要上传新的改动，建议先 `git status` / `git diff` 确认范围（默认只提交核心源码，继续忽略 `build/`、`.dart_tool/`、`releases/`、本机配置等）。

## 4. 克隆后构建（摘要）

环境：Flutter 3.35.6 / Dart 3.9.2；Android SDK 36 / build-tools 35；JDK 21；NDK **27.0.12077973**（`android/app/build.gradle.kts` 已设置）；Gradle 8.12（wrapper 已提交）。

```powershell
git clone https://github.com/varedias/MobileScaner.git
cd MobileScaner
flutter --no-version-check pub get --offline   # 或联网 pub get
flutter --no-version-check analyze
flutter --no-version-check test
# Android 构建（需要本机 Android SDK；首次会生成 android/local.properties）
cd android
.\gradlew.bat --offline :app:assembleDebug --console=plain
# 产物：build/app/outputs/flutter-apk/app-debug.apk（默认会构建 arm64-v8a + x86_64 原生库）
```

说明：`android/local.properties` 被忽略；`flutter pub get` / Flutter 工具会按本机环境生成或补全它（至少需要 `sdk.dir`、`flutter.sdk`）。原生内核通过根目录 `CMakeLists.txt` 由 Gradle 的 externalNativeBuild 构建；`third_party/` 必须随仓库存在。`docs/` 与 `README.md` 中提到的 `G:\NewCapture\...`、模拟器截图、APK 大小/SHA-256 等是开发机 2026-12-23 的验证记录；`releases/` 下的 APK 未入库，重新构建的产物哈希会与记录不同。
