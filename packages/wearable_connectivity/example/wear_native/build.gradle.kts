// Native Wear OS counterpart of the example app (same applicationId as the
// Flutter app, so the Data Layer pairs it with the phone app).
plugins {
    id("com.android.application") version "9.1.0"
}

android {
    namespace = "de.codivo.wearableconnectivity.example"
    compileSdk = 36

    defaultConfig {
        applicationId = "de.codivo.wearableconnectivity.example"
        minSdk = 30
        targetSdk = 36
        versionCode = 1
        versionName = "1.0.0"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("de.codivo.wearableconnectivity:wearable-connectivity:0.2.0")
    // Typed objects: the app brings the protobuf runtime (see src/main/java/example).
    implementation("com.google.protobuf:protobuf-javalite:4.33.1")
}
