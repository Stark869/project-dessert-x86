// Dessert Linux apps (CapivaOS's PcWayland compositor). Sources keep upstream's layout and Kotlin packages
// (org.lineageos.pcwayland) so upstream fixes merge; the installed app is org.dessert86.wayland. The JNI library comes
// from linux/build_compositor_native.sh (NDK + wayland-scanner in Docker); linux/build_compositor_app.sh runs both.
plugins {
    id("com.android.application") version "8.7.3"
    id("org.jetbrains.kotlin.android") version "2.0.21"
}

android {
    namespace = "org.lineageos.pcwayland"
    compileSdk = 36
    buildToolsVersion = "35.0.0"
    defaultConfig {
        applicationId = "org.dessert86.wayland"
        minSdk = 34
        targetSdk = 35
        versionCode = (findProperty("dessertVersionCode") as String? ?: "1").toInt()
        versionName = findProperty("dessertVersionName") as String? ?: "1.0"
        ndk { abiFilters += "x86_64" }
    }
    sourceSets["main"].apply {
        manifest.srcFile("AndroidManifest.xml")
        java.srcDirs("src", "core/src")
        kotlin.srcDirs("src", "core/src")
        res.srcDirs("res")
        jniLibs.srcDirs(findProperty("dessertJniDir") as String? ?: "../../../../../build/capiva-deps/compositor-jni")
    }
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
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.getByName("dessert")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    packaging { jniLibs.useLegacyPackaging = false }
    lint { checkReleaseBuilds = false }
    dependenciesInfo { includeInApk = false; includeInBundle = false }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
}
