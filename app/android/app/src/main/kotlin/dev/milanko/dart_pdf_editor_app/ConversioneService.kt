package dev.milanko.dart_pdf_editor_app

import android.app.Service
import android.content.Intent
import android.content.res.AssetManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.ParcelFileDescriptor
import org.libreoffice.kit.Document
import org.libreoffice.kit.LibreOfficeKit
import org.libreoffice.kit.Office
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * Riceve da DartPDF un documento e restituisce il PDF.
 *
 * Il motore e' LibreOffice (LibreOfficeKit), compilato per Android: carica il
 * documento e lo salva come PDF. LibreOfficeKit va usato sempre dallo stesso
 * thread, per questo le conversioni passano da un executor a un solo thread.
 */
class ConversioneService : Service() {
    // LibreOffice usa molto stack: un thread Java normale (1 MB) non basta.
    private val lavoro = Executors.newSingleThreadExecutor { r ->
        Thread(null, r, "lok", 64L * 1024 * 1024)
    }

    private val gestore = Handler(Looper.getMainLooper()) { msg ->
        when (msg.what) {
            Conversione.MSG_DIAGNOSTICA -> rispondiDiagnostica(msg)
            Conversione.MSG_CONVERTI -> avviaConversione(msg)
        }
        true
    }

    private val messenger = Messenger(gestore)

    override fun onBind(intent: Intent?): IBinder = messenger.binder

    override fun onDestroy() {
        lavoro.shutdownNow()
        super.onDestroy()
    }

    private fun rispondiDiagnostica(msg: Message) {
        val risposta = Message.obtain(null, Conversione.MSG_DIAGNOSTICA_RISPOSTA)
        risposta.data = Bundle().apply {
            putString(Conversione.CHIAVE_TESTO, Diagnostica.testo(this@ConversioneService))
        }
        try {
            msg.replyTo?.send(risposta)
        } catch (_: Exception) {
        }
    }

    private fun avviaConversione(msg: Message) {
        val dati = msg.data
        val ingresso = dati.getParcelable<ParcelFileDescriptor>(Conversione.CHIAVE_INGRESSO)
        val uscita = dati.getParcelable<ParcelFileDescriptor>(Conversione.CHIAVE_USCITA)
        val nome = dati.getString(Conversione.CHIAVE_NOME).orEmpty()
        val rispondiA = msg.replyTo
        ultimoRichiedente = rispondiA
        lavoro.execute {
            val (esito, errore) = try {
                converti(ingresso, uscita, nome)
            } catch (e: Exception) {
                Conversione.ESITO_ERRORE to (e.toString() + "\n" + e.stackTrace.take(8).joinToString("\n"))
            } finally {
                ingresso?.close()
                uscita?.close()
            }
            val risposta = Message.obtain(null, Conversione.MSG_ESITO, esito, 0)
            risposta.data = Bundle().apply {
                if (errore != null) putString(Conversione.CHIAVE_ERRORE, errore)
            }
            try {
                rispondiA?.send(risposta)
            } catch (_: Exception) {
            }
        }
    }

    /** Quanto puo' durare una conversione prima di arrendersi. */
    private val tempoMassimoMs = 3 * 60 * 1000L

