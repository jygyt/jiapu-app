import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keyProperties = Properties()
val keyPropertiesFile = rootProject.file("key.properties")
if (keyPropertiesFile.isFile) {
    keyPropertiesFile.reader(Charsets.UTF_8).use { keyProperties.load(it) }
}

fun signingValue(envKey: String, propKey: String): String? {
    val envValue = System.getenv(envKey)?.trim()
    if (!envValue.isNullOrEmpty()) return envValue
    val propValue = keyProperties.getProperty(propKey)?.trim()
    return if (propValue.isNullOrEmpty()) null else propValue
}

val releaseStorePath = signingValue("JIAPU_KEYSTORE_PATH", "storeFile")
val releaseStorePassword = signingValue("JIAPU_KEYSTORE_PASSWORD", "storePassword")
val releaseKeyAlias = signingValue("JIAPU_KEY_ALIAS", "keyAlias")
val releaseKeyPassword = signingValue("JIAPU_KEY_PASSWORD", "keyPassword")
val releaseStoreFile = releaseStorePath?.let { rootProject.file(it) }
val hasReleaseSigning =
    releaseStoreFile != null &&
        releaseStoreFile.isFile &&
        releaseStorePassword != null &&
        releaseKeyAlias != null &&
        releaseKeyPassword != null

if (!hasReleaseSigning) {
    gradle.taskGraph.whenReady {
        val hasReleaseTask = allTasks.any { task ->
            task.project == project && task.name.contains("Release", ignoreCase = true)
        }
        if (hasReleaseTask) {
            throw org.gradle.api.GradleException(
                "Missing release signing config: configure android/key.properties (see android/key.properties.example) or JIAPU_KEYSTORE_* environment variables. Refusing to fall back to debug signing."
            )
        }
    }
}

android {
    namespace = "cn.jiapu.jiapu"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "cn.jiapu.jiapu"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = releaseStoreFile
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
dependencies {
    implementation("com.google.mlkit:text-recognition-chinese:16.0.1")
    implementation("androidx.biometric:biometric:1.1.0")
}
