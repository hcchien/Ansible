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

    // BouncyCastle splits this OSGi metadata across its provider, utility and
    // PKIX jars. It is Java-module metadata, not Android runtime code, so one
    // copy is sufficient in the APK.
    packaging {
        resources.excludes += "META-INF/versions/9/OSGI-INF/MANIFEST.MF"
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

// The native ZK backend is a source-built, pinned Rust cdylib rather than an
// opaque downloaded binary.  Its ABI files are generated before every Android
// build and are never checked into the repository.
val buildZkPassportNative by tasks.registering(Exec::class) {
    workingDir = file("../zkpassport-prover")
    commandLine("bash", "scripts/build-android.sh")
    environment("ANDROID_NDK_HOME", android.ndkDirectory.absolutePath)
}

tasks.configureEach {
    if (name.startsWith("pre") && name.endsWith("Build")) {
        dependsOn(buildZkPassportNative)
    }
}

dependencies {
    implementation("androidx.webkit:webkit:1.12.1")
    // Google Play Integrity API (classic request). The Relay verifier decodes
    // the token with decodeIntegrityToken and matches requestDetails.nonce.
    implementation("com.google.android.play:integrity:1.6.0")
    // On-device Latin text recognition for the Android passport MRZ camera
    // channel (elix/passport_mrz). Bundled model: no network, no image upload.
    implementation("com.google.mlkit:text-recognition:16.0.1")
    implementation("androidx.camera:camera-camera2:1.6.1")
    implementation("androidx.camera:camera-lifecycle:1.6.1")
    implementation("androidx.camera:camera-view:1.6.1")
    // ICAO 9303 eMRTD protocol stack.  The reader uses only BAC/PACE plus
    // DG1/SOD; it never requests DG2 or other biometric data groups.
    implementation("org.jmrtd:jmrtd:0.8.6")
    implementation("net.sf.scuba:scuba-sc-android:0.0.26")
    implementation("org.bouncycastle:bcprov-jdk18on:1.84")
    implementation("org.bouncycastle:bcpkix-jdk18on:1.84")
}

flutter {
    source = "../.."
}