    /** Esito e, se non e' andata, il motivo. */
    private fun converti(
        ingresso: ParcelFileDescriptor?,
        uscita: ParcelFileDescriptor?,
        nome: String,
    ): Pair<Int, String?> {
        if (ingresso == null || uscita == null) {
            return Conversione.ESITO_ERRORE to "file mancanti nella richiesta"
        }
        val estensione = nome.substringAfterLast('.', "").lowercase()
        if (estensione !in Conversione.FORMATI) {
            return Conversione.ESITO_FORMATO_NON_SUPPORTATO to "formato .$estensione non supportato"
        }

        Diagnostica.inizio(this, "$nome (${nome.substringAfterLast('.', "")}), ${ingresso.statSize / 1024} KB")
        val cartella = File(cacheDir, "lavoro-${System.nanoTime()}").apply { mkdirs() }
        // Se LibreOffice si pianta, non si puo' interrompere dal Java: dopo il
        // tempo massimo si risponde e si chiude il processo (riparte al prossimo uso).
        val controllo = Runnable {
            rispondiTempoScaduto()
            android.os.Process.killProcess(android.os.Process.myPid())
        }
        gestore.postDelayed(controllo, tempoMassimoMs)
        try {
            val sorgente = File(cartella, "documento.$estensione")
            FileInputStream(ingresso.fileDescriptor).use { dentro ->
                sorgente.outputStream().use { fuori -> dentro.copyTo(fuori) }
            }

            preparaRisorse()
            Diagnostica.fase(this, "file copiato, avvio LibreOffice")
            LibreOfficeKit.initializeLibrary()
            Diagnostica.fase(this, "libreria caricata")
            LibreOfficeKit.putenv("SAL_LOK_OPTIONS=compact_fonts")
            LibreOfficeKit.init(applicationContext)
            Diagnostica.fase(this, "LibreOffice avviato, apro il documento")
            val ufficio = Office(LibreOfficeKit.getLibreOfficeKitHandle())
            val documento: Document = ufficio.documentLoad(sorgente.absolutePath)
                ?: return Conversione.ESITO_ERRORE to
                    "LibreOffice non riesce ad aprire il file: ${ufficio.error}"
            val pdf = File(cartella, "documento.pdf")
            try {
                // Fogli di calcolo: ogni foglio su una pagina sola del PDF, non
                // spezzato su piu' pagine (opzione FullSheetPreview di LOK, che
                // attiva SinglePageSheets del filtro PDF di Calc).
                val opzioni = if (documento.documentType == Document.DOCTYPE_SPREADSHEET) {
                    ",FullSheetPreview=trueFULLSHEETPREVEND"
                } else {
                    ""
                }
                Diagnostica.fase(this, "documento aperto, salvo il PDF")
                documento.saveAs("file://" + pdf.absolutePath, "pdf", opzioni)
            } finally {
                documento.destroy()
            }
            if (!pdf.exists() || pdf.length() == 0L) {
                return Conversione.ESITO_ERRORE to "LibreOffice non ha prodotto il PDF: ${ufficio.error}"
            }
            FileOutputStream(uscita.fileDescriptor).use { fuori ->
                pdf.inputStream().use { dentro -> dentro.copyTo(fuori) }
                fuori.flush()
            }
            return Conversione.ESITO_OK to null
        } finally {
            // Se il processo muore la riga non arriva qui: il file resta e dice dove.
            Diagnostica.fine(this)
            gestore.removeCallbacks(controllo)
            cartella.deleteRecursively()
        }
    }

    /**
     * LibreOffice cerca i suoi file di registro (servizi, tipi, configurazione)
     * nella cartella dati dell'app, non dentro l'APK. Il Viewer di LibreOffice
     * copia assets/unpack li' prima di avviarsi; senza questa copia l'avvio si
     * ferma con DeploymentException. Si rifa' a ogni nuova versione dell'app.
     */
    private fun preparaRisorse() {
        val info = packageManager.getPackageInfo(packageName, 0)
        val versione = (if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else @Suppress("DEPRECATION") info.versionCode.toLong())
            .toString() + "-" + info.lastUpdateTime
        val dati = applicationInfo.dataDir
        val segno = File(dati, "risorse-libreoffice.txt")
        if (segno.exists() && segno.readText() == versione) return
        Diagnostica.fase(this, "copio le risorse di LibreOffice (assets/unpack)")
        if (!copiaDaAssets(assets, "unpack", dati)) {
            throw IllegalStateException("copia delle risorse di LibreOffice non riuscita")
        }
        segno.writeText(versione)
        Diagnostica.fase(this, "risorse copiate")
    }

    private fun copiaDaAssets(gestore: AssetManager, da: String, verso: String): Boolean {
        return try {
            var ok = true
            for (nome in gestore.list(da) ?: emptyArray()) {
                val percorso = "$da/$nome"
                val destinazione = File(verso, nome)
                if ((gestore.list(percorso) ?: emptyArray()).isEmpty()) {
                    File(verso).mkdirs()
                    gestore.open(percorso).use { dentro ->
                        destinazione.outputStream().use { fuori -> dentro.copyTo(fuori) }
                    }
                } else {
                    ok = copiaDaAssets(gestore, percorso, destinazione.path) && ok
                }
            }
            ok
        } catch (_: Exception) {
            false
        }
    }

    /** Messaggio all'ultimo richiedente: la conversione e' scaduta. */
    @Volatile
    private var ultimoRichiedente: Messenger? = null

    private fun rispondiTempoScaduto() {
        val risposta = Message.obtain(null, Conversione.MSG_ESITO, Conversione.ESITO_TEMPO_SCADUTO, 0)
        risposta.data = Bundle().apply {
            putString(Conversione.CHIAVE_ERRORE, "la conversione ha superato i 3 minuti")
        }
        try {
            ultimoRichiedente?.send(risposta)
        } catch (_: Exception) {
        }
    }
}
