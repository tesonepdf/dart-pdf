package dev.milanko.dartpdf.convertitore

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import android.view.Gravity
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import java.io.File

/**
 * Schermata semplice: dice a cosa serve l'app e permette di provare una
 * conversione. La prova usa lo stesso servizio e lo stesso protocollo che usa
 * DartPDF, quindi se qui funziona funziona anche li'.
 */
class MainActivity : Activity() {
    private lateinit var stato: TextView
    private lateinit var pulsante: Button

    private var pdfDaSalvare: File? = null
    private var nomePdf = "documento.pdf"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val margine = (24 * resources.displayMetrics.density).toInt()
        val colonna = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(margine, margine, margine, margine)
        }
        colonna.addView(TextView(this).apply {
            text = getString(R.string.app_name)
            textSize = 22f
        })
        colonna.addView(TextView(this).apply {
            text = "Serve a DartPDF: converte in PDF i file Word, Excel e PowerPoint " +
                "sul telefono, senza internet.\n\nFormati: " +
                Protocollo.FORMATI.joinToString(", ") { ".$it" }
            textSize = 16f
            setPadding(0, margine / 2, 0, margine / 2)
        })
        colonna.addView(TextView(this).apply {
            text = "Usa LibreOffice 25.8 (licenza MPL 2.0). Sorgenti: " +
                "github.com/LibreOffice/core, ramo libreoffice-25-8. " +
                "Modifiche in github.com/tesonepdf/dart-pdf, cartella convertitore/."
            textSize = 12f
            setPadding(0, 0, 0, margine / 2)
        })
        pulsante = Button(this).apply {
            text = "Prova: converti un file…"
            setOnClickListener { scegliFile() }
        }
        colonna.addView(pulsante)
        stato = TextView(this).apply {
            textSize = 14f
            setPadding(0, margine / 2, 0, 0)
        }
        colonna.addView(stato)
        setContentView(colonna)
    }

    private fun scegliFile() {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
        }
        startActivityForResult(intent, RICHIESTA_FILE)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) return
        when (requestCode) {
            RICHIESTA_FILE -> converti(uri)
            RICHIESTA_SALVA -> salvaPdf(uri)
        }
    }

    private fun nomeDi(uri: Uri): String =
        contentResolver.query(uri, null, null, null, null)?.use { c ->
            val i = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (i >= 0 && c.moveToFirst()) c.getString(i) else null
        } ?: "documento"

    private fun converti(uri: Uri) {
        val nome = nomeDi(uri)
        stato.text = "Converto $nome…"
        pulsante.isEnabled = false
        val ingresso = File(cacheDir, "prova-ingresso").apply { delete() }
        val uscita = File(cacheDir, "prova-uscita.pdf").apply { delete() }
        try {
            contentResolver.openInputStream(uri)!!.use { dentro ->
                ingresso.outputStream().use { fuori -> dentro.copyTo(fuori) }
            }
            uscita.createNewFile()
        } catch (e: Exception) {
            fine("Non riesco a leggere il file: ${e.message}")
            return
        }
        val inizio = System.currentTimeMillis()
        val risposte = Messenger(Handler(Looper.getMainLooper()) { msg ->
            if (msg.what == Protocollo.MSG_ESITO) {
                val secondi = (System.currentTimeMillis() - inizio) / 1000
                if (msg.arg1 == Protocollo.ESITO_OK) {
                    nomePdf = nome.substringBeforeLast('.') + ".pdf"
                    pdfDaSalvare = uscita
                    stato.text = "Fatto in $secondi s ($nomePdf, ${uscita.length() / 1024} KB). Scegli dove salvarlo."
                    pulsante.isEnabled = true
                    startActivityForResult(
                        Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "application/pdf"
                            putExtra(Intent.EXTRA_TITLE, nomePdf)
                        },
                        RICHIESTA_SALVA,
                    )
                } else {
                    val errore = msg.data.getString(Protocollo.CHIAVE_ERRORE)
                    fine("Non riuscita (codice ${msg.arg1}, $secondi s): $errore")
                }
            }
            true
        })
        collegaEInvia(nome, ingresso, uscita, risposte)
    }

    private fun collegaEInvia(nome: String, ingresso: File, uscita: File, risposte: Messenger) {
        val collegamento = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
                val dati = Bundle().apply {
                    putParcelable(
                        Protocollo.CHIAVE_INGRESSO,
                        ParcelFileDescriptor.open(ingresso, ParcelFileDescriptor.MODE_READ_ONLY),
                    )
                    putParcelable(
                        Protocollo.CHIAVE_USCITA,
                        ParcelFileDescriptor.open(uscita, ParcelFileDescriptor.MODE_READ_WRITE),
                    )
                    putString(Protocollo.CHIAVE_NOME, nome)
                }
                val msg = Message.obtain(null, Protocollo.MSG_CONVERTI).apply {
                    data = dati
                    replyTo = risposte
                }
                Messenger(service).send(msg)
            }

            override fun onServiceDisconnected(name: ComponentName?) {
                runOnUiThread { fine("Il servizio si e' chiuso durante la conversione.") }
            }
        }
        if (!bindService(Intent(this, ConvertitoreService::class.java), collegamento, Context.BIND_AUTO_CREATE)) {
            fine("Non riesco a collegarmi al servizio di conversione.")
        }
    }

    private fun salvaPdf(destinazione: Uri) {
        val file = pdfDaSalvare ?: return
        try {
            contentResolver.openOutputStream(destinazione)!!.use { fuori ->
                file.inputStream().use { dentro -> dentro.copyTo(fuori) }
            }
            stato.text = "PDF salvato: $nomePdf"
            startActivity(
                Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(destinazione, "application/pdf")
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                },
            )
        } catch (e: Exception) {
            stato.text = "PDF salvato, ma non si apre da qui: ${e.message}"
        }
    }

    private fun fine(testo: String) {
        stato.text = testo
        pulsante.isEnabled = true
    }

    private companion object {
        const val RICHIESTA_FILE = 1
        const val RICHIESTA_SALVA = 2
    }
}
