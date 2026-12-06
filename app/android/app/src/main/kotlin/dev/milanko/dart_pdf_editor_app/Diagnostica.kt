package dev.milanko.dart_pdf_editor_app

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Per capire perche' una conversione e' fallita anche quando il processo
 * muore (errore nativo di LibreOffice, poca memoria): prima di ogni fase si
 * scrive su file a che punto si e' arrivati; se il file c'e' ancora al
 * giro dopo, il processo e' morto in quella fase. In piu' si legge da Android
 * il motivo della chiusura (da Android 11).
 */
object Diagnostica {
    private fun file(c: Context) = File(c.filesDir, "ultima-conversione.txt")

    private val ora get() = SimpleDateFormat("HH:mm:ss.SSS", Locale.ITALY).format(Date())

    /** Una nuova conversione: azzera le fasi. */
    fun inizio(c: Context, descrizione: String) {
        file(c).writeText("$ora inizio: $descrizione\n")
    }

    fun fase(c: Context, testo: String) {
        file(c).appendText("$ora $testo\n")
    }

    /** Conversione finita (bene o con un errore gestito): niente da segnalare. */
    fun fine(c: Context) {
        file(c).delete()
    }

    /** Fasi dell'ultima conversione non finita e motivo delle ultime chiusure. */
    fun testo(c: Context): String {
        val b = StringBuilder()
        val f = file(c)
        if (f.exists()) {
            b.append("Ultima conversione NON finita, fasi:\n").append(f.readText())
        } else {
            b.append("Nessuna conversione rimasta a meta'.\n")
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val am = c.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val chiusure = try {
                am.getHistoricalProcessExitReasons(c.packageName, 0, 3)
            } catch (_: Exception) {
                emptyList()
            }
            for (info in chiusure) {
                // Solo il processo di conversione (l'app principale ha altre chiusure).
                if (info.processName?.endsWith(":conversione") != true) continue
                b.append("Chiusura del processo: ").append(motivo(info.reason))
                b.append(", stato ").append(info.status)
                b.append(", ").append(info.description ?: "senza descrizione")
                b.append(", ").append(SimpleDateFormat("dd/MM HH:mm:ss", Locale.ITALY).format(Date(info.timestamp)))
                b.append('\n')
                if (info.reason == ApplicationExitInfo.REASON_CRASH_NATIVE) {
                    val traccia = try {
                        info.traceInputStream?.use { it.readBytes() }
                    } catch (_: Exception) {
                        null
                    }
                    if (traccia != null) {
                        // La traccia nativa e' binaria: si tengono solo i testi leggibili.
                        val leggibile = String(traccia, Charsets.ISO_8859_1)
                            .replace(Regex("[^\\x20-\\x7E\\n]+"), " ")
                            .replace(Regex(" {2,}"), " ")
                        b.append("Traccia nativa: ").append(leggibile.take(3500)).append('\n')
                    }
                }
            }
        }
        return b.toString()
    }

    private fun motivo(r: Int) = when (r) {
        ApplicationExitInfo.REASON_CRASH -> "errore Java (CRASH)"
        ApplicationExitInfo.REASON_CRASH_NATIVE -> "errore nativo (CRASH_NATIVE)"
        ApplicationExitInfo.REASON_ANR -> "non risponde (ANR)"
        ApplicationExitInfo.REASON_LOW_MEMORY -> "poca memoria (LOW_MEMORY)"
        ApplicationExitInfo.REASON_SIGNALED -> "chiuso da un segnale (SIGNALED)"
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "troppe risorse (EXCESSIVE_RESOURCE_USAGE)"
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "avvio non riuscito (INITIALIZATION_FAILURE)"
        ApplicationExitInfo.REASON_DEPENDENCY_DIED -> "dipendenza chiusa (DEPENDENCY_DIED)"
        ApplicationExitInfo.REASON_USER_REQUESTED -> "chiuso dall'utente (USER_REQUESTED)"
        ApplicationExitInfo.REASON_USER_STOPPED -> "fermato dall'utente (USER_STOPPED)"
        ApplicationExitInfo.REASON_EXIT_SELF -> "uscito da solo (EXIT_SELF)"
        else -> "altro ($r)"
    }
}
