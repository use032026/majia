import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.xdjfx.lite"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.xdjfx.lite"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    val signingPropertiesFile = rootProject.file("key.properties")
    val releaseSigning = if (signingPropertiesFile.isFile) {
        val properties = Properties().apply {
            signingPropertiesFile.inputStream().use { load(it) }
        }
        signingConfigs.create("release") {
            keyAlias = properties.getProperty("keyAlias")
            keyPassword = properties.getProperty("keyPassword")
            storeFile = file(properties.getProperty("storeFile"))
            storePassword = properties.getProperty("storePassword")
        }
    } else null

    buildTypes {
        release {
            // Keep debug signing opt-in for local APKs without release credentials.
            signingConfig = releaseSigning ?: if (providers.gradleProperty("xjdfxLocalApk").orNull == "true") {
                signingConfigs.getByName("debug")
            } else {
                null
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
