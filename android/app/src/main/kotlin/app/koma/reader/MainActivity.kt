package app.koma.reader

import android.app.ActivityManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.StatFs
import android.provider.Settings
import android.util.Log
import android.view.KeyEvent
import android.view.WindowManager
import androidx.core.content.FileProvider
import app.koma.reader.mihon.MihonExtensionManager
import app.koma.reader.mihon.MihonMethodChannelHandler
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File

class MainActivity : FlutterActivity() {
    private val clipboardTag = "KomaClipboard"
    private var mihonChannel: MethodChannel? = null
    private var mihonHandler: MihonMethodChannelHandler? = null
    private var clipboardChannel: MethodChannel? = null
    private var volumeKeyChannel: MethodChannel? = null
    private var updaterChannel: MethodChannel? = null
    private var deepLinkChannel: MethodChannel? = null
    private var securityChannel: MethodChannel? = null
    private var imageRegionChannel: MethodChannel? = null
    private var imageRegionHandler: NativeImageRegionChannel? = null
    private var storageChannel: MethodChannel? = null
    private var backgroundUpdatesChannel: MethodChannel? = null
    private var updateNotificationsChannel: MethodChannel? = null

    /// True when the user tapped a new-chapter OS notification before Dart
    /// registered its navigation listener. Drained by `consumePendingOpenUpdates`.
    private var pendingOpenUpdates: Boolean = false
    private var updateNotificationsReady: Boolean = false

    /// A `tachiyomi://add-repo` link that arrived before Dart was ready to
    /// consume it. Drained by `consumeInitialAddRepo`.
    private var pendingRepoUrl: String? = null

    /// True only after Dart's `DeepLinkService` has registered its handler and
    /// drained any cold-start link. Intents arriving during the splash window
    /// before that point stay in `pendingRepoUrl` instead of firing into an
    /// unregistered channel.
    private var deepLinkReady: Boolean = false
    @Volatile
    private var interceptVolumeKeys: Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableHighRefreshRate()
        if (savedInstanceState == null) {
            pendingRepoUrl = extractAddRepoUrl(intent)
            if (isOpenUpdatesIntent(intent)) {
                pendingOpenUpdates = true
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { splashScreenView ->
                splashScreenView.remove()
            }
        }
    }

