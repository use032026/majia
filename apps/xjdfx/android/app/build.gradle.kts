plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "local.bench.xjdfx"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "local.bench.xjdfx"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // Local, offline APK only. A production build needs its own signing setup.
            if (providers.gradleProperty("xjdfxLocalApk").orNull == "true") {
                signingConfig = signingConfigs.getByName("debug")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // Dart's sqlite3 2.x uses libsqlite3.so through FFI. Bundle it for every ABI.
    implementation("eu.simonbinder:sqlite3-native-library:3.52.0")
    implementation("androidx.biometric:biometric:1.1.0")
}

flutter {
    source = "../.."
}
