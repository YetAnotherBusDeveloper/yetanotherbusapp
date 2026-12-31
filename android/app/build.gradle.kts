import java.util.Properties

plugins {
    id("com.android.application")
    id("com.google.gms.google-services") apply false
    id("kotlin-android")
    id("org.jetbrains.kotlin.plugin.serialization")
    id("com.google.devtools.ksp")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { stream ->
        keystoreProperties.load(stream)
    }
}

fun escapeBuildConfigString(value: String): String {
    return value.replace("\\", "\\\\").replace("\"", "\\\"")
}

val appGitSha = (System.getenv("APP_GIT_SHA") ?: "unknown")
    .trim()
    .lowercase()
    .ifEmpty { "unknown" }

// Discord Social SDK experiment. The SDK may only ship inside the built app,
// so the AAR stays outside the repo: -PdiscordSdkAar=<path> or DISCORD_SDK_AAR.
val discordSdkAar = ((findProperty("discordSdkAar") as String?) ?: System.getenv("DISCORD_SDK_AAR"))
    ?.takeIf { it.isNotBlank() }
    ?.let { file(it) }
    ?.takeIf { it.isFile }
// Lets a test build install next to the store build: .discordexp or .studio.
val appIdSuffixOverride = ((findProperty("appIdSuffix") as String?) ?: System.getenv("APP_ID_SUFFIX"))
    ?.takeIf { it.isNotBlank() }

// The checked-in Firebase client only matches the store application ID.
// A parallel test install may opt in with a separately registered client.
if (appIdSuffixOverride == null ||
    providers.gradleProperty("firebaseForSuffixedBuild").orNull == "true"
) {
    pluginManager.apply("com.google.gms.google-services")
}

android {
    namespace = "tw.avianjay.taiwanbus.flutter"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    buildFeatures {
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    testOptions {
        unitTests.isIncludeAndroidResources = true
    }

    defaultConfig {
        applicationId = "tw.avianjay.taiwanbus.flutter"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        buildConfigField("String", "GIT_SHA", "\"${escapeBuildConfigString(appGitSha)}\"")
        buildConfigField("boolean", "HAS_DISCORD_SDK", (discordSdkAar != null).toString())
        appIdSuffixOverride?.let { applicationIdSuffix = it }
        manifestPlaceholders["appLabel"] = when (appIdSuffixOverride) {
            null -> "YABus"
            ".studio" -> "YABus Studio"
            else -> "YABus Discord 測試"
        }

        val isAabBuild = System.getenv("APP_BUILD_AAB") == "true" || project.hasProperty("APP_BUILD_AAB")
        manifestPlaceholders["installPackagesPermission"] = if (isAabBuild) {
            "android.permission.INTERNET"
        } else {
            "android.permission.REQUEST_INSTALL_PACKAGES"
        }
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    packaging {
        jniLibs {
            // Flutter ships no x86 engine. The Discord AAR does, and an x86
            // device would pick that folder and fail to load Flutter.
            excludes += "**/x86/*.so"
        }
    }

    buildTypes {
        release {
            // Use the real release keystore when key.properties exists.
            // Fall back to debug signing so local release builds still work.
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

kotlin {
    compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
}

dependencies {
    implementation("androidx.appfunctions:appfunctions:1.0.0-rc01")
    ksp("androidx.appfunctions:appfunctions-compiler:1.0.0-rc01")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    implementation("androidx.core:core-ktx:1.17.0")
    implementation("com.google.android.gms:play-services-location:21.3.0")
    implementation("com.google.android.gms:play-services-wearable:20.0.1")
    implementation("androidx.work:work-runtime-ktx:2.10.3")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.9.0")
    if (discordSdkAar != null) {
        implementation(files(discordSdkAar))
        // The SDK's sign-in screen uses Custom Tabs; R8 needs the classes.
        implementation("androidx.browser:browser:1.8.0")
    }
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.16")
}

flutter {
    source = "../.."
}

// AGP 9 packages assets for host tests. Flutter 3.44 wires resource consumers,
// but not this new packaging task, to its asset producer.
tasks.configureEach {
    val variant = Regex("package(.+)UnitTestForUnitTest").matchEntire(name)?.groupValues?.get(1)
    if (variant != null) {
        dependsOn("copyFlutterAssets$variant")
    }
}
