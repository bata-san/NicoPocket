plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseSigning = listOf(
    "NICOP_ANDROID_KEYSTORE",
    "NICOP_ANDROID_KEYSTORE_PASSWORD",
    "NICOP_ANDROID_KEY_ALIAS",
    "NICOP_ANDROID_KEY_PASSWORD",
).associateWith { providers.environmentVariable(it).orNull }
val hasReleaseSigning = releaseSigning.values.all { !it.isNullOrBlank() }
require(releaseSigning.values.none { !it.isNullOrBlank() } || hasReleaseSigning) {
    "Incomplete NicoPocket release signing configuration"
}
require(providers.environmentVariable("NICOP_REQUIRE_RELEASE_SIGNING").orNull != "1" || hasReleaseSigning) {
    "Distribution builds require the NicoPocket release keystore"
}

android {
    namespace = "app.nicopocket.client"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "app.nicopocket.client"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) create("distribution") {
            storeFile = file(releaseSigning.getValue("NICOP_ANDROID_KEYSTORE")!!)
            storePassword = releaseSigning.getValue("NICOP_ANDROID_KEYSTORE_PASSWORD")
            keyAlias = releaseSigning.getValue("NICOP_ANDROID_KEY_ALIAS")
            keyPassword = releaseSigning.getValue("NICOP_ANDROID_KEY_PASSWORD")
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (hasReleaseSigning) "distribution" else "debug")
        }
    }
}

dependencies {
    val media3 = "1.11.1"
    implementation("androidx.media3:media3-exoplayer-hls:$media3")
    implementation("androidx.media3:media3-ui:$media3")
    implementation("androidx.media3:media3-datasource-okhttp:$media3")
}

flutter {
    source = "../.."
}
