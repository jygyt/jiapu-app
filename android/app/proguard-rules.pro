# Keep app entry points, MethodChannel host, and BroadcastReceiver
-keep class cn.jiapu.jiapu.** { *; }

# Keep Flutter plugin entry points & ignore optional Play Store deferred component stubs
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.plugins.** { *; }
-dontwarn com.google.android.play.core.**

# Keep AndroidX FileProvider & BiometricPrompt classes
-keep class androidx.core.content.FileProvider { *; }
-keep class androidx.biometric.** { *; }

# Keep sqflite & file_picker plugin entry points
-keep class com.tekartik.sqflite.** { *; }
-keep class com.mr.flutter.plugin.filepicker.** { *; }

# Keep ML Kit Chinese text recognition models & native bridges
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_text_common.** { *; }
-dontwarn com.google.mlkit.**
-dontwarn com.google.android.gms.**
