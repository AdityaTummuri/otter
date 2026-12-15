import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

// Release signing comes from CI secrets when present; otherwise release builds use the debug key.
val releaseKeystore: String? = System.getenv("OTTER_KEYSTORE_FILE")

android {
    namespace = "io.github.adityatummuri.otter"
    compileSdk = 35

    defaultConfig {
        applicationId = "io.github.adityatummuri.otter"
        minSdk = 26
        targetSdk = 35
        versionCode = (System.getenv("OTTER_VERSION_CODE") ?: "1").toInt()
        versionName = "0.1.0"
    }

    signingConfigs {
        if (releaseKeystore != null) {
            create("release") {
                storeFile = file(releaseKeystore)
                storePassword = System.getenv("OTTER_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("OTTER_KEY_ALIAS")
                keyPassword = System.getenv("OTTER_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    lint {
        abortOnError = true
        checkReleaseBuilds = true
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
}
