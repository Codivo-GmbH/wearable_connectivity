pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "wear_native"

// The Kotlin core of wearable_connectivity_wearos, built from source until it
// is published (de.codivo.wearableconnectivity:wearable-connectivity).
includeBuild("../../../wearable_connectivity_wearos/wear")
