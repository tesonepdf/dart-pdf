package dev.milanko.dart_pdf_editor_app

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Rect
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
            val tiles = call.argument<Int>("tiles") ?: 1
            val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
            val words = mutableListOf<Map<String, Any>>()
            val areas = areas(bitmap.width, bitmap.height, tiles)

            fun finish(error: Exception?) {
                recognizer.close()
                bitmap.recycle()
                if (error == null) result.success(words)
                else result.error("ocr_failed", error.toString(), null)
            }

            // Un'area alla volta, per non riempire la memoria.
            fun read(index: Int) {
                if (index == areas.size) return finish(null)
                val area = areas[index]
                // La pagina intera resta com'e'; i riquadri si ingrandiscono.
                val scale = if (index == 0) 1 else 2
                val part = if (index == 0) bitmap else {
                    val crop = Bitmap.createBitmap(
                        bitmap, area.left, area.top, area.width(), area.height(),
                    )
                    val big = Bitmap.createScaledBitmap(
                        crop, area.width() * scale, area.height() * scale, true,
                    )
                    crop.recycle()
                    big
                }
                recognizer.process(InputImage.fromBitmap(part, 0))
                    .addOnSuccessListener { text ->
                        for (line in text.textBlocks.flatMap { it.lines }) {
                            for (word in line.elements) {
                                val box = word.boundingBox ?: continue
                                words.add(
                                    mapOf(
                                        "text" to word.text,
                                        "left" to area.left + box.left / scale,
                                        "top" to area.top + box.top / scale,
                                        "right" to area.left + box.right / scale,
                                        "bottom" to area.top + box.bottom / scale,
                                    ),
                                )
                            }
                        }
                        if (part !== bitmap) part.recycle()
                        read(index + 1)
                    }
                    .addOnFailureListener { finish(it) }
            }
            read(0)
        }
    }

    /** La pagina intera e poi i riquadri, sovrapposti per non tagliare parole. */
    private fun areas(width: Int, height: Int, tiles: Int): List<Rect> {
        val areas = mutableListOf(Rect(0, 0, width, height))
        if (tiles < 2) return areas
        val w = width / tiles
        val h = height / tiles
        for (row in 0 until tiles) {
            for (column in 0 until tiles) {
                areas.add(
                    Rect(
                        maxOf(0, column * w - w / 8),
                        maxOf(0, row * h - h / 8),
                        minOf(width, (column + 1) * w + w / 8),
                        minOf(height, (row + 1) * h + h / 8),
                    ),
                )
            }
        }
        return areas
    }
}
