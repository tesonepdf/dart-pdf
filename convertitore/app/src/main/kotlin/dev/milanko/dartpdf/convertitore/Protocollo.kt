package dev.milanko.dartpdf.convertitore

/**
 * Come DartPDF parla con il convertitore (servizio collegato, con Messenger).
 *
 * DartPDF apre due file temporanei, uno con il documento e uno vuoto per il
 * PDF, e li passa come ParcelFileDescriptor: niente URI, niente permessi di
 * accesso ai file. Il convertitore scrive il PDF nel secondo e risponde.
 */
object Protocollo {
    const val AZIONE = "dev.milanko.dartpdf.convertitore.CONVERTI"

    /** Richiesta: converti il file. Dati nel Bundle: vedi le chiavi sotto. */
    const val MSG_CONVERTI = 1

    /** Risposta: esito nel campo arg1 (vedi gli ESITO_*), testo in CHIAVE_ERRORE. */
    const val MSG_ESITO = 2

    /** Richiesta: dimmi quali formati sai convertire (risposta MSG_FORMATI). */
    const val MSG_FORMATI = 3

    /** Risposta ai formati: elenco di estensioni in CHIAVE_FORMATI. */
    const val MSG_FORMATI_RISPOSTA = 4

    /** Richiesta: cos'e' successo l'ultima volta (fasi, motivo della chiusura). */
    const val MSG_DIAGNOSTICA = 5

    /** Risposta: il testo in CHIAVE_TESTO. */
    const val MSG_DIAGNOSTICA_RISPOSTA = 6

    const val CHIAVE_TESTO = "testo"
    const val CHIAVE_INGRESSO = "ingresso" // ParcelFileDescriptor in lettura
    const val CHIAVE_USCITA = "uscita" // ParcelFileDescriptor in scrittura
    const val CHIAVE_NOME = "nome" // nome del file, con l'estensione
    const val CHIAVE_ERRORE = "errore"
    const val CHIAVE_FORMATI = "formati" // ArrayList<String>

    const val ESITO_OK = 0
    const val ESITO_FORMATO_NON_SUPPORTATO = 1
    const val ESITO_MOTORE_ASSENTE = 2
    const val ESITO_ERRORE = 3
    const val ESITO_TEMPO_SCADUTO = 4

    /** Estensioni che il motore, una volta incluso, deve saper convertire. */
    val FORMATI = arrayListOf(
        "doc", "docx", "rtf", "odt",
        "xls", "xlsx", "ods", "csv",
        "ppt", "pptx", "odp",
    )
}
