plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The special edition keeps the standard build untouched. It is enabled only
// for the dedicated build script, which also generates the bundled model asset.
val specialEdition =
    (project.findProperty("specialEdition") as? String)?.toBoolean() == true

android {
    namespace = "com.dshmobile.dsh_mobile"
    compileSdk = flutter.compileSdkVersion
    buildToolsVersion = "36.1.0"
    // No native NDK dependency for this Dart-only app; avoid the managed NDK install.
    // ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = if (specialEdition) {
            "com.dshmobile.dsh_mobile.special"
        } else {
            "com.dshmobile.dsh_mobile"
        }
        manifestPlaceholders["appLabel"] =
            if (specialEdition) "MAKERY 特别版" else "MAKERY"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // The bundled runtime only has ARM64 and x86_64 artifacts.
        ndk {
            abiFilters += listOf("arm64-v8a", "x86_64")
        }
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // node/bash/git/rg/python are ELF files packaged as lib*.so and executed
    // from nativeLibraryDir; they must be extracted, not loaded in place.
    packaging {
        jniLibs {
            useLegacyPackaging = true
            // The app targets arm64-v8a / x86_64 only. Third-party AARs still
            // carry armeabi-v7a; drop it so the APK matches the supported ABI
            // set and does not ship 4 KB-aligned 32-bit libraries.
            excludes += "lib/armeabi-v7a/**"
        }
    }

    androidResources {
        // runtime.zip is already compressed; storing it avoids a slow double
        // decompression on first launch.
        noCompress.add("zip")
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    if (specialEdition) {
        sourceSets.getByName("main").assets.srcDir("src/special/assets")
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
