// Sources keep upstream's layout and Kotlin packages (org.lineageos.pcterminal) so upstream fixes merge; the
// installed app is org.dessert86.linux, "Dessert Linux". Signing: linux/build_app.sh passes the key outside the repo.
plugins {
    id("com.android.application") version "8.7.3"
    id("org.jetbrains.kotlin.android") version "2.0.21"
    id("org.jetbrains.kotlin.plugin.compose") version "2.0.21"
}

android {
    namespace = "org.lineageos.pcterminal"
    compileSdk = 35
    buildToolsVersion = "35.0.0"
    defaultConfig {
        applicationId = "org.dessert86.linux"
        minSdk = 33
        targetSdk = 35
        versionCode = (findProperty("dessertVersionCode") as String? ?: "1").toInt()
        versionName = findProperty("dessertVersionName") as String? ?: "1.0"
    }
    sourceSets["main"].apply {
        manifest.srcFile("AndroidManifest.xml")
        java.srcDirs("src", "core/src")
        kotlin.srcDirs("src", "core/src")
        res.srcDirs("res")
    }
    // Upstream's host tests of core/ (VT parser, protocol client, formats): ./gradlew testDebugUnitTest
    sourceSets["test"].apply {
        java.srcDirs("core/tests")
        kotlin.srcDirs("core/tests")
    }
    signingConfigs {
        create("dessert") {
            storeFile = (findProperty("dessertKeystore") as String?)?.let { file(it) }
            storePassword = findProperty("dessertKeystorePass") as String?
            keyAlias = "dessert-linux"
            keyPassword = findProperty("dessertKeystorePass") as String?
            storeType = "pkcs12"
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.getByName("dessert")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
        // Soong builds upstream with these opted in.
        freeCompilerArgs += listOf(
            "-opt-in=androidx.compose.foundation.layout.ExperimentalLayoutApi",
            "-opt-in=androidx.compose.material3.ExperimentalMaterial3Api",
        )
    }
    packaging { resources.excludes += "/META-INF/{AL2.0,LGPL2.1}" }
    lint { checkReleaseBuilds = false }
    dependenciesInfo { includeInApk = false; includeInBundle = false }
}

dependencies {
    val bom = platform("androidx.compose:compose-bom:2024.12.01")
    implementation(bom)
    implementation("androidx.compose.runtime:runtime")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.foundation:foundation-layout")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-core")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.lifecycle:lifecycle-viewmodel-ktx:2.8.7")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    implementation("org.tukaani:xz:1.10")
    testImplementation("junit:junit:4.13.2")
}
