import java.util.Base64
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

// Flutter passes --dart-define as a comma-separated list of base64 values.
// Reject duplicates before choosing an app ID or signing configuration: Dart
// can otherwise use a later value than the native shell. The 18-byte key,
// including '=', encodes to an exact base64 prefix with no padding.
val superAlphaPrefix = Base64.getEncoder().encodeToString("YABUS_SUPER_ALPHA=".toByteArray())
val superAlphaDefines = providers.gradleProperty("dart-defines").orNull.orEmpty().split(',')
    .filter { it.startsWith(superAlphaPrefix) }
require(superAlphaDefines.size <= 1) {
    "Specify YABUS_SUPER_ALPHA only once across --dart-define and --dart-define-from-file."
}
val superAlpha = superAlphaDefines.singleOrNull() ==
    Base64.getEncoder().encodeToString("YABUS_SUPER_ALPHA=true".toByteArray())

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val useReleaseSigning = !superAlpha && keystorePropertiesFile.exists()
if (useReleaseSigning) {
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
// Lets a test build install next to the store build: -PappIdSuffix=.discordexp
val appIdSuffixOverride = if (superAlpha) {
    ".superalpha"
} else {
    ((findProperty("appIdSuffix") as String?) ?: System.getenv("APP_ID_SUFFIX"))
        ?.takeIf { it.isNotBlank() }
}

// The checked-in Firebase client only matches the store application ID.
// A parallel test install may opt in with a separately registered client.
if (appIdSuffixOverride == null ||
    (!superAlpha && providers.gradleProperty("firebaseForSuffixedBuild").orNull == "true")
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

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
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
        manifestPlaceholders["appLabel"] = when {
            superAlpha -> "YABus Super Alpha"
            appIdSuffixOverride != null -> "YABus Discord 測試"
            else -> "YABus"
        }
        manifestPlaceholders["appLinkScheme"] = if (superAlpha) "yabus-superalpha" else "yabus"
        manifestPlaceholders["appLinkHost"] = if (superAlpha) "superalpha.invalid" else "busapp.avianjay.sbs"
        manifestPlaceholders["verifyAppLinks"] = (!superAlpha).toString()
        manifestPlaceholders["initializeMobileAds"] = (!superAlpha).toString()

        val isAabBuild = System.getenv("APP_BUILD_AAB") == "true" || project.hasProperty("APP_BUILD_AAB")
        manifestPlaceholders["installPackagesPermission"] = if (isAabBuild || superAlpha) {
            "android.permission.INTERNET"
        } else {
            "android.permission.REQUEST_INSTALL_PACKAGES"
        }
    }

    signingConfigs {
        if (useReleaseSigning) {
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
            // Super Alpha never reads or uses the production signing key.
            // Fall back to debug signing so local release builds still work.
            signingConfig = if (useReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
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
