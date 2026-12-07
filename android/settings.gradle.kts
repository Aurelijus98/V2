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
    id("com.android.application") version "9.3.1" apply false
    id("org.jetbrains.kotlin.android") version "2.4.20" apply false
}

// -----------------------------------------------------------------------------
// Mapbox Maven repository (native Maps SDK v11 artifacts, group com.mapbox.*).
//
// MAPBOX_DOWNLOADS_TOKEN — secret token (sk.…) with the DOWNLOADS:READ scope.
// Lookup order, first non-blank value wins:
//   1. Gradle property: ~/.gradle/gradle.properties or -PMAPBOX_DOWNLOADS_TOKEN=…
//   2. Environment variable MAPBOX_DOWNLOADS_TOKEN (CI)
//   3. android/local.properties (git-ignored)
// With a token, requests are sent with Basic auth (username "mapbox"). The
// releases repository also serves public artifacts, so a missing token never
// breaks resolution of the public SDK.
//
// The repository is registered for every Gradle project (app + Flutter plugin
// modules) and filtered to com.mapbox groups, so no other dependency lookup
// ever reaches api.mapbox.com.
// -----------------------------------------------------------------------------
val mapboxDownloadsToken: String? =
    providers.gradleProperty("MAPBOX_DOWNLOADS_TOKEN").orNull?.takeIf { it.isNotBlank() }
        ?: providers.environmentVariable("MAPBOX_DOWNLOADS_TOKEN").orNull?.takeIf { it.isNotBlank() }
        ?: run {
            val localProperties = file("local.properties")
            if (!localProperties.exists()) return@run null
            val properties = java.util.Properties()
            localProperties.inputStream().use { properties.load(it) }
            properties.getProperty("MAPBOX_DOWNLOADS_TOKEN")?.takeIf { it.isNotBlank() }
        }

gradle.beforeProject {
    repositories {
        maven {
            name = "MapboxReleases"
            setUrl("https://api.mapbox.com/downloads/v2/releases/maven")
            content { includeGroupByRegex("com\\.mapbox(\\..+)?") }
            if (mapboxDownloadsToken != null) {
                credentials {
                    username = "mapbox"
                    password = mapboxDownloadsToken
                }
                authentication { create<BasicAuthentication>("basic") }
            }
        }
    }
}

include(":app")
