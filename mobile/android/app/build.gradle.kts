plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing comes from the environment (CI secrets). Without it the release build is signed
// with the debug key, which is fine for local runs but cannot update an installed test build.
val keystorePath: String? = System.getenv("HW_ANDROID_KEYSTORE_PATH")

android {
    namespace = "ru.hollywool.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "ru.hollywool.app"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keystorePath != null) {
            create("release") {
                storeFile = file(keystorePath)
                storePassword = System.getenv("HW_ANDROID_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("HW_ANDROID_KEY_ALIAS")
                keyPassword = System.getenv("HW_ANDROID_KEY_PASSWORD")
            }
        }
    }

    // One app, three ways to install it. Store builds update through their store;
    // the direct build (test APK) updates itself and can live next to a store build on the same phone.
    flavorDimensions += "store"
    productFlavors {
        create("direct") {
            dimension = "store"
            applicationIdSuffix = ".test"
            versionNameSuffix = "-test"
            manifestPlaceholders["appName"] = "Hollywool β"
        }
        create("play") {
            dimension = "store"
            manifestPlaceholders["appName"] = "Hollywool"
        }
        create("rustore") {
            dimension = "store"
            manifestPlaceholders["appName"] = "Hollywool"
        }
    }

    buildTypes {
        release {
            signingConfig = if (keystorePath != null) signingConfigs.getByName("release") else signingConfigs.getByName("debug")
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
    // FileProvider for handing a downloaded update to the system installer (direct flavor).
    implementation("androidx.core:core:1.13.1")
}
