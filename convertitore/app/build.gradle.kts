import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

// Firma permanente: la CI scrive key.properties (stessa chiave dell'app).
// Senza, l'APK si firma con la chiave di debug.
val chiave = rootProject.file("key.properties")
val proprieta = Properties().apply {
    if (chiave.exists()) chiave.inputStream().use { load(it) }
}

android {
    namespace = "dev.milanko.dartpdf.convertitore"
    compileSdk = 35

    defaultConfig {
        applicationId = "dev.milanko.dartpdf.convertitore"
        minSdk = 26
        targetSdk = 35
        versionCode = 1
        versionName = "0.1.0"

        // LibreOffice si compila solo per i telefoni a 64 bit.
        ndk {
            abiFilters += listOf("arm64-v8a")
        }
    }

    signingConfigs {
        if (chiave.exists()) {
            create("permanente") {
                storeFile = file(proprieta.getProperty("storeFile"))
                storePassword = proprieta.getProperty("storePassword")
                keyAlias = proprieta.getProperty("keyAlias")
                keyPassword = proprieta.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            signingConfig = if (chiave.exists()) {
                signingConfigs.getByName("permanente")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    // Come nel Viewer di LibreOffice: le librerie native vengono estratte
    // all'installazione (non lette dentro l'APK).
    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }
}
