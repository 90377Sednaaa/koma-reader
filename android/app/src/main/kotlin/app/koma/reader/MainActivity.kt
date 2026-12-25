package app.koma.reader

import android.app.ActivityManager
import android.app.KeyguardManager
import android.appwidget.AppWidgetManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.StatFs
import android.provider.Settings
import android.util.Log
import android.view.KeyEvent
import android.view.WindowManager
import androidx.core.content.FileProvider
import app.koma.reader.mihon.MihonExtensionManager
import app.koma.reader.mihon.MihonMethodChannelHandler
import app.koma.reader.widget.ContinueReadingWidgetProvider
import app.koma.reader.widget.UpdatesWidgetProvider
import app.koma.reader.widget.WidgetEntry
import app.koma.reader.widget.WidgetPayloadCodec
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean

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
    private var autoBackupChannel: MethodChannel? = null
    private var widgetsChannel: MethodChannel? = null
    private var updateNotificationsChannel: MethodChannel? = null

    /// True when the user tapped a new-chapter OS notification before Dart
    /// registered its navigation listener. Drained by `consumePendingOpenUpdates`.
    private var pendingOpenUpdates: Boolean = false
    private var pendingOpenExtensions: Boolean = false
    private var updateNotificationsReady: Boolean = false

    /// A `tachiyomi://add-repo` link that arrived before Dart was ready to
    /// consume it. Drained by `consumeInitialAddRepo`.
    private var pendingRepoUrl: String? = null

    /// A `koma://mal` / `koma://anilist` OAuth redirect that arrived before
    /// Dart was ready to consume it. Drained by `consumeInitialOAuthCallback`.
    private var pendingOAuthCallbackUrl: String? = null

    /// True only after Dart's `DeepLinkService` has registered its handler and
    /// drained any cold-start link. Intents arriving during the splash window
    /// before that point stay in `pendingRepoUrl` instead of firing into an
    /// unregistered channel.
    private var deepLinkReady: Boolean = false
    @Volatile
    private var interceptVolumeKeys: Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        clearDisplayModeLock()
        if (savedInstanceState == null) {
            pendingRepoUrl = extractAddRepoUrl(intent)
            pendingOAuthCallbackUrl = extractOAuthCallbackUrl(intent)
            if (isOpenUpdatesIntent(intent)) {
                pendingOpenUpdates = true
            } else if (isOpenExtensionsIntent(intent)) {
                pendingOpenExtensions = true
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

    private fun canAuthenticateDevice(): Boolean {
        return try {
            val sdk = Build.VERSION.SDK_INT
            if (sdk < Build.VERSION_CODES.P) return false
            val biometricManagerSuccess = if (sdk >= Build.VERSION_CODES.R) {
                val bm = getSystemService(Context.BIOMETRIC_SERVICE) as? BiometricManager
                val auth = bm?.canAuthenticate(
                    BiometricManager.Authenticators.BIOMETRIC_WEAK or
                        BiometricManager.Authenticators.DEVICE_CREDENTIAL,
                )
                auth == BiometricManager.BIOMETRIC_SUCCESS
            } else {
                false
            }
            val isDeviceSecure = if (sdk == Build.VERSION_CODES.Q) {
                val km = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
                km?.isDeviceSecure == true
            } else {
                false
            }
            val hasEnrolledFingerprint = if (sdk == Build.VERSION_CODES.P) {
                try {
                    val fm = getSystemService("fingerprint")
                    if (fm != null) {
                        val cls = fm.javaClass
                        val detected =
                            cls.getMethod("isHardwareDetected").invoke(fm) as? Boolean == true
                        val enrolled =
                            cls.getMethod("hasEnrolledFingerprints").invoke(fm) as? Boolean == true
                        detected && enrolled
                    } else {
                        false
                    }
                } catch (_: Throwable) {
                    false
                }
            } else {
                false
            }
            DeviceAuthSupport.canAuthenticateForSdk(
                sdkInt = sdk,
                biometricManagerSuccess = biometricManagerSuccess,
                isDeviceSecure = isDeviceSecure,
                hasEnrolledFingerprint = hasEnrolledFingerprint,
            )
        } catch (e: Throwable) {
            Log.w("KomaSecurity", "canAuthenticateDevice failed", e)
            false
        }
    }

    private fun authenticateDevice(reason: String, result: MethodChannel.Result) {
        val replied = AtomicBoolean(false)
        fun reply(ok: Boolean) {
            if (replied.compareAndSet(false, true)) {
                runOnUiThread { result.success(ok) }
            }
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            reply(false)
            return
        }
        runOnUiThread {
            try {
                val builder = BiometricPrompt.Builder(this)
                    .setTitle(reason)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    builder.setAllowedAuthenticators(
                        BiometricManager.Authenticators.BIOMETRIC_WEAK or
                            BiometricManager.Authenticators.DEVICE_CREDENTIAL,
                    )
                } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    @Suppress("DEPRECATION")
                    builder.setDeviceCredentialAllowed(true)
                } else {
                    builder.setNegativeButton("Cancel", mainExecutor) { _, _ -> reply(false) }
                }
                val prompt = builder.build()
                prompt.authenticate(
                    CancellationSignal(),
                    mainExecutor,
                    object : BiometricPrompt.AuthenticationCallback() {
                        override fun onAuthenticationSucceeded(
                            authResult: BiometricPrompt.AuthenticationResult?,
                        ) {
                            reply(true)
                        }

                        override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) {
                            Log.w("KomaSecurity", "Biometric error $errorCode: $errString")
                            reply(false)
                        }
                    },
                )
            } catch (e: Throwable) {
                Log.w("KomaSecurity", "authenticateDevice failed", e)
                reply(false)
            }
        }
    }

    private fun refreshAllWidgets() {
        try {
            val manager = AppWidgetManager.getInstance(applicationContext)
            val contIds = manager.getAppWidgetIds(
                ComponentName(applicationContext, ContinueReadingWidgetProvider::class.java),
            )
            if (contIds.isNotEmpty()) {
                ContinueReadingWidgetProvider().onUpdate(applicationContext, manager, contIds)
            }
            val updIds = manager.getAppWidgetIds(
                ComponentName(applicationContext, UpdatesWidgetProvider::class.java),
            )
            if (updIds.isNotEmpty()) {
                UpdatesWidgetProvider().onUpdate(applicationContext, manager, updIds)
            }
        } catch (_: Throwable) {}
    }

    private fun clearDisplayModeLock() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val params = window.attributes
        if (params.preferredDisplayModeId != 0) {
            params.preferredDisplayModeId = 0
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
        val mihonTaskQueue =
            flutterEngine.dartExecutor.binaryMessenger.makeBackgroundTaskQueue()
        mihonChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "koma/mihon_extension",
            StandardMethodCodec.INSTANCE,
            mihonTaskQueue,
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
                    "consumeInitialOAuthCallback" -> {
                        deepLinkReady = true
                        val pending = pendingOAuthCallbackUrl
                        pendingOAuthCallbackUrl = null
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
                    "setAppLockEnabled" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        getSharedPreferences(
                            ContinueReadingWidgetProvider.APP_LOCK_PREFS,
                            Context.MODE_PRIVATE,
                        ).edit()
                            .putBoolean(ContinueReadingWidgetProvider.KEY_APP_LOCK_ENABLED, enabled)
                            .apply()
                        refreshAllWidgets()
                        result.success(true)
                    }
                    "canAuthenticate" -> {
                        result.success(canAuthenticateDevice())
                    }
                    "authenticate" -> {
                        val reason = call.argument<String>("reason") ?: "Unlock Koma"
                        authenticateDevice(reason, result)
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

        autoBackupChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "koma/auto_backup",
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "schedule" -> {
                        val hours = call.argument<Int>("intervalHours") ?: 24
                        result.success(AutoBackupScheduler.schedule(applicationContext, hours))
                    }
                    "cancel" -> {
                        AutoBackupScheduler.cancel(applicationContext)
                        result.success(true)
                    }
                    "consumePendingTrigger" -> {
                        result.success(AutoBackupScheduler.consumePendingTrigger(applicationContext))
                    }
                    else -> result.notImplemented()
                }
            }
        }

        widgetsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "koma/widgets",
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "updateWidgets" -> {
                        fun parseEntries(raw: Any?): List<WidgetEntry> {
                            val list = raw as? List<*> ?: return emptyList()
                            return list.mapNotNull { item ->
                                val map = item as? Map<*, *> ?: return@mapNotNull null
                                WidgetEntry(
                                    key = map["key"]?.toString() ?: "",
                                    title = map["title"]?.toString() ?: "",
                                    subtitle = map["subtitle"]?.toString() ?: "",
                                )
                            }
                        }
                        val cont = parseEntries(call.argument<Any>("continueItems"))
                        val upd = parseEntries(call.argument<Any>("updateItems"))
                        val locked = call.argument<Boolean>("appLocked")
                        getSharedPreferences(
                            ContinueReadingWidgetProvider.WIDGET_PREFS,
                            Context.MODE_PRIVATE,
                        ).edit()
                            .putString(
                                ContinueReadingWidgetProvider.KEY_CONTINUE_ITEMS,
                                WidgetPayloadCodec.encode(cont),
                            )
                            .putString(
                                ContinueReadingWidgetProvider.KEY_UPDATE_ITEMS,
                                WidgetPayloadCodec.encode(upd),
                            )
                            .apply()
                        if (locked != null) {
                            getSharedPreferences(
                                ContinueReadingWidgetProvider.APP_LOCK_PREFS,
                                Context.MODE_PRIVATE,
                            ).edit()
                                .putBoolean(
                                    ContinueReadingWidgetProvider.KEY_APP_LOCK_ENABLED,
                                    locked,
                                )
                                .apply()
                        }
                        refreshAllWidgets()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }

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
                        val rawItems = call.argument<List<*>>("items")
                        val parsed = rawItems?.mapNotNull { entry ->
                            val map = entry as? Map<*, *> ?: return@mapNotNull null
                            UpdateNotifItem(
                                bookmarkKey = map["bookmarkKey"]?.toString() ?: "",
                                title = map["title"]?.toString() ?: "",
                                latestLabel = map["latestLabel"]?.toString() ?: "",
                                newCount = (map["newCount"] as? Number)?.toInt() ?: 0,
                                coverPath = map["coverPath"]?.toString(),
                            )
                        } ?: emptyList()
                        val ctx = applicationContext
                        Thread {
                            val shown = if (parsed.isNotEmpty()) {
                                LibraryUpdateNotifier.showNewChaptersDetailed(
                                    context = ctx,
                                    items = parsed,
                                    totalNewChapters = totalNew,
                                    hideContent = hideContent,
                                )
                            } else {
                                LibraryUpdateNotifier.showNewChapters(
                                    context = ctx,
                                    titles = titles,
                                    totalNewChapters = totalNew,
                                    hideContent = hideContent,
                                )
                            }
                            runOnUiThread { result.success(shown) }
                        }.start()
                    }
                    "consumePendingNotificationActions" -> {
                        val prefs = applicationContext.getSharedPreferences(
                            NotificationActionReceiver.PREFS_NAME,
                            Context.MODE_PRIVATE,
                        )
                        val markRead = prefs.getStringSet(
                            NotificationActionReceiver.KEY_PENDING_MARK_READ,
                            emptySet(),
                        )?.toList() ?: emptyList()
                        val download = prefs.getStringSet(
                            NotificationActionReceiver.KEY_PENDING_DOWNLOAD,
                            emptySet(),
                        )?.toList() ?: emptyList()
                        if (markRead.isNotEmpty() || download.isNotEmpty()) {
                            prefs.edit()
                                .remove(NotificationActionReceiver.KEY_PENDING_MARK_READ)
                                .remove(NotificationActionReceiver.KEY_PENDING_DOWNLOAD)
                                .apply()
                        }
                        result.success(
                            mapOf(
                                "markRead" to markRead,
                                "download" to download,
                            ),
                        )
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
                    "showExtensionUpdates" -> {
                        val rawNames = call.argument<List<*>>("names")
                        val names = rawNames?.mapNotNull { it?.toString() } ?: emptyList()
                        val shown = LibraryUpdateNotifier.showExtensionUpdates(
                            context = applicationContext,
                            names = names,
                        )
                        result.success(shown)
                    }
                    "cancelExtensionUpdates" -> {
                        LibraryUpdateNotifier.cancelExtensionUpdates(applicationContext)
                        result.success(true)
                    }
                    "consumePendingOpenExtensions" -> {
                        updateNotificationsReady = true
                        val open = pendingOpenExtensions
                        pendingOpenExtensions = false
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
        if (isOpenExtensionsIntent(intent)) {
            val notifChannel = updateNotificationsChannel
            if (notifChannel != null && updateNotificationsReady) {
                notifChannel.invokeMethod("onOpenExtensions", null)
            } else {
                pendingOpenExtensions = true
            }
            return
        }
        val oauthUrl = extractOAuthCallbackUrl(intent)
        if (oauthUrl != null) {
            val channel = deepLinkChannel
            if (channel != null && deepLinkReady) {
                channel.invokeMethod("onOAuthCallback", oauthUrl)
            } else {
                pendingOAuthCallbackUrl = oauthUrl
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

    private fun isOpenExtensionsIntent(intent: Intent?): Boolean {
        if (intent == null) return false
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) {
            return false
        }
        return intent.getStringExtra(LibraryUpdateNotifier.EXTRA_OPEN_ROUTE) ==
            LibraryUpdateNotifier.ROUTE_EXTENSIONS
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

    /// The full `koma://mal?...` or `koma://anilist#...` OAuth redirect URI,
    /// or null for anything else.
    private fun extractOAuthCallbackUrl(intent: Intent?): String? {
        if (intent == null) return null
        if (intent.action != Intent.ACTION_VIEW) return null
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) {
            return null
        }
        val data = intent.data ?: return null
        return OAuthCallbackDeepLink.extractCallbackUrl(
            scheme = data.scheme,
            host = data.host,
            rawUri = data.toString(),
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
        autoBackupChannel?.setMethodCallHandler(null)
        autoBackupChannel = null
        widgetsChannel?.setMethodCallHandler(null)
        widgetsChannel = null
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
