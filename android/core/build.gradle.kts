import org.jetbrains.kotlin.gradle.dsl.JvmTarget

// Plain Kotlin, so the data, encryption and syncing can be tested on a computer without Android.
plugins {
    id("org.jetbrains.kotlin.jvm")
    id("org.jetbrains.kotlin.plugin.serialization")
}

java { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
kotlin { compilerOptions { jvmTarget.set(JvmTarget.JVM_17) } }

dependencies {
    api("org.jetbrains.kotlinx:kotlinx-serialization-json:1.13.0")
    implementation("org.bouncycastle:bcprov-jdk18on:1.87")
    testImplementation(kotlin("test"))
}

tasks.test {
    useJUnitPlatform()
    // Set by scripts/check-android.sh, to sync with the Mac's own code.
    val link = providers.environmentVariable("MONEYJAR_MAC").orNull
    inputs.property("mac", link ?: "")
    testLogging { events("passed", "failed", "skipped"); exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL }
}
