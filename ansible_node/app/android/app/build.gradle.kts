import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use(keystoreProperties::load)
}

android {
    namespace = "io.trisaura.ansible_node"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    buildFeatures {
        // Generates res/values from defaultConfig.resValue (Play Integrity project number).
        resValues = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // Older working copies may contain generated binaries from a previous build.
    packaging.jniLibs.excludes.add("**/libelix_zkpassport.so")

    defaultConfig {
        applicationId = "com.reviz.elix"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // Optional Google Cloud project number linked to the Play Console app,
        // used by the classic Play Integrity request. Google requires it for
        // builds not installed from Google Play (e.g. local debug builds).
        // Set with -PelixPlayIntegrityCloudProjectNumber=<number> or in
        // ~/.gradle/gradle.properties. Empty = use the Play-linked project.
        val playIntegrityCloudProjectNumber =
            (project.findProperty("elixPlayIntegrityCloudProjectNumber") as String?)?.trim().orEmpty()
        require(
            playIntegrityCloudProjectNumber.isEmpty() ||
                playIntegrityCloudProjectNumber.matches(Regex("^[1-9][0-9]{0,18}$"))
        ) { "elixPlayIntegrityCloudProjectNumber must be a decimal Google Cloud project number" }
        resValue("string", "elix_play_integrity_cloud_project_number", playIntegrityCloudProjectNumber)
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = (keystoreProperties["storeFile"] as String?)?.let(::file)
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
        }
    }

}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    implementation("androidx.webkit:webkit:1.12.1")
    // Google Play Integrity API (classic request). The Relay verifier decodes
    // the token with decodeIntegrityToken and matches requestDetails.nonce.
    implementation("com.google.android.play:integrity:1.6.0")
}

flutter {
    source = "../.."
}
