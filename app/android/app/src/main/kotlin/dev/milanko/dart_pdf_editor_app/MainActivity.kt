package dev.milanko.dart_pdf_editor_app

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.input.InputManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.view.InputDevice
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.util.concurrent.Executors

/// Forwards PDFs the OS opens in the app - a Files "open", a download tap, or a
/// share - to the Dart `IncomingFileService` over a single method channel.
class MainActivity : FlutterActivity(), InputManager.InputDeviceListener {
    private val channelName = "dev.milanko.dartpdf/incoming"
    private val imageClipboardChannelName = "dev.milanko.dartpdf/image_clipboard"
    private val mobileFileChannelName = "dev.milanko.dartpdf/mobile_file"
    private val memoryChannelName = "dev.milanko.dartpdf/memory"
    private val updateChannelName = "dev.milanko.dartpdf/update"
    private val convertitoreChannelName = "dev.milanko.dartpdf/convertitore"
    private var channel: MethodChannel? = null
    private var keyboardChannel: MethodChannel? = null
    private var keyboardInputManager: InputManager? = null
    private var trackpadSignature: TrackpadSignatureCapture? = null

    /// The file the activity was launched with, drained by `getInitialFile`.
    private val incoming = IncomingPdfHandler()

    /// Serializes the (potentially large) ranged FD reads off the platform
    /// thread so a multi-MB read can't ANR the UI.
    private val fileIoExecutor = Executors.newSingleThreadExecutor()

    /// The in-flight `pickDocuments` reply, held while the system document
    /// picker is up (its result arrives asynchronously in `onActivityResult`).
    private var pendingPick: MethodChannel.Result? = null
    private val openDocumentRequestCode = 0x0D_0C

    /// Risposta in attesa del selettore di cartelle (cartella di salvataggio).
    private var pendingFolder: MethodChannel.Result? = null
    private val pickFolderRequestCode = 0x0F_0D

    /// Su Android 13+ la notifica dell'OCR in background si vede solo con il
    /// permesso: lo si chiede una volta sola per sessione. Senza il permesso
    /// il servizio funziona lo stesso, solo che la notifica resta nascosta.
    private var askedNotificationPermission = false

    /// Vero quando questa schermata si riaggancia al motore rimasto vivo per
    /// l'OCR: il codice Dart sta gia' girando e non richiede i file iniziali.
    private var motoreRipreso = false

    companion object {
        /// Il motore Flutter lasciato vivo quando la schermata viene chiusa
        /// con l'OCR in corso: la lettura continua, e la schermata successiva
        /// lo riprende.
        private var motoreOcr: FlutterEngine? = null
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine? {
        val motore = motoreOcr ?: return null
        motoreOcr = null
        motoreRipreso = true
        return motore
    }

    override fun shouldDestroyEngineWithHost(): Boolean =
        !OcrForegroundService.running && !ScaricoService.inCorso()

    override fun onDestroy() {
        if (OcrForegroundService.running || ScaricoService.inCorso()) motoreOcr = flutterEngine
        super.onDestroy()
    }

    /// Perche' Android ha chiuso l'app l'ultima volta (da Android 11), per il
    /// registro di un OCR rimasto a meta'.
    private fun motivoUltimaChiusura(): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
        val manager = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val info = manager.getHistoricalProcessExitReasons(packageName, 0, 10)
            .firstOrNull { it.processName == packageName } ?: return null
        val quando = java.text.SimpleDateFormat("dd/MM HH:mm:ss", java.util.Locale.ITALY)
            .format(java.util.Date(info.timestamp))
        return "$quando, motivo ${info.reason}, ${info.description ?: "senza descrizione"}"
    }

