package com.matehfields.organessonium

import android.Manifest
import android.app.ActivityManager
import android.app.NotificationManager
import android.content.ComponentCallbacks2
import android.content.ContentValues
import android.content.pm.PackageManager
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Bitmap
import android.hardware.SensorManager
import androidx.exifinterface.media.ExifInterface
import android.media.MediaMetadataRetriever
import android.net.ConnectivityManager
import android.net.TrafficStats
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.PowerManager
import android.os.Trace
import android.provider.OpenableColumns
import android.provider.MediaStore
import android.provider.Settings
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.Toast
import android.webkit.MimeTypeMap
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.io.IOException
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterActivity() {
    private var activeToast: Toast? = null
    private val downloadPermissionRequestCode = 4207
    private val uploadPickerRequestCode = 4208
    private var pendingDownloadSave: PendingDownloadSave? = null
    private var pendingUploadPickerResult: MethodChannel.Result? = null
    private var transferNotificationChannel: MethodChannel? = null
    private var uploadPickerChannel: MethodChannel? = null
    private var bugReportChannel: MethodChannel? = null
    private var resourceChannel: MethodChannel? = null
    private val bugReportShake by lazy {
        BugReportShake(getSystemService(SENSOR_SERVICE) as SensorManager) {
            bugReportChannel?.invokeMethod("shake", null)
        }
    }
    private val sharedUploadUris = mutableListOf<Uri>()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val pickerExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mediaExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val downloadExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val activityDestroyed = AtomicBoolean(false)

    private data class PendingDownloadSave(
        val sourcePath: String,
        val fileName: String,
        val mimeType: String,
        val relativePath: String,
        val result: MethodChannel.Result
    )
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { splashScreenView ->
                splashScreenView.remove()
            }
        }
        configureEdgeToEdgeWindow()
        if (savedInstanceState?.getBoolean("shareConsumed") != true) {
            receiveSharedFiles(intent)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        receiveSharedFiles(intent)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
                MethodChannel(messenger, "organessonium/dynamic_colors")
                    .invokeMethod("paletteChanged", null)
            }
        }
    }

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        val mouseWheel = normalizedMouseWheel(event, this)
            ?: return super.dispatchGenericMotionEvent(event)
        return try {
            super.dispatchGenericMotionEvent(mouseWheel)
        } finally {
            mouseWheel.recycle()
        }
    }

    override fun onResume() {
        super.onResume()
        bugReportShake.start()
    }

    override fun onPause() {
        bugReportShake.stop()
        super.onPause()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putBoolean("shareConsumed", sharedUploadUris.isEmpty())
        super.onSaveInstanceState(outState)
    }

    private fun receiveSharedFiles(intent: Intent?) {
        if (intent?.action != Intent.ACTION_SEND && intent?.action != Intent.ACTION_SEND_MULTIPLE) return
        sharedUploadUris.addAll(collectUploadUris(intent))
        uploadPickerChannel?.invokeMethod("sharedFilesAvailable", null)
    }

    private fun takeSharedFiles(result: MethodChannel.Result) {
        val uris = sharedUploadUris.toList()
        sharedUploadUris.clear()
        if (uris.isEmpty()) {
            result.success(null)
            return
        }
        pickerExecutor.execute {
            try {
                val response = describeUploadUris(uris)
                mainHandler.post { if (!activityDestroyed.get()) result.success(response) }
            } catch (error: Exception) {
                mainHandler.post { if (!activityDestroyed.get()) result.error("share_read_failed", error.message, null) }
            }
        }
    }

    override fun onDestroy() {
        if (isFinishing) {
            getSystemService(NotificationManager::class.java).cancel(7401)
            TransferForegroundService.stop(this)
        }
        activityDestroyed.set(true)
        TransferForegroundService.setTimeoutListener(null)
        transferNotificationChannel?.setMethodCallHandler(null)
        transferNotificationChannel = null
        uploadPickerChannel?.setMethodCallHandler(null)
        uploadPickerChannel = null
        pendingUploadPickerResult = null
        pendingDownloadSave = null
        mainHandler.removeCallbacksAndMessages(null)
        pickerExecutor.shutdownNow()
        mediaExecutor.shutdownNow()
        downloadExecutor.shutdownNow()
        activeToast?.cancel()
        super.onDestroy()
    }

    private fun configureEdgeToEdgeWindow() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.setDecorFitsSystemWindows(false)
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility =
                View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
                    View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or
                    View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val attributes = window.attributes
            attributes.layoutInDisplayCutoutMode =
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
                } else {
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                }
            window.attributes = attributes
        }

        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isStatusBarContrastEnforced = false
            window.isNavigationBarContrastEnforced = false
        }
    }
