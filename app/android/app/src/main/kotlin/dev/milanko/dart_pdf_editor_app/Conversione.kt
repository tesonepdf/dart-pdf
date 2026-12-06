package dev.milanko.dart_pdf_editor_app

/**
 * Parole tra DartPDF e il servizio di conversione, che sta nella stessa app
 * ma in un processo a parte (vedi ConversioneService).
 *
 * Il Client passa due file aperti (documento in ingresso, PDF vuoto in
 * uscita) come ParcelFileDescriptor e riceve l'esito.
 */
object Conversione {
    const val MSG_CONVERTI = 1
    const val MSG_ESITO = 2
    const val MSG_DIAGNOSTICA = 5
    const val MSG_DIAGNOSTICA_RISPOSTA = 6

    const val CHIAVE_INGRESSO = "ingresso"
    const val CHIAVE_USCITA = "uscita"
    const val CHIAVE_NOME = "nome"
    const val CHIAVE_ERRORE = "errore"
    const val CHIAVE_TESTO = "testo"

    const val ESITO_OK = 0
    const val ESITO_FORMATO_NON_SUPPORTATO = 1
    const val ESITO_ERRORE = 3
    const val ESITO_TEMPO_SCADUTO = 4

    /** Estensioni che LibreOffice converte. */
    val FORMATI = setOf(
        "doc", "docx", "rtf", "odt",
        "xls", "xlsx", "ods", "csv",
        "ppt", "pptx", "odp",
    )
}
