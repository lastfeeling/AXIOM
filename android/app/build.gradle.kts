import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

android {
    namespace = "app.mifan.client"
    compileSdk = flutter.compileSdkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "app.mifan.client"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // Filter AAR native libraries (e.g. 80 MB per-ABI libbox.so) strictly to the requested
        // --target-platform while keeping versionCode unified across local & GitHub Release builds!
        ndk {
            val targetPlat = project.findProperty("target-platform")?.toString()
            if (!targetPlat.isNullOrBlank()) {
                val abiMap = mapOf(
                    "android-arm" to "armeabi-v7a",
                    "android-arm64" to "arm64-v8a",
                    "android-x64" to "x86_64",
                )
                targetPlat.split(",")
                    .mapNotNull { abiMap[it.trim()] }
                    .forEach { abiFilters.add(it) }
            } else {
                abiFilters.addAll(listOf("armeabi-v7a", "arm64-v8a", "x86_64"))
            }
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }

    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }

    signingConfigs {
        create("release") {
            val storePath = keystoreProperties.getProperty("storeFile")
            if (!storePath.isNullOrBlank()) {
                storeFile = rootProject.file(storePath)
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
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

dependencies {
    implementation(fileTree(mapOf("dir" to "libs", "include" to listOf("*.aar", "*.jar"))))
    implementation("androidx.core:core-ktx:1.13.1")
}

flutter {
    source = "../.."
}

val requestedTargetPlat = project.findProperty("target-platform")?.toString().orEmpty()
val rustAbis = if (requestedTargetPlat.isNotBlank()) {
    val abiMap = mapOf(
        "android-arm" to "armeabi-v7a",
        "android-arm64" to "arm64-v8a",
        "android-x64" to "x86_64",
    )
    requestedTargetPlat.split(",")
        .mapNotNull { abiMap[it.trim()] }
        .ifEmpty { listOf("arm64-v8a", "armeabi-v7a", "x86_64") }
} else {
    listOf("arm64-v8a", "armeabi-v7a", "x86_64")
}

val pythonCmd = if (System.getProperty("os.name").lowercase().contains("win")) "python" else "python3"

val buildRustAndroid = tasks.register<Exec>("buildRustAndroid") {
    workingDir = rootProject.projectDir.parentFile
    commandLine(
        pythonCmd,
        "scripts/build_rust_android.py",
        "--abis",
        rustAbis.joinToString(","),
    )
}

tasks.matching { it.name == "preBuild" }.configureEach {
    dependsOn(buildRustAndroid)
}
