import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "moneyjar.phone"
    compileSdk { version = release(37) { minorApiLevel = 1 } }
    defaultConfig {
        applicationId = "local.moneyjar.phone"
        minSdk = 29
        targetSdk = 37
        // Android only installs an update with the same or a higher code, so 1.4.0 becomes 10400.
        versionName = providers.environmentVariable("VERSION").getOrElse("1.4.0")
        versionCode = versionName!!.split(".").map { it.toInt() }.let { it[0] * 10_000 + it.getOrElse(1) { 0 } * 100 + it.getOrElse(2) { 0 } }
    }
    buildTypes {
        release {
            // Signed with this computer's own debug key, so it installs without a Play account. An update must be built on the same computer.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
    buildFeatures { compose = true }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    packaging { resources.excludes += listOf("META-INF/versions/**", "META-INF/*.kotlin_module", "org/bouncycastle/pqc/**", "org/bouncycastle/x509/**") }
    testOptions { unitTests.isIncludeAndroidResources = true }
}

kotlin { compilerOptions { jvmTarget.set(JvmTarget.JVM_17) } }

dependencies {
    implementation(project(":core"))
    implementation(platform("androidx.compose:compose-bom:2026.12.00"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.activity:activity-compose:1.13.1")
    implementation("androidx.camera:camera-camera2:1.7.0")
    implementation("androidx.camera:camera-lifecycle:1.7.0")
    implementation("androidx.camera:camera-view:1.7.0")
    implementation("com.google.zxing:core:3.6.0")

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.18.1")
    testImplementation(platform("androidx.compose:compose-bom:2026.12.00"))
    testImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}

tasks.withType<Test>().configureEach {
    val shots = providers.environmentVariable("MONEYJAR_SHOTS").getOrElse("")
    inputs.property("shots", shots)
    systemProperty("moneyjar.shots", shots)
    inputs.property("mac", providers.environmentVariable("MONEYJAR_MAC_2").getOrElse(""))
    testLogging { events("passed", "failed"); exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL }
}
