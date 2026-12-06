package dev.milanko.dart_pdf_editor_app

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.ParcelFileDescriptor
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Parla con DartPDF Convertitore (app a parte, con LibreOffice dentro).
 *
 * Il protocollo e' quello di Protocollo.kt del convertitore: servizio
 * collegato con Messenger; si passano due file aperti (documento in
 * ingresso, PDF vuoto in uscita) e si riceve l'esito.
 */
class ConvertitoreClient(private val context: Context) {
    companion object {
        const val PACCHETTO = "dev.milanko.dartpdf.convertitore"
        private const val AZIONE = "dev.milanko.dartpdf.convertitore.CONVERTI"
        private const val MSG_CONVERTI = 1
        private const val MSG_ESITO = 2
        private const val MSG_DIAGNOSTICA = 5
        private const val MSG_DIAGNOSTICA_RISPOSTA = 6
        private const val ESITO_OK = 0
        private const val TEMPO_MASSIMO_MS = 4 * 60 * 1000L
    }

    /** Numero di versione del convertitore installato, -1 se non c'e'. */
    fun versione(): Long = try {
        val info = context.packageManager.getPackageInfo(PACCHETTO, 0)
        if (android.os.Build.VERSION.SDK_INT >= 28) {
            info.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            info.versionCode.toLong()
        }
    } catch (_: PackageManager.NameNotFoundException) {
        -1L
    }

    /** Il convertitore e' installato. */
    fun installato(): Boolean = try {
        context.packageManager.getPackageInfo(PACCHETTO, 0)
        true
    } catch (_: PackageManager.NameNotFoundException) {
        false
    }

    /**
     * Chiede al convertitore cos'e' successo l'ultima volta (fasi e motivo
     * della chiusura). Si usa quando il convertitore muore durante una
     * conversione: riparte da solo al collegamento e risponde. Al massimo 8 s.
     */
    private fun diagnostica(esito: (String?) -> Unit) {
        val gestore = Handler(Looper.getMainLooper())
        val chiuso = AtomicBoolean(false)
        var collegamento: ServiceConnection? = null
        fun concludi(testo: String?) {
            if (!chiuso.compareAndSet(false, true)) return
            gestore.removeCallbacksAndMessages(null)
            try {
                collegamento?.let { context.unbindService(it) }
            } catch (_: Exception) {
            }
            esito(testo)
        }
        val risposte = Messenger(Handler(Looper.getMainLooper()) { msg ->
            if (msg.what == MSG_DIAGNOSTICA_RISPOSTA) concludi(msg.data?.getString("testo"))
            true
        })
        collegamento = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
                try {
                    Messenger(service).send(Message.obtain(null, MSG_DIAGNOSTICA).apply { replyTo = risposte })
                } catch (_: Exception) {
                    concludi(null)
                }
            }

            override fun onServiceDisconnected(name: ComponentName?) {}
        }
        val intent = Intent(AZIONE).setPackage(PACCHETTO)
        if (!context.bindService(intent, collegamento, Context.BIND_AUTO_CREATE)) {
            concludi(null)
            return
        }
        gestore.postDelayed({ concludi(null) }, 8000L)
    }

    /**
     * Converte [bytes] in PDF; [fine] riceve il PDF oppure il motivo
     * dell'errore e, se c'e', il dettaglio per il Log.
     */
    fun converti(bytes: ByteArray, nome: String, fine: (ByteArray?, String?, String?) -> Unit) {
        val cartella = File(context.cacheDir, "convertitore").apply { mkdirs() }
        val sigla = System.nanoTime()
        val ingresso = File(cartella, "ingresso-$sigla")
        val uscita = File(cartella, "uscita-$sigla.pdf")
        try {
            ingresso.writeBytes(bytes)
            uscita.createNewFile()
        } catch (e: Exception) {
            fine(null, "non riesco a preparare i file: ${e.message}", null)
            return
        }

        val gestore = Handler(Looper.getMainLooper())
        val chiuso = AtomicBoolean(false)
        var collegamento: ServiceConnection? = null
        var pfdIngresso: ParcelFileDescriptor? = null
        var pfdUscita: ParcelFileDescriptor? = null

        fun concludi(
            pdf: ByteArray?,
            errore: String?,
            conDiagnostica: Boolean = false,
            dettagli: String? = null,
        ) {
            if (!chiuso.compareAndSet(false, true)) return
            gestore.removeCallbacksAndMessages(null)
            try {
                collegamento?.let { context.unbindService(it) }
            } catch (_: Exception) {
            }
            pfdIngresso?.close()
            pfdUscita?.close()
            ingresso.delete()
            uscita.delete()
            if (conDiagnostica) {
                diagnostica { testo -> fine(pdf, errore, testo) }
            } else {
                fine(pdf, errore, dettagli)
            }
        }

        val risposte = Messenger(Handler(Looper.getMainLooper()) { msg ->
            if (msg.what == MSG_ESITO) {
                if (msg.arg1 == ESITO_OK) {
                    val pdf = try {
                        uscita.readBytes()
                    } catch (_: Exception) {
                        null
                    }
                    if (pdf == null || pdf.isEmpty()) {
                        concludi(null, "il convertitore non ha prodotto il PDF", true)
                    } else {
                        concludi(pdf, null)
                    }
                } else {
                    // Prima riga = motivo breve per lo schermo; il resto (errore Java
                    // con le righe dello stack) va nel Log come dettaglio.
                    val errore = msg.data?.getString("errore")
                        ?: "conversione non riuscita (codice ${msg.arg1})"
                    val resto = errore.substringAfter('\n', "")
                    concludi(null, errore.lineSequence().first(), false, resto.ifEmpty { null })
                }
            }
            true
        })

        collegamento = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
                try {
                    pfdIngresso = ParcelFileDescriptor.open(ingresso, ParcelFileDescriptor.MODE_READ_ONLY)
                    pfdUscita = ParcelFileDescriptor.open(uscita, ParcelFileDescriptor.MODE_READ_WRITE)
                    val dati = Bundle().apply {
                        putParcelable("ingresso", pfdIngresso)
                        putParcelable("uscita", pfdUscita)
                        putString("nome", nome)
                    }
                    val richiesta = Message.obtain(null, MSG_CONVERTI).apply {
                        data = dati
                        replyTo = risposte
                    }
                    Messenger(service).send(richiesta)
                } catch (e: Exception) {
                    concludi(null, "richiesta al convertitore non riuscita: ${e.message}", true)
                }
            }

            override fun onServiceDisconnected(name: ComponentName?) {
                concludi(null, "il convertitore si e' chiuso durante la conversione", true)
            }
        }

        val intent = Intent(AZIONE).setPackage(PACCHETTO)
        if (!context.bindService(intent, collegamento, Context.BIND_AUTO_CREATE)) {
            concludi(null, "non riesco a collegarmi al convertitore", false)
            return
        }
        gestore.postDelayed(
            { concludi(null, "la conversione ha superato i 4 minuti", true) },
            TEMPO_MASSIMO_MS,
        )
    }
}
