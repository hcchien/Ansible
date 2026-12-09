pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.0.1" apply false
    id("org.jetbrains.kotlin.android") version "2.3.20" apply false
}

include(":app")

// These locked releases still apply standalone KGP. Compile their original
// Android sources with AGP's Kotlin support until we upgrade the Dart packages.
val plusPluginBackports = mapOf(
    "device_info_plus" to "12.4.0",
    "package_info_plus" to "9.0.1",
    "share_plus" to "12.0.2",
)
for ((name, version) in plusPluginBackports) {
    val module = findProject(":$name") ?: continue
    val pubspec = module.projectDir.parentFile.resolve("pubspec.yaml")
    if (pubspec.readLines().any { it.trimEnd() == "version: $version" }) {
        module.buildFileName = file("gradle/plus-plugins.gradle")
            .relativeTo(module.projectDir).path
    }
}
