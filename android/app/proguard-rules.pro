# Keep TinyASR JNI bridge and Android entrypoints
-keep class page.puzzak.speech.TinyAsrNative {
    *;
}
-keep class page.puzzak.speech.TinyAsrRecognitionService {
    *;
}
-keep class page.puzzak.speech.SpeechApplication {
    *;
}

# Keep ONNX Runtime Java/JNI bindings
-keep class ai.onnxruntime.** {
    *;
}
-dontwarn ai.onnxruntime.**

# Keep Flutter embedding and plugin classes (including m3x_mesh)
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class **.*m3x_mesh*.** { *; }
-keep class * implements io.flutter.embedding.engine.plugins.FlutterPlugin { *; }

# Flutter deferred components optional Play Core references
-dontwarn com.google.android.play.core.**
