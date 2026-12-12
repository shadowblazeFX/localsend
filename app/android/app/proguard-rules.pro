# Beam R8 / ProGuard keep rules
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class io.flutter.embedding.** { *; }

# Keep Beam Android native classes & MethodChannel handlers
-keep class org.localsend.localsend_app.** { *; }

# Keep foreground service & plugin receivers/activities
-keep class com.pravera.flutter_foreground_task.** { *; }
-keep class com.crazecoder.openfile.** { *; }
-keep class com.fluttercandies.photo_manager.** { *; }
-keep class com.shoutsocial.share_handler.** { *; }

# Keep native methods & Kotlin metadata
-keepclasseswithmembernames class * {
    native <methods>;
}
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod

# Ignore optional Play Core deferred component & compile-only annotations referenced by Flutter
-dontwarn com.google.android.play.core.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn com.google.j2objc.annotations.**
-dontwarn org.codehaus.mojo.animal_sniffer.**
-dontwarn javax.annotation.**
-dontwarn org.bouncycastle.**
-dontwarn org.conscrypt.**
-dontwarn org.openjsse.**
