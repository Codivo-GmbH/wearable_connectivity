// Runtime and test dependencies of the Kotlin core. Applied by this module and
// by the Flutter plugin (../android/build.gradle.kts) so both stay in sync.
dependencies {
    "implementation"("com.google.android.gms:play-services-wearable:19.0.0")
    // RemoteActivityHelper (store on the watch); brings concurrent-futures-ktx for await().
    "implementation"("androidx.wear:wear-remote-interactions:1.2.0")
    // api: the public API uses coroutines (suspend + Flow).
    "api"("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    "implementation"("org.jetbrains.kotlinx:kotlinx-coroutines-play-services:1.10.2")
    "implementation"("org.jetbrains.kotlinx:kotlinx-serialization-json:1.11.0")

    "testImplementation"("junit:junit:4.13.2")
}
