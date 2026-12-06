# ML Kit discovers these classes by name from AndroidManifest.xml and calls
# getDeclaredConstructor().newInstance(). AGP 9's strict R8 full mode no longer
# implicitly keeps the no-argument constructor when a class is kept. Without
# this rule CommonComponentRegistrar survives but its constructor does not:
# ML Kit initialization fails and every document scan throws before launch.
-keep,allowoptimization class com.google.mlkit.** implements com.google.firebase.components.ComponentRegistrar {
    public <init>();
}

# shared_preferences (Android) is reached from Dart through JNI, which looks
# the Kotlin methods up by their original signature. R8 renamed
# kotlin.coroutines.Continuation (seen as "La9;" in the built app), so every
# read/write of the settings, the recent files and the WhatsApp contacts
# failed with NoSuchMethodError in the release build.
-keep class kotlin.coroutines.Continuation { *; }
-keep class io.flutter.plugins.sharedpreferences.** { *; }

# Seconda parte: Dart raggiunge questi plugin tramite JNI, che cerca le classi
# Kotlin per nome. R8 le eliminava (CoroutineSingletons) o le rinominava, e
# ogni lettura/scrittura delle impostazioni falliva. Si tengono intere le
# librerie coinvolte e si disattiva il rinominare dei nomi.
-keep class kotlin.** { *; }
-keep class kotlinx.coroutines.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class androidx.datastore.** { *; }
-keep class com.github.dart_lang.jni.** { *; }
-dontwarn kotlin.**
-dontwarn kotlinx.coroutines.**
-dontobfuscate

# LibreOffice: le librerie native cercano queste classi Java per nome (JNI).
-keep class org.libreoffice.kit.** { *; }
-keep class dev.milanko.dart_pdf_editor_app.ConversioneService { *; }
