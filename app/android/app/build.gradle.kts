import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing: if android/key.properties exists (git-ignored,
// never commit it or the .jks), release builds sign with it. The
// trial-release CI workflow (.github/workflows/android-release-apk.yml)
// materializes key.properties from Actions secrets so every trial
// build carries the SAME certificate and can update over the last.
//
// Without key.properties, a local release build falls back to debug
// keys so `flutter run --release` works — that fallback build is NOT
// publishable and cannot update over a fixed-key build. CI sets
// ISGHAA_REQUIRE_RELEASE_SIGNING=1 to turn that silent fallback into
// a hard failure: a trial/store build must never ship debug-signed
// by accident. See docs/release.md.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
    val requiredKeys = listOf(
        "storeFile", "storePassword", "keyAlias", "keyPassword",
    )
    val missingKeys = requiredKeys.filter {
        keystoreProperties.getProperty(it).isNullOrBlank()
    }
    if (missingKeys.isNotEmpty()) {
        throw GradleException(
            "android/key.properties is missing/blank: " +
                missingKeys.joinToString(", ") +
                " (see docs/release.md). Refusing to guess signing.",
        )
    }
} else if (System.getenv("ISGHAA_REQUIRE_RELEASE_SIGNING") == "1") {
    throw GradleException(
        "ISGHAA_REQUIRE_RELEASE_SIGNING=1 but android/key.properties " +
            "is missing. Refusing to fall back to debug signing " +
            "(see docs/release.md, Trial release APK).",
    )
}

android {
    namespace = "app.muaalem.muaalem_app"
    // flutter_local_notifications 23 يتطلب 37 كحد أدنى (افتراضي Flutter الحالي 36)
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // مطلوب من flutter_local_notifications للإشعارات المجدولة
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "app.muaalem.muaalem_app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
                // Trial keystore is PKCS12 (generated with openssl);
                // key.properties declares it explicitly so the build
                // never guesses the container format.
                keystoreProperties.getProperty("storeType")?.let {
                    storeType = it
                }
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                // Local-only fallback (see top of file + docs/release.md):
                // debug-signed, not publishable, cannot update over a
                // fixed-key build. CI forbids this path via
                // ISGHAA_REQUIRE_RELEASE_SIGNING=1.
                signingConfigs.getByName("debug")
            }
        }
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

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
