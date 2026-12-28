import java.nio.file.Files
import java.nio.file.LinkOption
import java.util.Properties
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val signingPropertiesFile = rootProject.file("key.properties")
val releaseSigningProperties = if (Files.notExists(signingPropertiesFile.toPath(), LinkOption.NOFOLLOW_LINKS)) {
    null
} else {
    require(signingPropertiesFile.isFile) { "Android release signing requires a readable android/key.properties." }
    Properties().apply { signingPropertiesFile.inputStream().use { load(it) } }
}

fun Properties.signingValue(name: String): String =
    getProperty(name)?.takeIf { it.isNotBlank() }
        ?: throw GradleException("Missing $name in android/key.properties.")

android {
    namespace = "com.ddjfx.lite"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.ddjfx.lite"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    val releaseSigning = releaseSigningProperties?.let { properties ->
        signingConfigs.create("release") {
            val keystore = file(properties.signingValue("storeFile"))
            require(keystore.isFile) { "The Android release keystore from android/key.properties is unavailable." }
            storeFile = keystore
            storePassword = properties.signingValue("storePassword")
            keyAlias = properties.signingValue("keyAlias")
            keyPassword = properties.signingValue("keyPassword")
        }
    }

    buildTypes {
        release {
            // Builds without signing credentials use the debug key for internal verification.
            signingConfig = releaseSigning ?: signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}