    private fun enableHighRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val currentDisplay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display
        } else {
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay
        } ?: return
        val currentMode = currentDisplay.mode
        val bestMode = currentDisplay.supportedModes
            .filter {
                it.physicalWidth == currentMode.physicalWidth &&
                    it.physicalHeight == currentMode.physicalHeight
            }
            .maxByOrNull { it.refreshRate } ?: return
        if (bestMode.modeId != currentMode.modeId) {
            val params = window.attributes
            params.preferredDisplayModeId = bestMode.modeId
            window.attributes = params
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Defer MihonExtensionManager instantiation until the first channel
        // call runs on Dispatchers.IO so Android's UI thread never blocks on
        // OkHttp's DiskLruCache, SharedPreferences, or Injekt setup at boot.
        val handler = MihonMethodChannelHandler(applicationContext) {
            MihonExtensionManager.getInstance(applicationContext)
        }
        mihonHandler = handler
        mihonChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "koma/mihon_extension",
        ).apply { setMethodCallHandler(handler) }

        clipboardChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "koma/clipboard",
        ).apply {
            setMethodCallHandler { call, result ->
                if (call.method == "copyImage") {
                    val path = call.argument<String>("path")
                    val mime = call.argument<String>("mime") ?: "image/jpeg"
                    if (path == null) {
                        result.error("INVALID_ARGS", "path is required", null)
                        return@setMethodCallHandler
                    }
                    try {
                        copyImageToClipboard(path, mime)
                        result.success(true)
                    } catch (e: Exception) {
                        Log.w(clipboardTag, "copyImage failed", e)
                        result.error("COPY_FAILED", e.message, null)
                    }
                } else {
                    result.notImplemented()
                }
            }
        }

        volumeKeyChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "koma/volume_keys",
        ).apply {
            setMethodCallHandler { call, result ->
                if (call.method == "setInterceptEnabled") {
                    interceptVolumeKeys = call.argument<Boolean>("enabled") ?: false
                    result.success(true)
                } else {
                    result.notImplemented()
                }
            }
        }

        updaterChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "koma/app_updater",
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "getSupportedAbis" -> {
                        result.success(Build.SUPPORTED_ABIS.toList())
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "path is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(installApkFile(path))
                        } catch (e: Exception) {
                            Log.w("KomaUpdater", "installApk failed", e)
                            result.error("INSTALL_FAILED", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }

        deepLinkReady = false
        deepLinkChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "koma/deep_links",
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    // Hands over the link that cold-started the app, exactly
                    // once: a second call answers null so a rebuilt Flutter
                    // shell cannot re-open the dialog.
                    "consumeInitialAddRepo" -> {
                        deepLinkReady = true
                        val pending = pendingRepoUrl
                        pendingRepoUrl = null
                        result.success(pending)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        securityChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "koma/security",
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "setSecureScreen" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        runOnUiThread {
                            if (enabled) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            }
                        }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        imageRegionHandler = NativeImageRegionChannel(applicationContext)
        val imageRegionTaskQueue =
            flutterEngine.dartExecutor.binaryMessenger.makeBackgroundTaskQueue()
        imageRegionChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "koma/image_region",
            StandardMethodCodec.INSTANCE,
            imageRegionTaskQueue,
        ).apply {
            setMethodCallHandler(imageRegionHandler)
        }
        storageChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "koma/storage",
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAvailableBytes" -> {
                        val path = call.argument<String>("path")
                        result.success(availableStorageBytes(path))
                    }
                    "getTotalRamBytes" -> {
                        val am = getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
                        val info = ActivityManager.MemoryInfo()
                        am?.getMemoryInfo(info)
                        result.success(info.totalMem)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        backgroundUpdatesChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "koma/background_updates",
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "schedule" -> {
                        val interval = call.argument<String>("interval")
                        val wifiOnly = call.argument<Boolean>("wifiOnly") ?: true
                        val chargingOnly = call.argument<Boolean>("chargingOnly") ?: false
                        val scheduled = BackgroundUpdateScheduler.schedule(
                            context = applicationContext,
                            intervalName = interval,
                            wifiOnly = wifiOnly,
                            chargingOnly = chargingOnly,
                        )
                        result.success(scheduled)
                    }
                    "cancel" -> {
                        BackgroundUpdateScheduler.cancel(applicationContext)
                        result.success(true)
                    }
                    "consumePendingTrigger" -> {
                        result.success(
                            BackgroundUpdateScheduler.consumePendingTrigger(applicationContext),
                        )
                    }
                    else -> result.notImplemented()
                }
            }
        }
        BackgroundUpdateScheduler.activeChannel = backgroundUpdatesChannel

        updateNotificationsReady = false
        updateNotificationsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "koma/update_notifications",
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "showNewChapters" -> {
                        val rawTitles = call.argument<List<*>>("titles")
                        val titles = rawTitles?.mapNotNull { it?.toString() } ?: emptyList()
                        val totalNew = call.argument<Int>("totalNewChapters") ?: 0
                        val hideContent = call.argument<Boolean>("hideContent") ?: false
                        val shown = LibraryUpdateNotifier.showNewChapters(
                            context = applicationContext,
                            titles = titles,
                            totalNewChapters = totalNew,
                            hideContent = hideContent,
                        )
                        result.success(shown)
                    }
                    "cancel" -> {
                        LibraryUpdateNotifier.cancel(applicationContext)
                        result.success(true)
                    }
                    "consumePendingOpenUpdates" -> {
                        updateNotificationsReady = true
                        val open = pendingOpenUpdates
                        pendingOpenUpdates = false
                        result.success(open)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    /// Returns available bytes on the volume backing [path], or `-1L` when
    /// unavailable (matching Mihon's `-1L` unknown-space convention so an
    /// unreadable volume never blocks downloads).
    private fun availableStorageBytes(path: String?): Long {
        return try {
            var target: File? = if (!path.isNullOrBlank()) File(path) else filesDir
            while (target != null && !target.exists()) {
                target = target.parentFile
            }
            val resolved = target ?: filesDir
            StatFs(resolved.absolutePath).availableBytes
        } catch (_: Throwable) {
            -1L
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (isOpenUpdatesIntent(intent)) {
            val notifChannel = updateNotificationsChannel
            if (notifChannel != null && updateNotificationsReady) {
                notifChannel.invokeMethod("onOpenUpdates", null)
            } else {
                pendingOpenUpdates = true
            }
            return
        }
        val url = extractAddRepoUrl(intent) ?: return
        val channel = deepLinkChannel
        if (channel != null && deepLinkReady) {
            channel.invokeMethod("onAddRepo", url)
        } else {
            // Engine or Dart handler not ready yet (e.g. during SplashScreen
            // or activity recreation); hold it until Dart drains it.
            pendingRepoUrl = url
        }
    }

    private fun isOpenUpdatesIntent(intent: Intent?): Boolean {
        if (intent == null) return false
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) {
            return false
        }
        return intent.getStringExtra(LibraryUpdateNotifier.EXTRA_OPEN_ROUTE) ==
            LibraryUpdateNotifier.ROUTE_UPDATES
    }

    /// The `url` query parameter of a `tachiyomi://add-repo` /
    /// `mihon://add-repo` VIEW intent, or null for anything else.
    ///
    /// Ignores intents replayed when Android relaunches the task from Recents
    /// (`FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY`).
    private fun extractAddRepoUrl(intent: Intent?): String? {
        if (intent == null) return null
        if (intent.action != Intent.ACTION_VIEW) return null
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) {
            return null
        }
        val data = intent.data ?: return null
        return AddRepoDeepLink.extractUrl(
            scheme = data.scheme,
            host = data.host,
            urlParam = data.getQueryParameter("url"),
        )
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (interceptVolumeKeys) {
            val code = event.keyCode
            if (code == KeyEvent.KEYCODE_VOLUME_UP || code == KeyEvent.KEYCODE_VOLUME_DOWN) {
                if (event.action == KeyEvent.ACTION_DOWN) {
                    val direction = if (code == KeyEvent.KEYCODE_VOLUME_UP) "up" else "down"
                    volumeKeyChannel?.invokeMethod("onVolumeKey", direction)
                }
                return true
            }
        }
        return super.dispatchKeyEvent(event)
    }

    override fun onDestroy() {
        // Drop the channel handler, cancel the coroutine scope and remove any
        // pending main-handler reply callbacks before the engine goes away.
        interceptVolumeKeys = false
        clipboardChannel?.setMethodCallHandler(null)
        clipboardChannel = null
        volumeKeyChannel?.setMethodCallHandler(null)
        volumeKeyChannel = null
        updaterChannel?.setMethodCallHandler(null)
        updaterChannel = null
        deepLinkReady = false
        deepLinkChannel?.setMethodCallHandler(null)
        deepLinkChannel = null
        securityChannel?.setMethodCallHandler(null)
        securityChannel = null
        imageRegionChannel?.setMethodCallHandler(null)
        imageRegionChannel = null
        imageRegionHandler?.dispose()
        imageRegionHandler = null
        storageChannel?.setMethodCallHandler(null)
        storageChannel = null
        if (BackgroundUpdateScheduler.activeChannel === backgroundUpdatesChannel) {
            BackgroundUpdateScheduler.activeChannel = null
        }
        backgroundUpdatesChannel?.setMethodCallHandler(null)
        backgroundUpdatesChannel = null
        updateNotificationsReady = false
        updateNotificationsChannel?.setMethodCallHandler(null)
        updateNotificationsChannel = null
        mihonChannel?.setMethodCallHandler(null)
        mihonHandler?.dispose()
        mihonHandler = null
        mihonChannel = null
        super.onDestroy()
    }

    /// Puts an image file on the system clipboard as image content through
    /// the app's FileProvider. `ClipData.newUri` infers the image MIME type
    /// and grants receiving apps temporary read access. Android 13+ shows
    /// the clip in the clipboard editor and keyboards can paste it into any
    /// message field; older versions keep it for apps that accept image
    /// pastes.
    private fun copyImageToClipboard(path: String, mime: String) {
        val file = File(path)
        require(file.exists()) { "image file missing: $path" }
        val uri = FileProvider.getUriForFile(
            this,
            "$packageName.fileprovider",
            file,
        )
        // Explicit description (newUri can't force a mime) + the same
        // grant-read intent newUri attaches, so receiving apps may read
        // the FileProvider content.
        val description = android.content.ClipDescription("Koma page", arrayOf(mime))
        val grant = android.content.Intent().apply {
            addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val item = ClipData.Item(null as CharSequence?, null as String?, grant, uri)
        val clip = ClipData(description, item)
        val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        cm.setPrimaryClip(clip)
    }

    /// Launches Android's system package installer for a downloaded update APK
    /// using the app's FileProvider (keeping the update flow inside the app
    /// without opening an external browser).
    private fun installApkFile(path: String): String {
        val file = File(path)
        require(file.exists()) { "APK file missing: $path" }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            val settingsIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName"),
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(settingsIntent)
            return "needs_permission"
        }
        val uri = FileProvider.getUriForFile(
            this,
            "$packageName.fileprovider",
            file,
        )
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
        return "launched"
    }
}