override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "organessonium/token_input",
            TokenFieldFactory(flutterEngine.dartExecutor.binaryMessenger)
        )
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "organessonium/app_data"
        ).setMethodCallHandler { call, result ->
            if (call.method == "clearUserData") {
                val activityManager = getSystemService(ActivityManager::class.java)
                result.success(activityManager?.clearApplicationUserData() == true)
            } else {
                result.notImplemented()
            }
        }
        bugReportChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "organessonium/bug_report"
        )
        flutterEngine.plugins.add(com.matehfields.organessonium.streaming.VideoStreamPlugin())
        UploadChecksumChannel.register(flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "organessonium/toast"
        ).setMethodCallHandler { call, result ->
            if (call.method != "show") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val message = call.argument<String>("message")?.trim().orEmpty()
            if (message.isEmpty()) {
                result.success(null)
                return@setMethodCallHandler
            }
            activeToast?.cancel()
            activeToast = Toast.makeText(applicationContext, message, Toast.LENGTH_SHORT)
            activeToast?.show()
            result.success(null)
        }
        transferNotificationChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "organessonium/transfer_notification"
        ).also { channel ->
            TransferForegroundService.setTimeoutListener {
                mainHandler.post {
                    if (!activityDestroyed.get()) {
                        channel.invokeMethod("timeout", null)
                    }
                }
            }
        }
        transferNotificationChannel?.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "show" -> {
                        val title = call.argument<String>("title")
                            ?: getString(R.string.transfer_notification_title)
                        val body = call.argument<String>("body")
                            ?: getString(R.string.transfer_notification_preparing)
                        val progress = call.argument<Int>("progress") ?: 0
                        val indeterminate = call.argument<Boolean>("indeterminate") ?: false
                        TransferForegroundService.show(
                            applicationContext,
                            title,
                            body,
                            progress,
                            indeterminate
                        )
                        result.success(null)
                    }
                    "stop" -> {
                        TransferForegroundService.stop(applicationContext)
                        result.success(null)
                    }
                    "hasPendingTimeout" -> result.success(
                        TransferForegroundService.hasPendingTimeout(applicationContext)
                    )
                    "acknowledgeTimeout" -> {
                        TransferForegroundService.acknowledgeTimeout(applicationContext)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                result.error("transfer_notification_failed", error.message, null)
            }
        }


        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "organessonium/device"
        ).also { resourceChannel = it }.setMethodCallHandler { call, result ->
            when (call.method) {
                "identity" -> result.success(deviceIdentity())
                "memory" -> result.success(runtimeMemoryInfo())
                "network" -> result.success(runtimeResourceSignals())
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "organessonium/downloads"
        ).setMethodCallHandler { call, result ->
            if (call.method != "saveToDownloads") {
                result.notImplemented()
                return@setMethodCallHandler
            }

            val sourcePath = call.argument<String>("sourcePath")
            val fileName = call.argument<String>("fileName") ?: "arquivo"
            val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
            val relativePath = call.argument<String>("relativePath") ?: ""
            if (sourcePath.isNullOrBlank()) {
                result.error("missing_source", getString(R.string.error_source_missing), null)
                return@setMethodCallHandler
            }

            saveToDownloadsWithPermission(sourcePath, fileName, mimeType, relativePath, result)
        }
        uploadPickerChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "organessonium/upload_picker"
        )
        uploadPickerChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "pickMultiple" -> openUploadPicker(result)
                "takeSharedFiles" -> takeSharedFiles(result)
                "stage" -> stageUploadFile(call, result)
                else -> result.notImplemented()
            }
        }
        val mediaPreviewChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "organessonium/media_preview"
        )
        mediaPreviewChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "rawJpeg" -> {
                    val sourcePath = call.argument<String>("sourcePath")
                    if (sourcePath.isNullOrBlank()) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    mediaExecutor.execute {
                        val preview = try {
                            val exif = ExifInterface(sourcePath)
                            val range = exif.thumbnailRange
                            if (range != null && range[1] in 3L..(8L * 1024 * 1024)) {
                                exif.thumbnail
                            } else null
                        } catch (_: Exception) {
                            null
                        }
                        postIfActivityActive { result.success(preview) }
                    }
                }
                "videoFrame" -> {
                    val sourcePath = call.argument<String>("sourcePath")
                    val targetPath = call.argument<String>("targetPath")
                    val maxWidth = call.argument<Int>("maxWidth") ?: 200
                    val quality = call.argument<Int>("quality") ?: 68
                    if (sourcePath.isNullOrBlank() || targetPath.isNullOrBlank()) {
                        result.error("missing_paths", getString(R.string.error_video_paths_missing), null)
                        return@setMethodCallHandler
                    }

                    try {
                        mediaExecutor.execute {
                            try {
                                val path = createVideoFrame(
                                    sourcePath,
                                    targetPath,
                                    maxWidth,
                                    quality
                                )
                                postIfActivityActive { result.success(path) }
                            } catch (error: Exception) {
                                postIfActivityActive {
                                    result.error("frame_failed", error.message, null)
                                }
                            }
                        }
                    } catch (error: Exception) {
                        result.error("frame_failed", error.message, null)
                    }
                }
                "videoPreview480p" -> {
                    val sourcePath = call.argument<String>("sourcePath")
                    val targetPath = call.argument<String>("targetPath")
                    val maxHeight = call.argument<Int>("maxHeight") ?: 480
                    if (sourcePath.isNullOrBlank() || targetPath.isNullOrBlank()) {
                        result.error("missing_paths", getString(R.string.error_video_paths_missing), null)
                        return@setMethodCallHandler
                    }
                    createVideoPreview480p(sourcePath, targetPath, maxHeight, result) { progress ->
                        if (!activityDestroyed.get()) {
                            mediaPreviewChannel.invokeMethod(
                                "videoPreviewProgress",
                                mapOf("targetPath" to targetPath, "progress" to progress)
                            )
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "organessonium/background"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "isIgnoringBatteryOptimizations" -> {
                    val manager = getSystemService(POWER_SERVICE) as PowerManager
                    result.success(manager.isIgnoringBatteryOptimizations(packageName))
                }
                "openBatteryOptimizationSettings" -> {
                    startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                    result.success(null)
                }
                "openAppSettings" -> {
                    val intent = Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.parse("package:$packageName")
                    )
                    startActivity(intent)
                    result.success(null)
                }
                "setStartOnBoot" -> {
                    val enabled = call.arguments as? Boolean ?: false
                    getSharedPreferences("organessonium_background", MODE_PRIVATE)
                        .edit()
                        .putBoolean("start_on_boot", enabled)
                        .apply()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        bugReportChannel = null
        resourceChannel?.setMethodCallHandler(null)
        resourceChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        // UI_HIDDEN also arrives on ordinary backgrounding.
        if (level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW &&
            level != ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN) {
            resourceChannel?.invokeMethod("memoryPressure", null)
        }
    }

    override fun onLowMemory() {
        super.onLowMemory()
        resourceChannel?.invokeMethod("memoryPressure", null)
    }

    private fun openUploadPicker(result: MethodChannel.Result) {
        if (pendingUploadPickerResult != null) {
            result.error(
                "picker_busy",
                getString(R.string.error_picker_busy),
                null
            )
            return
        }

        val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            type = "*/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        pendingUploadPickerResult = result
        try {
            startActivityForResult(
                Intent.createChooser(intent, "Selecionar arquivos"),
                uploadPickerRequestCode
            )
        } catch (error: Exception) {
            pendingUploadPickerResult = null
            result.error("picker_unavailable", error.message, null)
        }
    }

    @Deprecated("Deprecated in Android")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != uploadPickerRequestCode) {
            return
        }
        val result = pendingUploadPickerResult ?: return
        if (resultCode != RESULT_OK || data == null) {
            pendingUploadPickerResult = null
            result.success(mapOf("files" to emptyList<Any>(), "failures" to emptyList<Any>()))
            return
        }

        val uris = collectUploadUris(data)
        try {
            pickerExecutor.execute {
                try {
                    val response = describeUploadUris(uris)
                    completeUploadPicker(result) { result.success(response) }
                } catch (error: Exception) {
                    completeUploadPicker(result) {
                        result.error("picker_read_failed", error.message, null)
                    }
                }
            }
        } catch (error: Exception) {
            pendingUploadPickerResult = null
            result.error("picker_read_failed", error.message, null)
        }
    }

    private fun collectUploadUris(intent: Intent): List<Uri> {
        val uris = linkedSetOf<Uri>()
        val clipData = intent.clipData
        if (clipData != null) {
            for (index in 0 until clipData.itemCount) {
                clipData.getItemAt(index).uri?.let(uris::add)
            }
        }
        intent.data?.let(uris::add)
        try {
            @Suppress("DEPRECATION")
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
                ?.forEach(uris::add)
            @Suppress("DEPRECATION")
            intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)?.let(uris::add)
        } catch (_: Exception) {
            // Some third-party providers expose only data or clipData.
        }
        return uris.toList()
    }

    private fun describeUploadUris(uris: List<Uri>): Map<String, Any> {
        val files = mutableListOf<Map<String, Any>>()
        val failures = mutableListOf<Map<String, String>>()

        if (uris.isEmpty()) {
            failures += mapOf(
                "displayName" to "arquivo",
                "message" to "O aplicativo selecionador não retornou nenhum arquivo."
            )
        }
        uris.forEachIndexed { index, uri ->
            val fallbackName = "arquivo-${index + 1}"
            var displayName = fallbackName
            try {
                val rawName = uploadDisplayName(uri, fallbackName)
                val mimeType = uploadMimeType(uri, rawName)
                displayName = safeUploadFileName(rawName, mimeType, fallbackName)
                val sizeBytes = uploadSize(uri) ?: 0L
                files += mapOf(
                    "uri" to uri.toString(),
                    "name" to displayName,
                    "mimeType" to (mimeType ?: "application/octet-stream"),
                    "sizeBytes" to sizeBytes
                )
            } catch (error: Exception) {
                failures += mapOf(
                    "displayName" to displayName,
                    "message" to (error.message ?: error.javaClass.simpleName)
                )
            }
        }
        return mapOf("files" to files, "failures" to failures)
    }

    private fun stageUploadFile(
        call: io.flutter.plugin.common.MethodCall,
        result: MethodChannel.Result
    ) {
        val uriText = call.argument<String>("uri")?.trim().orEmpty()
        if (uriText.isEmpty()) {
            result.error("missing_uri", getString(R.string.error_picker_uri_missing), null)
            return
        }
        val displayName = call.argument<String>("name")?.trim().orEmpty()
        val mimeType = call.argument<String>("mimeType")?.trim()
        val declaredSize = call.argument<Number>("sizeBytes")?.toLong() ?: 0L
        val uri = try {
            Uri.parse(uriText)
        } catch (error: Exception) {
            result.error("invalid_uri", error.message, null)
            return
        }
        try {
            pickerExecutor.execute {
                try {
                    val response = materializeUploadUri(
                        uri = uri,
                        displayNameHint = displayName,
                        mimeTypeHint = mimeType,
                        declaredSizeHint = declaredSize
                    )
                    postIfActivityActive { result.success(response) }
                } catch (error: Exception) {
                    postIfActivityActive {
                        result.error("picker_read_failed", error.message, null)
                    }
                }
            }
        } catch (error: Exception) {
            result.error("picker_read_failed", error.message, null)
        }
    }

    private fun materializeUploadUri(
        uri: Uri,
        displayNameHint: String,
        mimeTypeHint: String?,
        declaredSizeHint: Long
    ): Map<String, Any> {
        val stagingRoot = File(cacheDir, "organessonium_picker").canonicalFile
        check(stagingRoot.exists() || stagingRoot.mkdirs()) {
            "Não foi possível preparar o diretório temporário."
        }
        var displayName = displayNameHint.trim().ifEmpty { uploadDisplayName(uri, "arquivo") }
        val mimeType = mimeTypeHint?.trim()?.takeIf { it.isNotEmpty() }
            ?: uploadMimeType(uri, displayName)
        var directory: File? = null
        try {
            displayName = safeUploadFileName(displayName, mimeType, "arquivo")
            directory = File(stagingRoot, UUID.randomUUID().toString()).canonicalFile
            require(directory.path.startsWith(stagingRoot.path + File.separator)) {
                "Diretório temporário inválido."
            }
            check(directory.mkdirs()) { "Não foi possível preparar o arquivo." }
            val target = File(directory, displayName).canonicalFile
            require(target.parentFile == directory) { "Nome de arquivo inválido." }
            val partial = File(directory, "$displayName.part")
            val usableBytes = stagingRoot.usableSpace
            val reserveBytes = minOf(
                32L * 1024L * 1024L,
                maxOf(4L * 1024L * 1024L, usableBytes / 20L)
            )
            val copyBudget = (usableBytes - reserveBytes).coerceAtLeast(0L)
            val declaredSize = declaredSizeHint.takeIf { it > 0L } ?: uploadSize(uri)
            if (copyBudget <= 0L || (declaredSize != null && declaredSize > copyBudget)) {
                throw IOException("Espaço insuficiente para preparar o arquivo selecionado.")
            }

            openUploadInput(uri).use { input ->
                FileOutputStream(partial).use { output ->
                    copyUploadInput(input, output, copyBudget)
                }
            }
            if (partial.length() <= 0L) {
                throw IllegalArgumentException("O arquivo selecionado está vazio.")
            }
            if (!partial.renameTo(target)) {
                partial.copyTo(target, overwrite = false)
                partial.delete()
            }
            return mapOf(
                "path" to target.absolutePath,
                "directory" to directory.absolutePath,
                "name" to displayName,
                "mimeType" to (mimeType ?: "application/octet-stream"),
                "sizeBytes" to target.length()
            )
        } catch (error: Exception) {
            directory?.deleteRecursively()
            throw error
        }
    }

    private fun completeUploadPicker(
        result: MethodChannel.Result,
        completion: () -> Unit
    ) {
        mainHandler.post {
            if (activityDestroyed.get() || pendingUploadPickerResult !== result) {
                return@post
            }
            pendingUploadPickerResult = null
            completion()
        }
    }

    private fun postIfActivityActive(completion: () -> Unit) {
        mainHandler.post {
            if (!activityDestroyed.get()) {
                completion()
            }
        }
    }

    private fun openUploadInput(uri: Uri): InputStream {
        if (uri.scheme.equals("file", ignoreCase = true)) {
            val path = uri.path ?: throw IllegalArgumentException("Caminho do arquivo ausente.")
            val source = File(path).canonicalFile
            require(source.isFile && source.canRead()) {
                "O arquivo selecionado não pode ser lido."
            }
            val blockedRoots = listOf(
                File(applicationInfo.dataDir).canonicalFile,
                filesDir.canonicalFile,
                cacheDir.canonicalFile,
                codeCacheDir.canonicalFile,
                noBackupFilesDir.canonicalFile,
                File("/proc"),
                File("/sys"),
                File("/dev")
            )
            require(blockedRoots.none { isInsideOrEqual(source, it) }) {
                "O seletor retornou um caminho privado inválido."
            }
            return FileInputStream(source)
        }
        return contentResolver.openInputStream(uri)
            ?: throw IllegalArgumentException("O provedor não permitiu ler o arquivo.")
    }

    private fun isInsideOrEqual(file: File, root: File): Boolean {
        val rootPath = root.canonicalFile.path
        val filePath = file.canonicalFile.path
        return filePath == rootPath || filePath.startsWith(rootPath + File.separator)
    }

    private fun copyUploadInput(
        input: InputStream,
        output: FileOutputStream,
        maxBytes: Long
    ): Long {
        val buffer = ByteArray(64 * 1024)
        var total = 0L
        while (true) {
            val count = input.read(buffer)
            if (count < 0) {
                return total
            }
            if (total > maxBytes - count) {
                throw IOException("Espaço insuficiente para preparar o arquivo selecionado.")
            }
            output.write(buffer, 0, count)
            total += count
        }
    }

    private fun uploadDisplayName(uri: Uri, fallback: String): String {
        try {
            contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null
            )?.use { cursor ->
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0 && cursor.moveToFirst() && !cursor.isNull(index)) {
                    cursor.getString(index)?.trim()?.takeIf { it.isNotEmpty() }?.let {
                        return it
                    }
                }
            }
        } catch (_: Exception) {
            // Display name is optional in the Android provider contract.
        }
        return Uri.decode(uri.lastPathSegment.orEmpty())
            .substringAfterLast('/')
            .trim()
            .ifEmpty { fallback }
    }

    private fun uploadMimeType(uri: Uri, displayName: String): String? {
        try {
            contentResolver.getType(uri)?.trim()?.takeIf { it.isNotEmpty() }?.let {
                return it
            }
        } catch (_: Exception) {
            // MIME type is optional; infer it from the name when possible.
        }
        val extension = displayName.substringAfterLast('.', "").lowercase()
        return extension.takeIf { it.isNotEmpty() }?.let {
            MimeTypeMap.getSingleton().getMimeTypeFromExtension(it)
        }
    }

    private fun uploadSize(uri: Uri): Long? {
        if (uri.scheme.equals("file", ignoreCase = true)) {
            return try {
                uri.path?.let(::File)?.length()?.takeIf { it >= 0L }
            } catch (_: Exception) {
                null
            }
        }
        return try {
            contentResolver.query(
                uri,
                arrayOf(OpenableColumns.SIZE),
                null,
                null,
                null
            )?.use { cursor ->
                val index = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (index >= 0 && cursor.moveToFirst() && !cursor.isNull(index)) {
                    cursor.getLong(index).takeIf { it >= 0L }
                } else {
                    null
                }
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun safeUploadFileName(
        original: String,
        mimeType: String?,
        fallback: String
    ): String {
        var clean = original
            .replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001F]"), "_")
            .replace("..", "_")
            .trim()
            .trim('.')
        if (clean.isEmpty()) {
            clean = fallback
        }
        if (!clean.contains('.') && !mimeType.isNullOrBlank()) {
            val extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(mimeType)
            if (!extension.isNullOrBlank()) {
                clean = "$clean.$extension"
            }
        }
        val maxBytes = 240
        if (clean.toByteArray(Charsets.UTF_8).size <= maxBytes) {
            return clean
        }
        val dot = clean.lastIndexOf('.')
        val extension = if (dot in 1 until clean.lastIndex) clean.substring(dot) else ""
        val extensionBytes = extension.toByteArray(Charsets.UTF_8).size
        if (extensionBytes in 1..40) {
            val base = takeUtf8Bytes(clean.substring(0, dot), maxBytes - extensionBytes)
            if (base.isNotEmpty()) {
                return base + extension
            }
        }
        return takeUtf8Bytes(clean, maxBytes).ifEmpty { fallback }
    }

    private fun takeUtf8Bytes(value: String, maxBytes: Int): String {
        val result = StringBuilder()
        var offset = 0
        var usedBytes = 0
        while (offset < value.length) {
            val codePoint = value.codePointAt(offset)
            val part = String(Character.toChars(codePoint))
            val partBytes = part.toByteArray(Charsets.UTF_8).size
            if (usedBytes + partBytes > maxBytes) {
                break
            }
            result.append(part)
            usedBytes += partBytes
            offset += Character.charCount(codePoint)
        }
        return result.toString()
    }

    private fun saveToDownloadsWithPermission(
        sourcePath: String,
        fileName: String,
        mimeType: String,
        relativePath: String,
        result: MethodChannel.Result
    ) {
        val needsLegacyPermission =
            Build.VERSION.SDK_INT in Build.VERSION_CODES.M until Build.VERSION_CODES.Q &&
                checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
                PackageManager.PERMISSION_GRANTED
        if (needsLegacyPermission) {
            if (pendingDownloadSave != null) {
                result.error("save_busy", getString(R.string.error_save_busy), null)
                return
            }
            pendingDownloadSave = PendingDownloadSave(
                sourcePath,
                fileName,
                mimeType,
                relativePath,
                result
            )
            requestPermissions(
                arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                downloadPermissionRequestCode
            )
            return
        }
        completeDownloadSave(sourcePath, fileName, mimeType, relativePath, result)
    }

    private fun completeDownloadSave(
        sourcePath: String,
        fileName: String,
        mimeType: String,
        relativePath: String,
        result: MethodChannel.Result
    ) {
        try {
            downloadExecutor.execute {
                Trace.beginSection("Organessonium.saveToDownloads")
                try {
                    val saved = saveToDownloads(sourcePath, fileName, mimeType, relativePath)
                    mainHandler.post { if (!activityDestroyed.get()) result.success(saved) }
                } catch (error: Exception) {
                    val message = if (error is DownloadSpaceException || error.isOutOfSpace()) {
                        getString(R.string.error_download_space)
                    } else {
                        getString(R.string.error_download_save)
                    }
                    mainHandler.post {
                        if (!activityDestroyed.get()) {
                            result.error("save_failed", message, error.javaClass.simpleName)
                        }
                    }
                } finally {
                    Trace.endSection()
                }
            }
        } catch (_: RejectedExecutionException) {
            result.error("save_failed", getString(R.string.error_download_save), null)
        }
    }

    private fun Exception.isOutOfSpace(): Boolean =
        generateSequence<Throwable>(this) { it.cause }
            .any { it is android.system.ErrnoException && it.errno == android.system.OsConstants.ENOSPC }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != downloadPermissionRequestCode) return
        val pending = pendingDownloadSave ?: return
        pendingDownloadSave = null
        if (grantResults.firstOrNull() != PackageManager.PERMISSION_GRANTED) {
            pending.result.error(
                "storage_permission_denied",
                getString(R.string.error_storage_permission_denied),
                null
            )
            return
        }
        completeDownloadSave(
            pending.sourcePath,
            pending.fileName,
            pending.mimeType,
            pending.relativePath,
            pending.result
        )
    }
    private fun deviceIdentity(): Map<String, String> {
        val configuredName = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N_MR1) {
            Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)
        } else {
            null
        }
        val model = Build.MODEL.trim()
        val manufacturer = Build.MANUFACTURER.trim()
        val fallbackName = when {
            model.isEmpty() -> "Android"
            manufacturer.isEmpty() || model.startsWith(manufacturer, ignoreCase = true) -> model
            else -> "$manufacturer $model"
        }
        return mapOf(
            "name" to (configuredName?.trim()?.takeIf { it.isNotEmpty() } ?: fallbackName),
            "type" to "phone"
        )
    }

    private fun runtimeMemoryInfo(): Map<String, Any> {
        val manager = getSystemService(ACTIVITY_SERVICE) as ActivityManager
        val info = ActivityManager.MemoryInfo()
        manager.getMemoryInfo(info)
        val runtime = Runtime.getRuntime()
        val pressure = when {
            info.lowMemory -> "critical"
            info.threshold > 0L && info.availMem <= info.threshold -> "warning"
            else -> "normal"
        }
        return mapOf(
            "availableBytes" to info.availMem,
            "thresholdBytes" to info.threshold,
            "lowMemory" to info.lowMemory,
            "lowRamDevice" to manager.isLowRamDevice,
            "totalBytes" to info.totalMem,
            "processHeapLimitBytes" to runtime.maxMemory(),
            "processHeapUsedBytes" to (runtime.totalMemory() - runtime.freeMemory()),
            "memoryPressure" to pressure
        )
    }

    private fun runtimeResourceSignals(): Map<String, Any> {
        val manager = getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager
        val capabilities = manager.activeNetwork?.let { manager.getNetworkCapabilities(it) }
        val power = getSystemService(POWER_SERVICE) as PowerManager
        val uid = applicationInfo.uid
        return mapOf(
            "downstreamKbps" to (capabilities?.linkDownstreamBandwidthKbps ?: 0),
            "upstreamKbps" to (capabilities?.linkUpstreamBandwidthKbps ?: 0),
            "receivedBytes" to TrafficStats.getUidRxBytes(uid),
            "sentBytes" to TrafficStats.getUidTxBytes(uid),
            "powerSaveMode" to power.isPowerSaveMode,
            "thermalThrottling" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
                power.currentThermalStatus >= PowerManager.THERMAL_STATUS_SEVERE)
        )
    }

    private fun saveToDownloads(
        sourcePath: String,
        fileName: String,
        mimeType: String,
        relativePath: String
    ): String {
        val source = File(sourcePath)
        require(source.isFile) { "Missing download source" }
        require(fileName.isNotBlank() && fileName == File(fileName).name && fileName != "." && fileName != "..")
        val expectedLength = source.length()
        val safeRelativePath = sanitizeRelativePath(relativePath)
        val mediaStorePath = buildString {
            append(Environment.DIRECTORY_DOWNLOADS)
            append("/Organessonium")
            if (safeRelativePath.isNotEmpty()) {
                append('/')
                append(safeRelativePath)
            }
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            checkDownloadSpace(Environment.getExternalStorageDirectory(), expectedLength)
            val resolver = applicationContext.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                put(MediaStore.Downloads.MIME_TYPE, mimeType)
                put(
                    MediaStore.Downloads.RELATIVE_PATH,
                    mediaStorePath
                )
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: error("Cannot reserve a Downloads entry")
            try {
                val descriptor = resolver.openFileDescriptor(uri, "w")
                    ?: error("Cannot open the pending Downloads entry")
                ParcelFileDescriptor.AutoCloseOutputStream(descriptor).use { output ->
                    copyDownload(source, output, expectedLength) { activityDestroyed.get() }
                    val storedLength = descriptor.statSize
                    check(storedLength < 0 || storedLength == expectedLength) { "Incomplete export" }
                }
                check(!activityDestroyed.get()) { "Export stopped" }
                values.clear()
                values.put(MediaStore.Downloads.IS_PENDING, 0)
                check(resolver.update(uri, values, null, null) == 1) { "Cannot publish download" }
                return uri.toString()
            } catch (error: Exception) {
                try {
                    resolver.delete(uri, null, null)
                } catch (cleanupError: Exception) {
                    error.addSuppressed(cleanupError)
                }
                throw error
            }
        }

        val downloads = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        val targetDirectory = if (safeRelativePath.isEmpty()) {
            "Organessonium"
        } else {
            "Organessonium/$safeRelativePath"
        }
        val targetDir = File(downloads, targetDirectory).apply { mkdirs() }
        check(targetDir.isDirectory) { "Cannot open the export directory" }
        checkDownloadSpace(targetDir, expectedLength)
        val temporary = File.createTempFile(".organessonium-", ".partial", targetDir)
        try {
            temporary.outputStream().use { output ->
                copyDownload(source, output, expectedLength) { activityDestroyed.get() }
            }
            check(temporary.length() == expectedLength && !activityDestroyed.get()) { "Incomplete export" }
            val target = availableFile(targetDir, fileName)
            check(temporary.renameTo(target)) { "Cannot publish download" }
            return target.absolutePath
        } finally {
            temporary.delete()
        }
    }

    private fun checkDownloadSpace(directory: File, expectedLength: Long) {
        val usable = directory.usableSpace
        if (usable in 1 until expectedLength) throw DownloadSpaceException()
    }

    private fun sanitizeRelativePath(value: String): String {
        return value
            .replace('\\', '/')
            .split('/')
            .mapNotNull { segment ->
                val clean = segment.trim()
                if (clean.isEmpty() || clean == "." || clean == "..") {
                    null
                } else {
                    clean.replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001F]"), "_")
                }
            }
            .filter { it.isNotEmpty() }
            .joinToString("/")
    }

    private fun availableFile(directory: File, fileName: String): File {
        val dot = fileName.lastIndexOf('.')
        val base = if (dot > 0) fileName.substring(0, dot) else fileName
        val extension = if (dot > 0) fileName.substring(dot) else ""
        var candidate = File(directory, fileName)
        var index = 1
        while (candidate.exists()) {
            candidate = File(directory, "$base ($index)$extension")
            index++
        }
        return candidate
    }

    private fun createVideoFrame(
        sourcePath: String,
        targetPath: String,
        maxWidth: Int,
        quality: Int
    ): String {
        val source = File(sourcePath)
        require(source.exists()) { "V\u00eddeo de origem n\u00e3o encontrado." }
        val target = File(targetPath)
        target.parentFile?.mkdirs()

        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(source.absolutePath)
            val original = retriever.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                ?: error("N\u00e3o foi poss\u00edvel extrair o primeiro frame.")
            val scaled = centerCropBitmap(original, maxWidth.coerceAtLeast(96))
            FileOutputStream(target).use { output ->
                scaled.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(40, 90), output)
            }
            if (scaled !== original) {
                scaled.recycle()
            }
            original.recycle()
            return target.absolutePath
        } finally {
            retriever.release()
        }
    }

    @OptIn(UnstableApi::class)
    private fun createVideoPreview480p(
        sourcePath: String,
        targetPath: String,
        maxHeight: Int,
        result: MethodChannel.Result,
        onProgress: (Int) -> Unit
    ) {
        val source = File(sourcePath)
        if (!source.exists()) {
            result.error("video_not_found", getString(R.string.error_source_video_not_found), null)
            return
        }
        val target = File(targetPath)
        target.parentFile?.mkdirs()
        if (target.exists()) {
            target.delete()
        }

        val completed = AtomicBoolean(false)
        try {
            val mediaItem = MediaItem.fromUri(Uri.fromFile(source))
            val effects = Effects(
                emptyList(),
                listOf(Presentation.createForHeight(maxHeight.coerceAtLeast(144)))
            )
            val editedMediaItem = EditedMediaItem.Builder(mediaItem)
                .setEffects(effects)
                .build()
            val transformer = Transformer.Builder(this)
                .setVideoMimeType(MimeTypes.VIDEO_H264)
                .setAudioMimeType(MimeTypes.AUDIO_AAC)
                .addListener(object : Transformer.Listener {
                    override fun onCompleted(
                        composition: Composition,
                        exportResult: ExportResult
                    ) {
                        if (completed.compareAndSet(false, true)) {
                            onProgress(100)
                            result.success(target.absolutePath)
                        }
                    }

                    override fun onError(
                        composition: Composition,
                        exportResult: ExportResult,
                        exportException: ExportException
                    ) {
                        if (completed.compareAndSet(false, true)) {
                            result.error("transcode_failed", exportException.message, null)
                        }
                    }
                })
                .build()
            transformer.start(editedMediaItem, target.absolutePath)
            val progressHolder = ProgressHolder()
            var lastProgress = -1
            mainHandler.post(object : Runnable {
                override fun run() {
                    if (completed.get() || activityDestroyed.get()) return
                    if (transformer.getProgress(progressHolder) == Transformer.PROGRESS_STATE_AVAILABLE &&
                        progressHolder.progress > lastProgress) {
                        lastProgress = progressHolder.progress
                        onProgress(lastProgress)
                    }
                    mainHandler.postDelayed(this, 250)
                }
            })
        } catch (error: Exception) {
            if (completed.compareAndSet(false, true)) {
                result.error("transcode_failed", error.message, null)
            }
        }
    }

    private fun centerCropBitmap(source: Bitmap, targetSize: Int): Bitmap {
        val cropSize = minOf(source.width, source.height)
        val left = (source.width - cropSize) / 2
        val top = (source.height - cropSize) / 2
        val cropped = Bitmap.createBitmap(source, left, top, cropSize, cropSize)
        val scaled = Bitmap.createScaledBitmap(cropped, targetSize, targetSize, true)
        if (cropped !== source) {
            cropped.recycle()
        }
        return scaled
    }
}
