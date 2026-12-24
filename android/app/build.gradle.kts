plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    // The migrated Java/Kotlin sources live in com.pointtrail.android (original app package).
    namespace = "com.pointtrail.android"
    compileSdk = 36
    // Original project pinned NDK 28.2.13676358; only 27.0.12077973 is installed offline.
    ndkVersion = "27.0.12077973"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    buildFeatures {
        buildConfig = true
    }

    defaultConfig {
        // Distinct package id so the Flutter app can coexist with PointTrail 0.11.1.
        applicationId = "com.pointtrail.flutter"
        minSdk = 26
        targetSdk = 35
        versionCode = 25
        versionName = "0.16.0"

        // Only the two ABIs the native SLAM stack is built and tested for.
        ndk {
            abiFilters += listOf("arm64-v8a", "x86_64")
        }
        externalNativeBuild {
            cmake {
                arguments += listOf(
                    "-DANDROID_STL=c++_shared",
                    "-DPOINTTRAIL_BUILD_TESTS=OFF",
                )
                cppFlags += "-std=c++17"
            }
        }
    }

    externalNativeBuild {
        cmake {
            // Shared CMake project at the Flutter project root (native core + SLAM engines).
            path = file("../../CMakeLists.txt")
            version = "3.22.1"
        }
    }

    packaging {
        jniLibs {
            // Flutter's Gradle plugin pulls its engine artifact for its own default
            // target-platform list (armeabi-v7a, arm64-v8a, x86_64), independent of the
            // ndk.abiFilters above. Drop the lone 32-bit engine library so the APK only
            // advertises the two ABIs the native SLAM core is built and tested for.
            excludes += listOf("lib/armeabi-v7a/**", "lib/x86/**")
        }
    }

    buildTypes {
        // The Flutter Gradle plugin is applied above and, during apply(), fills every
        // buildType's ndk.abiFilters with its three default ABIs (armeabi-v7a, arm64-v8a,
        // x86_64). AGP unions those with defaultConfig.ndk.abiFilters, so without this
        // reset the native SLAM core would also be compiled and packaged for armeabi-v7a.
        // PointTrail only ships arm64-v8a + x86_64, matching the original app.
        configureEach {
            ndk {
                abiFilters.clear()
                abiFilters += listOf("arm64-v8a", "x86_64")
            }
        }
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

flutter {
    source = "../.."
}