    private fun askNotificationPermissionOnce() {
        if (askedNotificationPermission || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        askedNotificationPermission = true
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 0x0C01)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MlKitOcr.register(flutterEngine.dartExecutor.binaryMessenger)
        keyboardChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "dev.milanko.dartpdf/keyboard"
        ).also { keyboard ->
            keyboard.setMethodCallHandler { call, result ->
                if (call.method == "isConnected") {
                    result.success(hasPhysicalKeyboard())
                } else {
                    result.notImplemented()
                }
            }
        }
        keyboardInputManager = (getSystemService(Context.INPUT_SERVICE) as InputManager)
            .also { it.registerInputDeviceListener(this, Handler(Looper.getMainLooper())) }
        // Cartella di salvataggio scelta dall'utente (Storage Access Framework).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.milanko.dartpdf/savefolder")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pick" -> {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                            addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
                            )
                        }
                        pendingFolder = result
                        try {
                            startActivityForResult(intent, pickFolderRequestCode)
                        } catch (e: Exception) {
                            pendingFolder = null
                            result.error("no_picker", e.message, null)
                        }
                    }
                    "save" -> {
                        val treeUri = Uri.parse(call.argument<String>("treeUri")!!)
                        val name = call.argument<String>("name")!!
                        val bytes = call.argument<ByteArray>("bytes")!!
                        fileIoExecutor.execute {
                            try {
                                val treeDocId = DocumentsContract.getTreeDocumentId(treeUri)
                                val parent = DocumentsContract.buildDocumentUriUsingTree(treeUri, treeDocId)
                                val children = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, treeDocId)
                                var target: Uri? = null
                                contentResolver.query(
                                    children,
                                    arrayOf(
                                        DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                                        DocumentsContract.Document.COLUMN_DISPLAY_NAME
                                    ),
                                    null, null, null
                                )?.use { c ->
                                    while (c.moveToNext()) {
                                        if (c.getString(1) == name) {
                                            target = DocumentsContract.buildDocumentUriUsingTree(treeUri, c.getString(0))
                                            break
                                        }
                                    }
                                }
                                if (target == null) {
                                    target = DocumentsContract.createDocument(
                                        contentResolver, parent, "application/pdf", name
                                    )
                                }
                                val out = contentResolver.openOutputStream(target!!, "wt")
                                    ?: throw FileNotFoundException("Impossibile aprire il file in scrittura")
                                out.use { it.write(bytes) }
                                val savedUri = target!!.toString()
                                runOnUiThread { result.success(savedUri) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("save_failed", e.toString(), null) }
                            }
                        }
                    }
                    "exists" -> {
                        val treeUri = Uri.parse(call.argument<String>("treeUri")!!)
                        val name = call.argument<String>("name")!!
                        fileIoExecutor.execute {
                            try {
                                val treeDocId = DocumentsContract.getTreeDocumentId(treeUri)
                                val children = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, treeDocId)
                                var found = false
                                contentResolver.query(
                                    children,
                                    arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
                                    null, null, null
                                )?.use { c ->
                                    while (c.moveToNext()) {
                                        if (c.getString(0) == name) {
                                            found = true
                                            break
                                        }
                                    }
                                }
                                runOnUiThread { result.success(found) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("exists_failed", e.toString(), null) }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // Download aggiornamento in background: servizio in primo piano con notifica.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.milanko.dartpdf/update_service")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        askNotificationPermissionOnce()
                        ScaricoService.avvia(this)
                        result.success(null)
                    }
                    "progress" -> {
                        ScaricoService.avanzamento(this, call.argument<Int>("percent") ?: -1)
                        result.success(null)
                    }
                    "stop" -> {
                        ScaricoService.ferma(this)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // Stampa un foglio alla volta con la pausa: servizio in primo piano con notifica.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.milanko.dartpdf/print_service")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        askNotificationPermissionOnce()
                        StampaService.avvia(this)
                        result.success(null)
                    }
                    "update" -> {
                        StampaService.aggiorna(this, call.argument<String>("text") ?: "")
                        result.success(null)
                    }
                    "end" -> {
                        StampaService.fine(
                            this,
                            call.argument<String>("title") ?: "Stampa a fogli",
                            call.argument<String>("text") ?: ""
                        )
                        result.success(null)
                    }
                    "stop" -> {
                        StampaService.ferma(this)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // OCR in background: servizio in primo piano con notifica di avanzamento.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.milanko.dartpdf/ocr_service")
            .setMethodCallHandler { call, result ->
                val title = call.argument<String>("title") ?: ""
                val page = call.argument<Int>("page") ?: 0
                val pageCount = call.argument<Int>("pageCount") ?: 0
                when (call.method) {
                    "start" -> {
                        askNotificationPermissionOnce()
                        try {
                            ContextCompat.startForegroundService(
                                this,
                                OcrForegroundService.intent(this, title, page, pageCount)
                            )
                            result.success(true)
                        } catch (e: Exception) {
                            // Android rifiuta il servizio: l'OCR si mette in pausa
                            // quando l'app va in secondo piano, come prima.
                            result.success(false)
                        }
                    }
                    "exitReason" -> result.success(motivoUltimaChiusura())
                    "update" -> {
                        OcrForegroundService.notifyProgress(this, title, page, pageCount)
                        result.success(null)
                    }
                    "stop" -> {
                        try {
                            stopService(Intent(this, OcrForegroundService::class.java))
                        } catch (e: Exception) {
                            // già fermo
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // Invia un PDF direttamente alla chat WhatsApp di un numero.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.milanko.dartpdf/whatsapp")
            .setMethodCallHandler { call, result ->
                if (call.method != "send") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    val bytes = call.argument<ByteArray>("bytes")!!
                    val rawName = call.argument<String>("name") ?: "documento.pdf"
                    val number = call.argument<String>("number")
                    val safe = rawName.replace(Regex("[^A-Za-z0-9._ -]"), "_")
                        .ifBlank { "documento" }
                    val fileName = if (safe.lowercase().endsWith(".pdf")) safe else "$safe.pdf"
                    val dir = File(cacheDir, "whatsapp").apply { mkdirs() }
                    dir.listFiles()?.forEach { it.delete() }
                    val file = File(dir, fileName)
                    file.writeBytes(bytes)
                    val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                    val installed = listOf("com.whatsapp", "com.whatsapp.w4b").firstOrNull {
                        try { packageManager.getPackageInfo(it, 0); true } catch (e: Exception) { false }
                    }
                    if (installed == null) {
                        result.success("no_whatsapp")
                        return@setMethodCallHandler
                    }
                    val intent = Intent(Intent.ACTION_SEND).apply {
                        type = "application/pdf"
                        putExtra(Intent.EXTRA_STREAM, uri)
                        if (!number.isNullOrEmpty()) putExtra("jid", "$number@s.whatsapp.net")
                        setPackage(installed)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    startActivity(intent)
                    result.success("ok")
                } catch (e: Exception) {
                    result.error("whatsapp", e.message, null)
                }
            }
        // Apre un file (per esempio un .docx) con l'app scelta da Android.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.milanko.dartpdf/openfile")
            .setMethodCallHandler { call, result ->
                if (call.method != "view") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    val bytes = call.argument<ByteArray>("bytes")
                    val name = call.argument<String>("name")
                    val mime = call.argument<String>("mime")
                    if (bytes == null || name == null || mime == null) {
                        result.error("args", "argomenti mancanti", null)
                        return@setMethodCallHandler
                    }
                    val dir = File(cacheDir, "openwith").apply { mkdirs() }
                    val file = File(dir, name.replace(Regex("[^A-Za-z0-9._ -]"), "_"))
                    file.writeBytes(bytes)
                    val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                    val intent = Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, mime)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    try {
                        startActivity(intent)
                        result.success("ok")
                    } catch (e: android.content.ActivityNotFoundException) {
                        result.error("noapp", e.message, null)
                    }
                } catch (e: Exception) {
                    result.error("openfile", e.message, null)
                }
            }
        // Apre l'elenco di sistema "Apri con" su un PDF minimo: scegliendo
        // DartPDF l'app sale in cima all'elenco delle app usate di recente.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.milanko.dartpdf/openwith")
            .setMethodCallHandler { call, result ->
                if (call.method != "show") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    val bytes = android.util.Base64.decode("JVBERi0xLjQKMSAwIG9iago8PC9UeXBlL0NhdGFsb2cvUGFnZXMgMiAwIFI+PgplbmRvYmoKMiAwIG9iago8PC9UeXBlL1BhZ2VzL0tpZHNbMyAwIFJdL0NvdW50IDE+PgplbmRvYmoKMyAwIG9iago8PC9UeXBlL1BhZ2UvUGFyZW50IDIgMCBSL01lZGlhQm94WzAgMCAyMjAgODBdL0NvbnRlbnRzIDQgMCBSL1Jlc291cmNlczw8L0ZvbnQ8PC9GMSA1IDAgUj4+Pj4+PgplbmRvYmoKNCAwIG9iago8PC9MZW5ndGggNDk+PgpzdHJlYW0KQlQgL0YxIDE0IFRmIDIwIDM1IFRkIChQcm9tZW1vcmlhIEFwcmkgY29uKSBUaiBFVAplbmRzdHJlYW0KZW5kb2JqCjUgMCBvYmoKPDwvVHlwZS9Gb250L1N1YnR5cGUvVHlwZTEvQmFzZUZvbnQvSGVsdmV0aWNhPj4KZW5kb2JqCnhyZWYKMCA2CjAwMDAwMDAwMDAgNjU1MzUgZiAKMDAwMDAwMDAwOSAwMDAwMCBuIAowMDAwMDAwMDU0IDAwMDAwIG4gCjAwMDAwMDAxMDUgMDAwMDAgbiAKMDAwMDAwMDIxNiAwMDAwMCBuIAowMDAwMDAwMzEzIDAwMDAwIG4gCnRyYWlsZXIKPDwvU2l6ZSA2L1Jvb3QgMSAwIFI+PgpzdGFydHhyZWYKMzc2CiUlRU9GCg==", android.util.Base64.DEFAULT)
                    val dir = File(cacheDir, "openwith").apply { mkdirs() }
                    val file = File(dir, "promemoria.pdf")
                    file.writeBytes(bytes)
                    val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                    val intent = Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, "application/pdf")
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    startActivity(intent)
                    result.success("ok")
                } catch (e: Exception) {
                    result.error("openwith", e.message, null)
                }
            }
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialFile" -> result.success(incoming.takeInitialFile())
                "getInitialFiles" -> result.success(incoming.takeInitialFiles())
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, imageClipboardChannelName)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "copyPng" -> {
                            val bytes = call.arguments as? ByteArray
                            if (bytes == null) {
                                result.error("bad_args", "copyPng expects PNG bytes", null)
                                return@setMethodCallHandler
                            }
                            result.success(copyPngToClipboard(bytes))
                        }
                        "readImage" -> result.success(readImageFromClipboard())
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("clipboard_error", e.message, null)
                }
            }
        // Reference-based open (#364): a custom picker that keeps the original
        // content Uri instead of copying the whole file into the sandbox, plus
        // ranged reads over that Uri so a cloud pick can first-paint from a few
        // MB. See MobileFileByteSource on the Dart side.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, mobileFileChannelName)
            .setMethodCallHandler { call, result -> handleMobileFile(call, result) }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, memoryChannelName)
            .setMethodCallHandler { call, result ->
                if (call.method != "snapshot") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val manager = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                val info = ActivityManager.MemoryInfo()
                manager.getMemoryInfo(info)
                result.success(
                    mapOf(
                        "physicalBytes" to info.totalMem,
                        "availableBytes" to info.availMem,
                        "processLimitBytes" to
                            manager.memoryClass.toLong() * 1024L * 1024L,
                        "lowMemory" to info.lowMemory,
                    )
                )
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, updateChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "supportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                    // Il file dell'APK installato: base delle patch di aggiornamento.
                    "installedApkPath" -> result.success(applicationInfo.sourceDir)
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("bad_args", "installApk requires a path", null)
                        } else {
                            // In secondo piano Android non apre l'installatore:
                            // si avvisa e si aspetta che l'app torni davanti.
                            val install = {
                                try {
                                    result.success(installUpdateApk(path))
                                } catch (e: Exception) {
                                    result.error("install_error", e.message, null)
                                }
                            }
                            if (inPrimoPiano) {
                                install()
                            } else {
                                pendingInstall = install
                                ScaricoService.pronto(this)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // Conversione di Word/Excel/PowerPoint in PDF con LibreOffice (processo a parte).
        val convertitore = ConvertitoreClient(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, convertitoreChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "disponibile" -> result.success(convertitore.disponibile())
                    "converti" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val nome = call.argument<String>("nome")
                        if (bytes == null || nome == null) {
                            result.error("bad_args", "converti richiede bytes e nome", null)
                        } else {
                            convertitore.converti(bytes, nome) { pdf, errore, dettagli ->
                                if (pdf != null) {
                                    result.success(pdf)
                                } else {
                                    result.error("conversione", errore ?: "conversione non riuscita", dettagli)
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // Preview-style trackpad signatures (TrackpadSignatureCapture.kt).
        val trackpad = TrackpadSignatureCapture(this).also { trackpadSignature = it }
        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dev.milanko.dartpdf/trackpad_signature",
        ).setStreamHandler(trackpad)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dev.milanko.dartpdf/trackpad_signature_support",
        ).setMethodCallHandler { call, result ->
            if (call.method == "isAvailable") {
                result.success(TrackpadSignatureCapture.isAvailable(this))
            } else {
                result.notImplemented()
            }
        }

        channel = ch
        handleIntent(intent, initial = !motoreRipreso)
    }

    private fun hasPhysicalKeyboard(): Boolean = InputDevice.getDeviceIds().any { id ->
        val device = InputDevice.getDevice(id)
        // Volume buttons, remotes, and the virtual keyboard are not typing keyboards.
        device != null && !device.isVirtual &&
            (Build.VERSION.SDK_INT < 27 || device.isEnabled) &&
            device.keyboardType == InputDevice.KEYBOARD_TYPE_ALPHABETIC
    }

    private var inPrimoPiano = true
    private var pendingInstall: (() -> Unit)? = null

    override fun onStart() {
        super.onStart()
        inPrimoPiano = true
        ScaricoService.togliPronto(this)
        pendingInstall?.let {
            pendingInstall = null
            it()
        }
    }

    /// Con l'OCR in corso "Indietro" non chiude l'app (si fermerebbe anche la
    /// lettura): la mette solo da parte.
    override fun popSystemNavigator(): Boolean {
        if (OcrForegroundService.running) {
            moveTaskToBack(true)
            return true
        }
        return super.popSystemNavigator()
    }

    override fun onStop() {
        inPrimoPiano = false
        super.onStop()
    }

    private fun installUpdateApk(path: String): Boolean {
        val apk = File(path).canonicalFile
        val updatesDirectory = File(cacheDir, "updates").canonicalFile
        require(apk.path.startsWith(updatesDirectory.path + File.separator)) {
            "APK must be inside the app update cache"
        }
        require(apk.isFile) { "Downloaded APK was not found" }

        val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
        val intent = Intent(Intent.ACTION_INSTALL_PACKAGE).apply {
            data = uri
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(intent)
        return true
    }

    private fun notifyKeyboardChanged() {
        keyboardChannel?.invokeMethod("changed", hasPhysicalKeyboard())
    }

    override fun onInputDeviceAdded(deviceId: Int) = notifyKeyboardChanged()
    override fun onInputDeviceRemoved(deviceId: Int) = notifyKeyboardChanged()
    override fun onInputDeviceChanged(deviceId: Int) = notifyKeyboardChanged()

    override fun onPointerCaptureChanged(hasCapture: Boolean) {
        super.onPointerCaptureChanged(hasCapture)
        trackpadSignature?.onPointerCaptureChanged(hasCapture)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        trackpadSignature?.stop()
        trackpadSignature = null
        keyboardInputManager?.unregisterInputDeviceListener(this)
        keyboardInputManager = null
        keyboardChannel?.setMethodCallHandler(null)
        keyboardChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun handleMobileFile(
        call: MethodCall,
        result: MethodChannel.Result
    ) {
        when (call.method) {
            "pickDocuments" -> launchOpenDocument(result)
            "probeSeekable" -> {
                val token = call.argument<String>("token")
                if (token == null) {
                    result.error("bad_args", "probeSeekable expects a token", null)
                    return
                }
                fileIoExecutor.execute {
                    val seekable = probeSeekable(Uri.parse(token))
                    runOnUiThread { result.success(seekable) }
                }
            }
            "fileLength" -> {
                val token = call.argument<String>("token")
                if (token == null) {
                    result.error("bad_args", "fileLength expects a token", null)
                    return
                }
                fileIoExecutor.execute {
                    val len = fileLength(Uri.parse(token))
                    runOnUiThread { result.success(len) }
                }
            }
            "readRange" -> {
                val token = call.argument<String>("token")
                val offset = (call.argument<Number>("offset"))?.toLong()
                val length = call.argument<Int>("length")
                if (token == null || offset == null || length == null) {
                    result.error("bad_args", "readRange expects token/offset/length", null)
                    return
                }
                fileIoExecutor.execute {
                    try {
                        val bytes = readRange(Uri.parse(token), offset, length)
                        runOnUiThread { result.success(bytes) }
                    } catch (e: Exception) {
                        runOnUiThread {
                            result.error("read_failed", e.message, null)
                        }
                    }
                }
            }
            "readUri" -> {
                val token = call.argument<String>("token")
                if (token == null) {
                    result.error("bad_args", "readUri expects a token", null)
                    return
                }
                fileIoExecutor.execute {
                    try {
                        val bytes = readWhole(Uri.parse(token))
                        runOnUiThread { result.success(bytes) }
                    } catch (e: Exception) {
                        runOnUiThread {
                            result.error("read_failed", e.message, null)
                        }
                    }
                }
            }
            "writeUri" -> {
                val token = call.argument<String>("token")
                val bytes = call.argument<ByteArray>("bytes")
                if (token == null || bytes == null) {
                    result.error("bad_args", "writeUri expects token/bytes", null)
                    return
                }
                fileIoExecutor.execute {
                    try {
                        writeWhole(Uri.parse(token), bytes)
                        runOnUiThread { result.success(true) }
                    } catch (e: Exception) {
                        runOnUiThread {
                            result.error("write_failed", e.message, null)
                        }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    /// Launches ACTION_OPEN_DOCUMENT so the returned Uri is a durable reference
    /// to the original file (persistable read permission) rather than a copy.
    private fun launchOpenDocument(result: MethodChannel.Result) {
        // Only one picker at a time; reject a second request rather than losing
        // the first reply.
        if (pendingPick != null) {
            result.error("busy", "A document picker is already open", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf(
                    "application/pdf",
                    "image/*",
                    "application/msword",
                    "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
                    "application/vnd.ms-excel",
                    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                    "application/vnd.ms-powerpoint",
                    "application/vnd.openxmlformats-officedocument.presentationml.presentation",
                    "application/vnd.oasis.opendocument.text",
                    "application/vnd.oasis.opendocument.spreadsheet",
                    "application/vnd.oasis.opendocument.presentation",
                    "application/rtf",
                    "text/rtf",
                    "text/csv"
                )
            )
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            // Keep cloud providers (OneDrive/Drive/iCloud) in the list - the
            // whole point of #364 - so don't set EXTRA_LOCAL_ONLY.
            // Anche scrittura persistente: "Salva" riscrive il file scelto.
            // Se il provider non la concede, il file si apre comunque in sola
            // lettura (vedi describeOpenedDocument).
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
            )
        }
        pendingPick = result
        try {
            startActivityForResult(intent, openDocumentRequestCode)
        } catch (e: Exception) {
            pendingPick = null
            result.error("no_picker", e.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == pickFolderRequestCode) {
            val folderReply = pendingFolder ?: return
            pendingFolder = null
            val tree = data?.data
            if (resultCode != Activity.RESULT_OK || tree == null) {
                folderReply.success(null)
                return
            }
            try {
                contentResolver.takePersistableUriPermission(
                    tree,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                )
                val docId = DocumentsContract.getTreeDocumentId(tree)
                var label = docId.substringAfter(':', docId).ifEmpty { "Memoria interna" }
                try {
                    val docUri = DocumentsContract.buildDocumentUriUsingTree(tree, docId)
                    contentResolver.query(
                        docUri,
                        arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
                        null, null, null
                    )?.use { c -> if (c.moveToFirst()) c.getString(0)?.let { label = it } }
                } catch (_: Exception) {}
                folderReply.success(mapOf("uri" to tree.toString(), "name" to label))
            } catch (e: Exception) {
                folderReply.error("pick_failed", e.toString(), null)
            }
            return
        }
        if (requestCode != openDocumentRequestCode) return
        val reply = pendingPick ?: return
        pendingPick = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            // Cancelled: an empty list means "user backed out", distinct from an
            // error.
            reply.success(emptyList<Map<String, Any?>>())
            return
        }
        val uris = ArrayList<Uri>()
        val clip = data.clipData
        if (clip != null) {
            for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let { uris.add(it) }
        } else {
            data.data?.let { uris.add(it) }
        }
        fileIoExecutor.execute {
            val entries = uris.mapNotNull { describeOpenedDocument(it, data.flags) }
            runOnUiThread { reply.success(entries) }
        }
    }

    /// Persists read access to [uri], then builds the Dart-side descriptor
    /// (token/name/length). Returns null if access can't be persisted.
    ///
    /// Metadata only: no file descriptor is opened here. A cloud provider
    /// (OneDrive's, notably) downloads the whole file before it hands one
    /// over, and the app shows nothing until this reply lands - so the
    /// seekability probe is left to Dart (`probeSeekable`), which asks once the
    /// file's loading tab is on screen.
    private fun describeOpenedDocument(uri: Uri, intentFlags: Int): Map<String, Any?>? {
        return try {
            val persistable = intentFlags and Intent.FLAG_GRANT_READ_URI_PERMISSION
            var writable = false
            if (persistable != 0) {
                val wantsWrite =
                    (intentFlags and Intent.FLAG_GRANT_WRITE_URI_PERMISSION) != 0
                if (wantsWrite) {
                    try {
                        contentResolver.takePersistableUriPermission(
                            uri,
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                        writable = true
                    } catch (_: SecurityException) {
                        // Il provider non da' la scrittura: si ripiega sulla
                        // sola lettura qui sotto.
                    }
                }
                if (!writable) {
                    try {
                        contentResolver.takePersistableUriPermission(
                            uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    } catch (_: SecurityException) {
                        // Provider doesn't grant persistable permission - the Uri is
                        // still usable for this session, which is all the first pick
                        // needs.
                    }
                }
            }
            mapOf(
                "token" to uri.toString(),
                "name" to (displayName(uri) ?: "document.pdf"),
                "length" to declaredLength(uri),
                // The authority identifies the DocumentsProvider without
                // exposing the picked URI/path or its persisted access token.
                "provider" to (uri.authority ?: "android-documents-provider"),
                // Vero se "Salva" puo' riscrivere questo file (permesso di
                // scrittura persistente concesso).
                "writable" to writable,
            )
        } catch (e: Exception) {
            null
        }
    }

    /// True only when [uri] backs a real seekable file. Many cloud providers
    /// serve SAF a non-seekable pipe (statSize -1, lseek throws ESPIPE), where
    /// random access is impossible and the caller must stream whole instead.
    private fun probeSeekable(uri: Uri): Boolean {
        return try {
            contentResolver.openFileDescriptor(uri, "r")?.use { pfd ->
                if (pfd.statSize < 0) return false
                val fd = pfd.fileDescriptor
                // Confirm random access end-to-end: seek forward and back.
                val probe = if (pfd.statSize > 1) 1L else 0L
                Os.lseek(fd, probe, OsConstants.SEEK_SET)
                Os.lseek(fd, 0, OsConstants.SEEK_SET)
                true
            } ?: false
        } catch (e: ErrnoException) {
            false
        } catch (e: Exception) {
            false
        }
    }

    /// The file's length, or -1 when the provider doesn't report one (the Dart
    /// side treats -1 as "unknown" and falls back to a sequential read).
    private fun fileLength(uri: Uri): Long {
        try {
            contentResolver.openFileDescriptor(uri, "r")?.use { pfd ->
                if (pfd.statSize >= 0) return pfd.statSize
            }
        } catch (_: Exception) {
        }
        return declaredLength(uri)
    }

    /// The size the provider lists for [uri] (`OpenableColumns.SIZE`), or -1.
    /// A metadata query - unlike [fileLength] it never opens the file, so it
    /// can't trigger a cloud download.
    private fun declaredLength(uri: Uri): Long {
        return try {
            contentResolver.query(
                uri, arrayOf(OpenableColumns.SIZE), null, null, null
            )?.use { cursor ->
                if (cursor.moveToFirst() && !cursor.isNull(0)) cursor.getLong(0) else -1L
            } ?: -1L
        } catch (_: Exception) {
            -1L
        }
    }

    /// Reads `[offset, offset+length)` from [uri] through a seekable FD. Only
    /// called after [probeSeekable] passed, so the FD supports lseek.
    private fun readRange(uri: Uri, offset: Long, length: Int): ByteArray {
        contentResolver.openFileDescriptor(uri, "r")?.use { pfd ->
            val fd = pfd.fileDescriptor
            Os.lseek(fd, offset, OsConstants.SEEK_SET)
            // Do not close this stream - it wraps the pfd's fd, which `use`
            // closes; closing here would double-close the descriptor.
            val input = FileInputStream(fd)
            val buffer = ByteArray(length)
            var read = 0
            while (read < length) {
                val n = input.read(buffer, read, length - read)
                if (n < 0) break // short read at EOF
                read += n
            }
            return if (read == length) buffer else buffer.copyOf(read)
        }
        return ByteArray(0)
    }

    /// Reads [uri] whole through the ContentResolver, which resolves `content://`
    /// and `file://` alike. This is the read the document scanner needs: ML Kit
    /// hands back a Uri into its own scratch space, and which scheme it carries
    /// depends on the Play Services build, so the Dart side can't open it by
    /// path. Throws when the Uri can't be opened, so the caller sees the reason
    /// instead of an empty result.
    private fun readWhole(uri: Uri): ByteArray {
        return contentResolver.openInputStream(uri)?.use { it.readBytes() }
            ?: throw FileNotFoundException("Cannot open $uri")
    }

    /// Riscrive tutto il file [uri] con [bytes] ("wt": svuota e scrive). Fallisce
    /// con un'eccezione se il file non si puo' aprire in scrittura, cosi' chi
    /// chiama puo' ripiegare su "Salva con nome" senza perdere le modifiche.
    private fun writeWhole(uri: Uri, bytes: ByteArray) {
        val out = contentResolver.openOutputStream(uri, "wt")
            ?: throw FileNotFoundException("Impossibile aprire il file in scrittura")
        out.use { it.write(bytes) }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent, initial = false)
    }

    private fun handleIntent(intent: Intent?, initial: Boolean) {
        incoming.handle(intent, initial, contentResolver) { payload ->
            channel?.invokeMethod("openFile", payload)
        }
        incoming.handleMultiple(intent, initial, contentResolver) { payloads ->
            channel?.invokeMethod("openFiles", payloads)
        }
    }

    private fun displayName(uri: Uri): String? {
        if (uri.scheme == "file") return uri.lastPathSegment
        return contentResolver.query(
            uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null
        )?.use { cursor ->
            if (cursor.moveToFirst()) cursor.getString(0) else null
        }
    }

    private fun copyPngToClipboard(bytes: ByteArray): Boolean {
        val dir = File(cacheDir, "clipboard")
        dir.mkdirs()
        File(dir, ImageClipboardProvider.snapshotName).writeBytes(bytes)

        val uri = Uri.parse(
            "content://${applicationContext.packageName}.image_clipboard/" +
                ImageClipboardProvider.snapshotName
        )
        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        clipboard.setPrimaryClip(ClipData.newUri(contentResolver, "Snapshot", uri))
        return true
    }

    private fun readImageFromClipboard(): ByteArray? {
        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = clipboard.primaryClip ?: return null
        val description = clip.description
        for (i in 0 until clip.itemCount) {
            val uri = clip.getItemAt(i).uri ?: continue
            // Un elemento con permessi mancanti o illeggibile non deve
            // bloccare gli altri: si passa al successivo.
            try {
                val type = contentResolver.getType(uri)
                val looksLikeImage =
                    type?.startsWith("image/") == true ||
                        description.hasMimeType("image/*")
                if (!looksLikeImage) continue
                val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                if (bytes != null && bytes.isNotEmpty()) return bytes
            } catch (e: Exception) {
                continue
            }
        }
        return null
    }
}
