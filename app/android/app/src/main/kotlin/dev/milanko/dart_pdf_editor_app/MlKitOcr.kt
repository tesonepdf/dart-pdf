package dev.milanko.dart_pdf_editor_app

import android.graphics.BitmapFactory
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** OCR veloce: riceve la pagina in PNG, rende le righe con il loro riquadro. */
object MlKitOcr {
    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "dev.milanko.dartpdf/mlkit").setMethodCallHandler { call, result ->
            val png = call.argument<ByteArray>("png")
            if (call.method != "recognize" || png == null) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val bitmap = BitmapFactory.decodeByteArray(png, 0, png.size)
            if (bitmap == null) {
                result.error("ocr_failed", "immagine non valida", null)
                return@setMethodCallHandler
            }
            val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
            recognizer.process(InputImage.fromBitmap(bitmap, 0))
                .addOnSuccessListener { text ->
                    result.success(text.textBlocks.flatMap { it.lines }.mapNotNull { line ->
                        line.boundingBox?.let {
                            mapOf(
                                "text" to line.text,
                                "left" to it.left,
                                "top" to it.top,
                                "right" to it.right,
                                "bottom" to it.bottom,
                            )
                        }
                    })
                }
                .addOnFailureListener { result.error("ocr_failed", it.toString(), null) }
                .addOnCompleteListener {
                    recognizer.close()
                    bitmap.recycle()
                }
        }
    }
}
