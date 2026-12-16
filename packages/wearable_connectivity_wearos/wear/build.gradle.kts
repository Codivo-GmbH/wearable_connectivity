// Kotlin core shared by the Flutter plugin (compiled into it via sourceSets, see
// ../android/build.gradle.kts) and native Wear OS apps (Gradle includeBuild).
plugins {
    id("com.android.library") version "9.1.0"
}

group = "de.codivo.wearableconnectivity"
version = "0.1.0"

android {
    namespace = "de.codivo.wearableconnectivity"
    compileSdk = 36

    defaultConfig {
        minSdk = 24
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            // Typed objects need protobuf; kept out of the Flutter plugin.
            kotlin.srcDirs("src/typed/kotlin")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

apply(from = "dependencies.gradle.kts")

dependencies {
    "compileOnly"("com.google.protobuf:protobuf-javalite:4.33.1")
    "testImplementation"("com.google.protobuf:protobuf-javalite:4.33.1")
}
