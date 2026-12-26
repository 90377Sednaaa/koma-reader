package app.koma.reader.mihon

import android.app.Application
import android.content.Context
import android.content.SharedPreferences
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.os.Build
import android.util.Log
import dalvik.system.PathClassLoader
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.source.CatalogueSource
import eu.kanade.tachiyomi.source.Source
import eu.kanade.tachiyomi.source.SourceFactory
import eu.kanade.tachiyomi.source.model.Filter
import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.online.HttpSource
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.addSingleton
import uy.kohesive.injekt.api.addSingletonFactory
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap

private const val sourceIndexKey = "source_to_apk"
private const val sourceMetaKey = "source_meta"
private const val apkMetaKey = "apk_meta"

/** Source identity saved the last time an extension was actually loaded, so a
 *  later boot can rebuild the installed list without instantiating every APK. */
private data class SourceMeta(val name: String, val lang: String, val baseUrl: String)

/** Lightweight APK manifest metadata persisted per APK file name + stat
 *  fingerprint (lastModified, apkSize) so icon-less cold boot can skip
 *  PackageManager.getPackageArchiveInfo() completely. */
private data class ApkMeta(
    val pkg: String,
    val name: String,
    val versionName: String,
    val versionCode: Long,
    val nsfw: Int,
    val extensionLib: String,
    val lastModified: Long,
    val apkSize: Long
)

class MihonExtensionManager(private val context: Context) {
    companion object {
        @Volatile
        private var instance: MihonExtensionManager? = null

        fun getInstance(context: Context): MihonExtensionManager {
            return instance ?: synchronized(this) {
                instance ?: MihonExtensionManager(context.applicationContext).also {
                    instance = it
                }
            }
        }
    }

    private val tag = "MihonExtensionManager"
    private val extensionsDir: File = File(context.filesDir, "extensions").apply {
        if (!exists()) mkdirs()
    }

    private val persistLock = Any()
    private val iconCache = ConcurrentHashMap<String, ByteArray>()
    private val sharedCoordinatorScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** Shared memo store across foreground handler and headless updater. */
    val sharedMemoCache: MutableMap<String, JsonObject> = java.util.Collections.synchronizedMap(
        object : LinkedHashMap<String, JsonObject>(64, 0.75f, true) {
            override fun removeEldestEntry(
                eldest: MutableMap.MutableEntry<String, JsonObject>?
            ): Boolean = size > 64
        }
    )

    /** Process-wide [MangaUpdateCoordinator] so foreground reads and headless
     *  background sweeps share the same per-manga lock table (preserving
     *  Mihon 1.6's single-flight `getMangaUpdate` invariant). */
    val sharedUpdateCoordinator: MangaUpdateCoordinator by lazy {
        MangaUpdateCoordinator(
            scope = sharedCoordinatorScope,
            cacheEpochProvider = { cacheEpoch },
            readMemo = { key -> sharedMemoCache[key] },
            writeMemo = { key, memo -> sharedMemoCache[key] = memo },
            onWarn = { msg -> Log.w(tag, msg) },
        )
    }

    private val classLoaders = ConcurrentHashMap<String, ClassLoader>()
    private val loadedSources = ConcurrentHashMap<Long, Source>()
    private val sourceToPkg = ConcurrentHashMap<Long, String>()

    /** pkg -> its fully instantiated sources. The previous lookup rebuilt this
     *  list with an O(n) `loadedSources.filter` copy on every call. */
    private val sourcesByPkg = ConcurrentHashMap<String, List<Source>>()

    /** One lock per package so two native calls cannot instantiate (and
     *  statically initialise) the same extension twice in parallel. */
    private val packageLocks = ConcurrentHashMap<String, Any>()

    private val sourceIndexPrefs: SharedPreferences =
        context.getSharedPreferences("mihon_source_index", Context.MODE_PRIVATE)

    /** sourceId -> APK file name. Persisted so a cache miss loads exactly one
     *  package instead of instantiating every installed extension. */
    private val sourceIndex: MutableMap<Long, String> =
        ConcurrentHashMap<Long, String>().apply { putAll(readSourceIndex()) }

    /** sourceId -> last known name/lang/baseUrl. Persisted beside the index. */
    private val sourceMeta: MutableMap<Long, SourceMeta> =
        ConcurrentHashMap<Long, SourceMeta>().apply { putAll(readSourceMeta()) }

    /** apkFileName -> last parsed manifest metadata + stat fingerprint. */
    private val apkMeta: MutableMap<String, ApkMeta> =
        ConcurrentHashMap<String, ApkMeta>().apply { putAll(readApkMeta()) }

    init {
        // Give NetworkHelper a Context before its client (and HTTP cache) is
        // first built by any Injekt/extension access below.
        NetworkHelper.INSTANCE.attachContext(context)
        MihonBreadcrumb.init(context)
        try {
            Injekt.addSingleton<Context>(context)
            val app = (context as? Application) ?: (context.applicationContext as? Application)
            if (app != null) {
                Injekt.addSingleton<Application>(app)
                Injekt.addSingleton(app)
            }
            Injekt.addSingleton<NetworkHelper>(NetworkHelper.INSTANCE)
            Injekt.addSingleton(NetworkHelper.INSTANCE)
            Injekt.addSingleton<okhttp3.CookieJar>(NetworkHelper.INSTANCE.cookieJar)
            Injekt.addSingleton(NetworkHelper.INSTANCE.cookieJar)
            Injekt.addSingletonFactory<okhttp3.OkHttpClient> { NetworkHelper.INSTANCE.client }
            val prefs = context.getSharedPreferences("extension_preferences", Context.MODE_PRIVATE)
            Injekt.addSingleton<SharedPreferences>(prefs)
            Injekt.addSingletonFactory<SharedPreferences> { prefs }
            val json = Json {
                ignoreUnknownKeys = true
                explicitNulls = false
                isLenient = true
            }
            Injekt.addSingleton<Json>(json)
            Injekt.addSingletonFactory<Json> { json }
        } catch (e: Throwable) {
            Log.w(tag, "Injekt initialization notice: ${e.message}")
        }
        cleanTombstones()
    }

    private fun cleanTombstones() {
        try {
            extensionsDir.listFiles { f ->
                f.name.startsWith(".") ||
                    f.name.endsWith(".deleted") ||
                    f.name.endsWith(".tmp")
            }?.forEach { it.delete() }
        } catch (_: Throwable) {}
    }

    private fun apkFiles(): Array<File> = extensionsDir.listFiles { file ->
        !file.name.startsWith(".") &&
            !file.name.endsWith(".deleted") &&
            file.extension.lowercase() == "apk"
    } ?: emptyArray()

    // ---------------------------------------------------------- Source index

    private fun readSourceIndex(): Map<Long, String> {
        val raw = try {
            sourceIndexPrefs.getString(sourceIndexKey, null)
        } catch (_: Throwable) {
            null
        } ?: return emptyMap()
        return try {
            val json = org.json.JSONObject(raw)
            val map = mutableMapOf<Long, String>()
            val keys = json.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                val id = key.toLongOrNull() ?: continue
                val apk = json.optString(key, "")
                if (apk.isNotEmpty()) map[id] = apk
            }
            map
        } catch (_: Throwable) {
            emptyMap()
        }
    }

    private fun persistSourceIndex() {
        synchronized(persistLock) {
            try {
                val json = org.json.JSONObject()
                for ((id, apk) in sourceIndex) json.put(id.toString(), apk)
                sourceIndexPrefs.edit().putString(sourceIndexKey, json.toString()).apply()
            } catch (e: Throwable) {
                Log.w(tag, "Could not persist the source index: ${e.message}")
            }
        }
    }

    private fun readSourceMeta(): Map<Long, SourceMeta> {
        val raw = try {
            sourceIndexPrefs.getString(sourceMetaKey, null)
        } catch (_: Throwable) {
            null
        } ?: return emptyMap()
        return try {
            val json = org.json.JSONObject(raw)
            val map = mutableMapOf<Long, SourceMeta>()
            val keys = json.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                val id = key.toLongOrNull() ?: continue
                val entry = json.optJSONObject(key) ?: continue
                val name = entry.optString("name", "")
                if (name.isEmpty()) continue
                map[id] = SourceMeta(
                    name,
                    entry.optString("lang", ""),
                    entry.optString("baseUrl", "")
                )
            }
            map
        } catch (_: Throwable) {
            emptyMap()
        }
    }

    private fun persistSourceMeta() {
        synchronized(persistLock) {
            try {
                val json = org.json.JSONObject()
                for ((id, meta) in sourceMeta) {
                    val entry = org.json.JSONObject()
                    entry.put("name", meta.name)
                    entry.put("lang", meta.lang)
                    entry.put("baseUrl", meta.baseUrl)
                    json.put(id.toString(), entry)
                }
                sourceIndexPrefs.edit().putString(sourceMetaKey, json.toString()).apply()
            } catch (e: Throwable) {
                Log.w(tag, "Could not persist the source metadata: ${e.message}")
            }
        }
    }

    private fun stripExtensionNamePrefix(raw: String): String {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return ""
        val stripped = trimmed.replace(
            Regex("^tachiyomi\\s*:\\s*", RegexOption.IGNORE_CASE),
            ""
        ).trim()
        return stripped.ifEmpty { trimmed }
    }

    private fun readApkMeta(): Map<String, ApkMeta> {
        val raw = try {
            sourceIndexPrefs.getString(apkMetaKey, null)
        } catch (_: Throwable) {
            null
        } ?: return emptyMap()
        return try {
            val json = org.json.JSONObject(raw)
            val map = mutableMapOf<String, ApkMeta>()
            val keys = json.keys()
            while (keys.hasNext()) {
                val apkName = keys.next()
                val entry = json.optJSONObject(apkName) ?: continue
                val pkg = entry.optString("pkg", "")
                val name = entry.optString("name", "")
                if (pkg.isEmpty() || name.isEmpty()) continue
                map[apkName] = ApkMeta(
                    pkg = pkg,
                    name = name,
                    versionName = entry.optString("versionName", ""),
                    versionCode = entry.optLong("versionCode", 0L),
                    nsfw = entry.optInt("nsfw", 1),
                    extensionLib = entry.optString("extensionLib", ""),
                    lastModified = entry.optLong("lastModified", -1L),
                    apkSize = entry.optLong("apkSize", -1L)
                )
            }
            map
        } catch (_: Throwable) {
            emptyMap()
        }
    }

    private fun persistApkMeta() {
        synchronized(persistLock) {
            try {
                val json = org.json.JSONObject()
                for ((apkName, meta) in apkMeta) {
                    val entry = org.json.JSONObject()
                    entry.put("pkg", meta.pkg)
                    entry.put("name", meta.name)
                    entry.put("versionName", meta.versionName)
                    entry.put("versionCode", meta.versionCode)
                    entry.put("nsfw", meta.nsfw)
                    entry.put("extensionLib", meta.extensionLib)
                    entry.put("lastModified", meta.lastModified)
                    entry.put("apkSize", meta.apkSize)
                    json.put(apkName, entry)
                }
                sourceIndexPrefs.edit().putString(apkMetaKey, json.toString()).apply()
            } catch (e: Throwable) {
                Log.w(tag, "Could not persist the APK metadata: ${e.message}")
            }
        }
    }

    private fun rememberSources(sources: List<Source>, apk: File) {
        var indexChanged = false
        var metaChanged = false
        for (source in sources) {
            if (sourceIndex.put(source.id, apk.name) != apk.name) indexChanged = true
            val meta = SourceMeta(
                source.name,
                source.lang,
                (source as? HttpSource)?.baseUrl ?: ""
            )
            if (sourceMeta.put(source.id, meta) != meta) metaChanged = true
        }
        if (indexChanged) persistSourceIndex()
        if (metaChanged) persistSourceMeta()
    }

    private fun forgetSource(sourceId: Long) {
        val indexChanged = sourceIndex.remove(sourceId) != null
        val metaChanged = sourceMeta.remove(sourceId) != null
        if (indexChanged) persistSourceIndex()
        if (metaChanged) persistSourceMeta()
    }

    /** Bumped whenever a package is installed or uninstalled, so callers can
     *  drop memoized per-source payloads. */
    @Volatile
    var cacheEpoch: Long = 0L
        private set

    /** Drops every cache entry owned by [pkg] (install, uninstall, upgrade).
     *  The key is the MANIFEST package name (see [manifestPackageName]). */
    private fun forgetPackage(pkg: String) {
        classLoaders.remove(pkg)
        sourcesByPkg.remove(pkg)
        val ids = sourceToPkg.filterValues { it == pkg }.keys.toList()
        for (id in ids) {
            loadedSources.remove(id)
            sourceToPkg.remove(id)
            sourceIndex.remove(id)
            sourceMeta.remove(id)
        }
        // The APK may have been named differently on an older install, so also
        // drop stale index entries whose file stem equals the manifest pkg.
        val staleFiles = sourceIndex.filterValues { File(it).nameWithoutExtension == pkg }.keys.toList()
        for (id in staleFiles) {
            sourceIndex.remove(id)
            sourceMeta.remove(id)
        }
        val staleApkMeta = apkMeta.entries
            .filter { (apkName, meta) ->
                meta.pkg == pkg || File(apkName).nameWithoutExtension == pkg
            }
            .map { it.key }
        for (apkName in staleApkMeta) {
            apkMeta.remove(apkName)
            iconCache.keys.removeIf { it.startsWith("$apkName:") }
        }
        persistSourceIndex()
        persistSourceMeta()
        persistApkMeta()
        cacheEpoch++
    }

    fun listExtensions(includeIcons: Boolean = true): List<Map<String, Any?>> {
        val list = mutableListOf<Map<String, Any?>>()
        val apkFiles = apkFiles()
        var apkMetaChanged = false

        val pm = context.packageManager
        for (apk in apkFiles) {
            try {
                if (apk.canWrite()) {
                    apk.setReadOnly()
                }
                val apkLastModified = apk.lastModified()
                val apkSize = apk.length()
                val indexedIds = sourceIndex.filterValues { it == apk.name }.keys
                    .sortedWith(
                        compareBy<Long> { sourceMeta[it]?.name?.lowercase() ?: "" }
                            .thenBy { it }
                    )

                // Zero-ZIP cold-boot fast path: when icons are deferred and the
                // APK stat fingerprint + source_meta are intact, avoid opening
                // the APK via PackageManager.getPackageArchiveInfo completely.
                val cachedApk = apkMeta[apk.name]
                if (!includeIcons &&
                    cachedApk != null &&
                    cachedApk.lastModified == apkLastModified &&
                    cachedApk.apkSize == apkSize &&
                    indexedIds.isNotEmpty() &&
                    indexedIds.all { sourceMeta.containsKey(it) }
                ) {
                    val sourcesInfo = indexedIds.mapNotNull { id ->
                        val meta = sourceMeta[id] ?: return@mapNotNull null
                        mapOf(
                            "id" to id.toString(),
                            "name" to meta.name,
                            "lang" to meta.lang,
                            "baseUrl" to meta.baseUrl
                        )
                    }
                    list.add(mapOf(
                        "pkg" to cachedApk.pkg,
                        "name" to stripExtensionNamePrefix(cachedApk.name),
                        "versionName" to cachedApk.versionName,
                        "versionCode" to cachedApk.versionCode,
                        "apkSize" to apkSize,
                        "nsfw" to cachedApk.nsfw,
                        "icon" to null,
                        "sources" to sourcesInfo,
                        "extensionLib" to cachedApk.extensionLib,
                        "sourcesError" to null
                    ))
                    continue
                }

                val pkgInfo = getPackageArchiveInfo(apk.absolutePath, pm) ?: continue
                val appInfo = pkgInfo.applicationInfo ?: continue
                appInfo.sourceDir = apk.absolutePath
                appInfo.publicSourceDir = apk.absolutePath

                val metaData = appInfo.metaData
                val manifestFallback by lazy { extractManifestMetadata(apk) }
                val className = metaData?.getString("tachiyomi.extension.class")
                    ?: manifestFallback.className
                    ?: ""
                // The extensionLib regex heuristic is a last resort and ONLY
                // used when the parsed <meta-data> was unavailable.
                val extensionLib = metaData?.getString("tachiyomix.extensionLib")
                    ?: if (metaData == null) fallbackExtensionLib(apk) else null
                    ?: ""
                // Normalize Android manifest boolean/0-1 nsfw flag into the
                // 1=SAFE, 2=MIXED, 3=NSFW content rating scale shared with
                // extension repo protobufs so installed 18+ extensions are not
                // misclassified as SAFE.
                val rawNsfw = metaData?.getInt("tachiyomi.extension.nsfw", 0) ?: 0
                val nsfw = if (rawNsfw >= 1) 3 else 1
                val appName = stripExtensionNamePrefix(pm.getApplicationLabel(appInfo).toString())
                val versionName = pkgInfo.versionName ?: ""
                val versionCode = getVersionCode(pkgInfo)
                val iconBytes = if (includeIcons) {
                    val iconKey = "${apk.name}:$apkLastModified:$apkSize"
                    iconCache.computeIfAbsent(iconKey) {
                        drawableToByteArray(pm.getApplicationIcon(appInfo))
                    }
                } else {
                    null
                }

                val pkg = pkgInfo.packageName ?: continue
                val freshMeta = ApkMeta(
                    pkg = pkg,
                    name = appName,
                    versionName = versionName,
                    versionCode = versionCode,
                    nsfw = nsfw,
                    extensionLib = extensionLib ?: "",
                    lastModified = apkLastModified,
                    apkSize = apkSize
                )
                if (apkMeta.put(apk.name, freshMeta) != freshMeta) {
                    apkMetaChanged = true
                }

                // Cold-boot fast path: the persisted index already names this
                // APK's sources and their metadata was saved the last time they
                // were loaded. Rebuild the list without creating a classloader;
                // getSource() instantiates just this one package on first use.
                // First boot (no index) and incomplete metadata still load.
                val canUseMeta = indexedIds.isNotEmpty() &&
                    sourcesByPkg[pkg].isNullOrEmpty() &&
                    indexedIds.all { sourceMeta.containsKey(it) }
                val sourcesInfo = mutableListOf<Map<String, Any?>>()
                val sourcesError: String?
                if (canUseMeta) {
                    for (id in indexedIds) {
                        val meta = sourceMeta[id] ?: continue
                        sourcesInfo.add(mapOf(
                            "id" to id.toString(),
                            "name" to meta.name,
                            "lang" to meta.lang,
                            "baseUrl" to meta.baseUrl
                        ))
                    }
                    sourcesError = null
                } else {
                    val loaded = loadSourcesForApk(apk, className)
                    for (source in loaded.sources) {
                        sourcesInfo.add(mapOf(
                            "id" to source.id.toString(),
                            "name" to source.name,
                            "lang" to source.lang,
                            "baseUrl" to ((source as? HttpSource)?.baseUrl ?: "")
                        ))
                    }
                    sourcesError = loaded.error
                }

                list.add(mapOf(
                    "pkg" to pkg,
                    "name" to appName,
                    "versionName" to versionName,
                    "versionCode" to versionCode,
                    "apkSize" to apkSize,
                    "nsfw" to nsfw,
                    "icon" to iconBytes,
                    "sources" to sourcesInfo,
                    // Lets the app detect an unsupported source-api generation
                    // and explain it instead of showing a silently dead source.
                    "extensionLib" to extensionLib,
                    "sourcesError" to sourcesError
                ))
            } catch (e: Throwable) {
                Log.e(tag, "Failed to inspect extension APK: ${apk.name}", e)
                // Never drop the package silently: a card carrying the reason
                // is far more useful than an extension that vanishes.
                list.add(mapOf(
                    "pkg" to apk.nameWithoutExtension,
                    "name" to apk.nameWithoutExtension,
                    "versionName" to "",
                    "versionCode" to 0,
                    "apkSize" to apk.length(),
                    "nsfw" to 0,
                    "icon" to null,
                    "sources" to emptyList<Map<String, Any?>>(),
                    "extensionLib" to "",
                    "sourcesError" to (e.message ?: e.javaClass.simpleName)
                ))
            }
        }
        if (apkMetaChanged) {
            persistApkMeta()
        }
        return list
    }

    /**
     * Atomically installs a downloaded extension with optional explicit trust
     * metadata. The download is staged into a UNIQUE temp file inside
     * [extensionsDir] (never overwriting the live, read-only, ART-mapped APK in
     * place), fully validated, and only then moved into the destination. On ANY
     * failure the temp file is deleted in [finally] and the previously installed
     * version is left untouched.
     *
     * @param expectedPkg when supplied, the manifest packageName must match.
     * @param expectedSignature when supplied, the APK signing certificate's
     *   SHA-256 (hex) must match; a missing/unreadable signature HARD FAILS.
     */
    /** Structured rejection thrown by [installExtensionOrThrow] so the Flutter
     *  bridge can surface specific security/validation error codes to users. */
    class InstallRejectionException(
        val code: String,
        override val message: String,
    ) : IOException(message)

    fun installExtension(
        sourceApkPath: String,
        expectedPkg: String? = null,
        expectedSignature: String? = null
    ): Boolean {
        return try {
            installExtensionOrThrow(sourceApkPath, expectedPkg, expectedSignature)
            true
        } catch (e: Throwable) {
            Log.e(tag, "Failed to install extension APK: $sourceApkPath (${e.message})", e)
            false
        }
    }

    @Throws(InstallRejectionException::class)
    fun installExtensionOrThrow(
        sourceApkPath: String,
        expectedPkg: String? = null,
        expectedSignature: String? = null
    ) {
        var tempFile: File? = null
        try {
            val sourceFile = File(sourceApkPath)
            if (!sourceFile.exists()) {
                throw InstallRejectionException("FILE_NOT_FOUND", "APK file does not exist")
            }
            val pm = context.packageManager

            // 1. Stage into a unique temp file inside extensionsDir. The .tmp
            //    suffix keeps it out of apkFiles()/listExtensions() scans.
            val staged = File.createTempFile("install_", ".tmp", extensionsDir)
            tempFile = staged
            sourceFile.copyTo(staged, overwrite = true)

            // 2. Validate the temp APK before touching the installed version.
            val pkgInfo = getPackageArchiveInfo(staged.absolutePath, pm)
                ?: throw InstallRejectionException(
                    "INVALID_APK",
                    "Not a valid APK (getPackageArchiveInfo failed)"
                )
            val manifestPkg = pkgInfo.packageName
                ?: throw InstallRejectionException(
                    "INVALID_APK",
                    "APK declares no manifest package name"
                )
            val incomingVersionCode = getVersionCode(pkgInfo)

            if (expectedPkg != null && manifestPkg != expectedPkg) {
                throw InstallRejectionException(
                    "PACKAGE_MISMATCH",
                    "Package mismatch: expected $expectedPkg but APK declares $manifestPkg"
                )
            }

            // Single scan for existing installed APK(s) of this package: enforce
            // no-downgrade AND same-signer matching on updates.
            val existingApks = mutableListOf<File>()
            var installedSignature: String? = null
            for (f in apkFiles()) {
                val installed = try {
                    getPackageArchiveInfo(f.absolutePath, pm)
                } catch (_: Throwable) {
                    null
                } ?: continue
                if (installed.packageName == manifestPkg) {
                    existingApks.add(f)
                    val installedVersionCode = getVersionCode(installed)
                    if (incomingVersionCode < installedVersionCode) {
                        throw InstallRejectionException(
                            "DOWNGRADE_BLOCKED",
                            "Refusing downgrade of $manifestPkg ($incomingVersionCode < $installedVersionCode)"
                        )
                    }
                    if (installedSignature == null) {
                        installedSignature = apkSignatureSha256(f.absolutePath, pm)
                    }
                }
            }

            // Signature trust: HARD BLOCK on mismatch or unreadable signature.
            val actualSignature = apkSignatureSha256(staged.absolutePath, pm)
            if (expectedSignature != null) {
                val actual = actualSignature
                    ?: throw InstallRejectionException(
                        "SIGNATURE_UNREADABLE",
                        "Signature expected but APK signing certificate could not be read"
                    )
                if (actual != normalizeHex(expectedSignature)) {
                    throw InstallRejectionException(
                        "SIGNATURE_MISMATCH",
                        "APK signing certificate does not match repository fingerprint for $manifestPkg"
                    )
                }
            } else if (installedSignature != null) {
                // Even when a repo omits a fingerprint or the user sideloads an
                // update, never silently replace an extension with a different signer.
                if (actualSignature == null || actualSignature != installedSignature) {
                    throw InstallRejectionException(
                        "SIGNATURE_MISMATCH",
                        "Update APK for $manifestPkg is signed by a different certificate than the installed version"
                    )
                }
            }

            // 3. Instantiate/validate sources from the temp BEFORE committing.
            val className = pkgInfo.applicationInfo?.metaData
                ?.getString("tachiyomi.extension.class")
                ?: extractManifestMetadata(staged).className
            try {
                validateExtensionSources(staged, className)
            } catch (e: Throwable) {
                throw InstallRejectionException(
                    "SOURCE_LOAD_FAILED",
                    e.message ?: e.javaClass.simpleName
                )
            }

            // 4. Commit under the package lock using a versioned filename so we
            //    never mutate a live ART-mapped APK in place (Android 14+ W^X).
            val pkgLock = packageLocks.computeIfAbsent(manifestPkg) { Any() }
            synchronized(pkgLock) {
                staged.setReadOnly()
                val safePkg = manifestPkg.replace(Regex("[^A-Za-z0-9._-]"), "_")
                val destFile = File(extensionsDir, "${safePkg}_${incomingVersionCode}.apk")
                if (destFile.exists()) {
                    deleteApkFile(destFile)
                }
                atomicReplace(staged, destFile)
                // The temp path no longer exists after a successful move.
                tempFile = null

                // Remove any older APK(s) declaring the same package via tombstone.
                for (f in existingApks) {
                    if (f.name != destFile.name) {
                        deleteApkFile(f)
                    }
                }

                // Invalidate caches for the freshly committed package.
                try {
                    forgetPackage(manifestPkg)
                } catch (e: Throwable) {
                    Log.w(tag, "Post-install cache invalidation notice: ${e.message}")
                }
            }
            Log.i(tag, "Installed extension $manifestPkg (v$incomingVersionCode)")
        } catch (e: InstallRejectionException) {
            Log.w(tag, "Rejected extension APK $sourceApkPath [${e.code}]: ${e.message}")
            throw e
        } catch (e: Throwable) {
            Log.e(tag, "Failed to install extension APK: $sourceApkPath (${e.message})", e)
            throw InstallRejectionException(
                "INSTALL_FAILED",
                e.message ?: e.javaClass.simpleName
            )
        } finally {
            // Delete the temp on ANY failure; leave the installed APK untouched.
            tempFile?.let { t ->
                if (t.exists()) {
                    try { t.setWritable(true) } catch (_: Throwable) {}
                    try { t.delete() } catch (_: Throwable) {}
                }
            }
        }
    }

    /** Parses Mihon's semicolon-delimited `tachiyomi.extension.class` manifest
     *  attribute into fully qualified class names. */
    internal fun parseExtensionClassNames(pkg: String, rawClassName: String): List<String> {
        return rawClassName.split(';')
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .map { entry -> if (entry.startsWith(".")) "$pkg$entry" else entry }
    }

    /** Builds the native library search path inside an APK for JNI `.so` libs. */
    private fun nativeLibSearchPath(apk: File): String {
        val abis = Build.SUPPORTED_ABIS ?: emptyArray()
        if (abis.isEmpty()) return ""
        return abis.joinToString(File.pathSeparator) { "${apk.absolutePath}!/lib/$it" }
    }

    /** Validates that the APK's extension class(es) load and produce sources,
     *  using a throwaway classloader so no cache is polluted by the temp path. */
    @Throws(Throwable::class)
    private fun validateExtensionSources(apk: File, rawClassName: String?) {
        val pkg = manifestPackageName(apk) ?: apk.nameWithoutExtension
        val candidate = rawClassName?.takeIf { it.isNotBlank() }
            ?: extractManifestMetadata(apk).className
            ?: throw IllegalStateException("Extension manifest declares no tachiyomi.extension.class")
        val classNames = parseExtensionClassNames(pkg, candidate)
        if (classNames.isEmpty()) {
            throw IllegalStateException("Extension manifest declares no tachiyomi.extension.class")
        }

        // Android 14+ W^X: a dynamically loaded APK must be read-only first.
        if (apk.canWrite()) {
            apk.setReadOnly()
        }
        val loader = ChildFirstPathClassLoader(
            dexPath = apk.absolutePath,
            librarySearchPath = nativeLibSearchPath(apk),
            parent = context.classLoader,
        )
        var anyProduced = false
        for (className in classNames) {
            val loadedClass = loader.loadClass(className)
            val instance = loadedClass.getDeclaredConstructor().newInstance()
            val producesSources = instance is Source ||
                instance is SourceFactory ||
                hasMethod(loadedClass, "createSources") ||
                hasMethod(loadedClass, "getSources") ||
                hasField(loadedClass, "sources")
            if (producesSources) anyProduced = true
        }
        if (!anyProduced) {
            throw IllegalStateException("Extension class(es) ${classNames.joinToString()} expose no sources")
        }
    }

    private fun hasMethod(clazz: Class<*>, name: String): Boolean = try {
        clazz.getMethod(name); true
    } catch (_: Throwable) {
        false
    }

    private fun hasField(clazz: Class<*>, name: String): Boolean = try {
        clazz.getDeclaredField(name); true
    } catch (_: Throwable) {
        false
    }

    private fun atomicReplace(temp: File, dest: File) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            moveWithNio(temp, dest)
        } else {
            moveWithRename(temp, dest)
        }
    }

    /** API 26+: atomic REPLACE_EXISTING rename. Isolated so `java.nio.file`
     *  classes are only ever resolved on O+ devices. */
    private fun moveWithNio(temp: File, dest: File) {
        java.nio.file.Files.move(
            temp.toPath(), dest.toPath(),
            java.nio.file.StandardCopyOption.REPLACE_EXISTING
        )
    }

    /** Pre-O fallback: no java.nio.file.Files available. */
    private fun moveWithRename(temp: File, dest: File) {
        if (dest.exists() && !dest.delete()) {
            throw IOException("Could not remove old ${dest.name} before replace")
        }
        if (!temp.renameTo(dest)) {
            throw IOException("Could not move temp into ${dest.name}")
        }
    }

    /** SHA-256 of the APK signing certificate(s), lowercase hex, no separators.
     *  Returns null when no signing info can be read at all. */
    @Suppress("DEPRECATION")
    private fun apkSignatureSha256(apkPath: String, pm: PackageManager): String? {
        val signingFlag = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }
        val flags = PackageManager.GET_META_DATA or signingFlag or PackageManager.GET_SIGNATURES
        val pi = getPackageArchiveInfo(apkPath, pm, flags) ?: return null
        val certs: Array<Signature>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            pi.signingInfo?.apkContentsSigners?.takeIf { it.isNotEmpty() }
                ?: pi.signatures?.takeIf { it.isNotEmpty() }
        } else {
            pi.signatures?.takeIf { it.isNotEmpty() }
        }
        if (certs.isNullOrEmpty()) return null
        val md = MessageDigest.getInstance("SHA-256")
        for (c in certs) md.update(c.toByteArray())
        return md.digest().joinToString("") { b -> "%02x".format(b.toInt() and 0xff) }
    }

    /** Strips separators/case from a supplied hex fingerprint. */
    private fun normalizeHex(value: String): String =
        value.lowercase().filter { it in '0'..'9' || it in 'a'..'f' }

    fun uninstallExtension(pkgName: String): Boolean {
        val pkgLock = packageLocks.computeIfAbsent(pkgName) { Any() }
        synchronized(pkgLock) {
            try {
                var anyDeleted = false
                val directApk = File(extensionsDir, "$pkgName.apk")
                if (directApk.exists()) {
                    if (deleteApkFile(directApk)) anyDeleted = true
                }

                val pm = context.packageManager
                val candidates = apkFiles()

                for (f in candidates) {
                    if (f.nameWithoutExtension == pkgName) {
                        if (deleteApkFile(f)) anyDeleted = true
                        continue
                    }
                    try {
                        val pkgInfo = getPackageArchiveInfo(f.absolutePath, pm)
                        if (pkgInfo?.packageName == pkgName) {
                            if (deleteApkFile(f)) anyDeleted = true
                        }
                    } catch (_: Throwable) {}
                }

                forgetPackage(pkgName)
                val safePkg = pkgName.replace(Regex("[^A-Za-z0-9._-]"), "_")
                iconCache.keys.removeIf {
                    it.startsWith("$pkgName.apk:") || it.startsWith("${safePkg}_")
                }
                cleanTombstones()
                return anyDeleted || !directApk.exists()
            } catch (e: Throwable) {
                Log.e(tag, "Failed to uninstall extension: $pkgName", e)
                return false
            }
        }
    }

    /** Drops live [Source] instances for the package owning [sourceId] so lazy
     *  properties (`baseUrl`, `headers`, `client`) pick up changed preferences
     *  on the next request without uninstalling the APK. */
    fun invalidateSourceInstance(sourceId: Long) {
        val pkg = sourceToPkg[sourceId] ?: return
        val lock = packageLocks.computeIfAbsent(pkg) { Any() }
        synchronized(lock) {
            sourcesByPkg.remove(pkg)?.forEach { s ->
                loadedSources.remove(s.id)
                sourceToPkg.remove(s.id)
            }
            loadedSources.remove(sourceId)
            sourceToPkg.remove(sourceId)
            classLoaders.remove(pkg)
            cacheEpoch++
        }
    }

    /** Extracts a single installed extension's launcher icon directly to a
     *  PNG file (capped at 128×128) so Flutter never copies icon blobs across
     *  `StandardMethodCodec`. */
    fun extractExtensionIconToFile(pkgName: String, outPath: String): Boolean {
        val pm = context.packageManager
        val targetApk = apkFiles().firstOrNull { f ->
            try {
                getPackageArchiveInfo(f.absolutePath, pm)?.packageName == pkgName
            } catch (_: Throwable) {
                false
            }
        } ?: return false
        return try {
            val pkgInfo = getPackageArchiveInfo(targetApk.absolutePath, pm) ?: return false
            val appInfo = pkgInfo.applicationInfo ?: return false
            appInfo.sourceDir = targetApk.absolutePath
            appInfo.publicSourceDir = targetApk.absolutePath
            val bytes = drawableToByteArray(pm.getApplicationIcon(appInfo), maxDimPx = 128)
            val dest = File(outPath)
            dest.parentFile?.mkdirs()
            val tmp = File(dest.parentFile, "${dest.name}.tmp")
            tmp.writeBytes(bytes)
            atomicReplace(tmp, dest)
            true
        } catch (e: Throwable) {
            Log.w(tag, "extractExtensionIconToFile($pkgName) failed: ${e.message}")
            false
        }
    }

    private fun deleteApkFile(file: File): Boolean {
        if (!file.exists()) return true
        // Restore write permission so file can be cleanly deleted or renamed
        try {
            file.setWritable(true)
        } catch (_: Throwable) {}
        if (file.delete()) return true
        // If Dalvik/ART has an open memory mapping, rename AWAY from .apk to a .deleted tombstone
        // so listExtensions() will never scan it again.
        val tombstone = File(file.parentFile, "${file.nameWithoutExtension}_${System.currentTimeMillis()}.deleted")
        if (file.renameTo(tombstone)) {
            tombstone.delete()
            return true
        }
        return !file.exists()
    }

    fun getSource(sourceId: Long): Source? {
        if (sourceId <= 0L) return null
        loadedSources[sourceId]?.let { return it }

        // Fast path: the persisted index names exactly ONE package. Loading a
        // single APK instead of instantiating every installed extension is what
        // keeps opening a filter sheet (or any first browse call) from becoming
        // an N-classloader burst.
        val indexedApk = sourceIndex[sourceId]
        if (indexedApk != null) {
            val apk = File(extensionsDir, indexedApk)
            if (apk.isFile) {
                val found = loadSourcesForApk(apk, extensionClassNameFor(apk)).sources
                    .firstOrNull { it.id == sourceId }
                if (found != null) return found
            }
            // Stale entry (uninstalled, renamed): drop it and fall back to a scan.
            forgetSource(sourceId)
        }

        // Slow path: scan. The old `synchronized(loadedSources)` block never
        // coordinated with loadSourcesForApk (which locks per package), so lock
        // on the SAME per-package lock table instead.
        for (apk in apkFiles()) {
            val pkg = manifestPackageName(apk) ?: apk.nameWithoutExtension
            val lock = packageLocks.getOrPut(pkg) { Any() }
            val found = synchronized(lock) {
                val cached = loadedSources[sourceId]
                if (cached != null) {
                    cached
                } else {
                    try { if (apk.canWrite()) apk.setReadOnly() } catch (_: Throwable) {}
                    loadSourcesForApk(apk, extensionClassNameFor(apk)).sources
                        .firstOrNull { it.id == sourceId }
                }
            }
            if (found != null) return found
        }
        return null
    }

    /** The manifest-declared entry class for the extension APK. */
    private fun extensionClassNameFor(apk: File): String? {
        val metaData = try {
            getPackageArchiveInfo(apk.absolutePath, context.packageManager)
                ?.applicationInfo?.metaData
        } catch (_: Throwable) {
            null
        }
        return metaData?.getString("tachiyomi.extension.class")
            ?: extractManifestMetadata(apk).className
    }

    private data class ManifestMeta(
        val className: String?,
        val extensionLib: String?,
        val nsfw: Int
    )

    private fun extractManifestMetadata(apk: File): ManifestMeta {
        // NOTE: this is a heuristic UTF-16/UTF-8 string scan, NOT a real AXML
        // parser. It is only used to recover the extension class name when the
        // parsed <meta-data> is unavailable. The extensionLib version has its
        // own, clearly-labelled best-effort fallback (fallbackExtensionLib) and
        // intentionally is NOT guessed here from an arbitrary `1.x` token.
        try {
            java.util.zip.ZipFile(apk).use { zip ->
                val entry = zip.getEntry("AndroidManifest.xml") ?: return ManifestMeta(null, null, 0)
                val bytes = zip.getInputStream(entry).use { it.readBytes() }
                val content = "${String(bytes, Charsets.UTF_16LE)} ${String(bytes, Charsets.UTF_8)}"

                val classMatch = Regex("""(?:[a-z0-9_]+\.source\.[A-Za-z0-9_]+|\.[A-Za-z0-9_]+|eu\.kanade\.tachiyomi\.[A-Za-z0-9_.]+)""").find(content)
                return ManifestMeta(classMatch?.value, null, 0)
            }
        } catch (_: Throwable) {
            return ManifestMeta(null, null, 0)
        }
    }

    /**
     * Best-effort fallback for the `tachiyomix.extensionLib` version, consulted
     * ONLY when the parsed <meta-data> was unavailable. This is NOT a real AXML
     * string-pool/attribute parser: it decodes the manifest's UTF-16LE bytes and
     * looks for a `1.x` token ADJACENT to the literal `tachiyomix.extensionLib`
     * key in a short window. If no such adjacent token exists it returns null
     * rather than picking an unrelated `1.0` from elsewhere in the file.
     */
    private fun fallbackExtensionLib(apk: File): String? {
        return try {
            java.util.zip.ZipFile(apk).use { zip ->
                val entry = zip.getEntry("AndroidManifest.xml") ?: return null
                val bytes = zip.getInputStream(entry).use { it.readBytes() }
                val pool = String(bytes, Charsets.UTF_16LE)
                val keyIndex = pool.indexOf("tachiyomix.extensionLib")
                if (keyIndex < 0) return null
                val window = pool.substring(keyIndex, minOf(pool.length, keyIndex + 96))
                Regex("""1\.[0-9]+""").find(window)?.value
            }
        } catch (_: Throwable) {
            null
        }
    }

    /** Result of instantiating an extension package: sources plus the reason
     *  loading failed, so callers can surface a real error instead of a
     *  silently empty list. */
    private class LoadedSources(val sources: List<Source>, val error: String?)

    private fun loadSourcesForApk(apk: File, rawClassName: String?): LoadedSources {
        // Normalize on the MANIFEST package name, not the APK filename, so two
        // differently-named APKs for the same package share one cache key.
        val pkg = manifestPackageName(apk) ?: apk.nameWithoutExtension
        sourcesByPkg[pkg]?.let { cached ->
            if (cached.isNotEmpty()) return LoadedSources(cached, null)
        }

        val lock = packageLocks.getOrPut(pkg) { Any() }
        synchronized(lock) {
            // Double-check inside the package lock: two handlers racing for the
            // same extension used to instantiate it twice.
            sourcesByPkg[pkg]?.let { cached ->
                if (cached.isNotEmpty()) return LoadedSources(cached, null)
            }
            return instantiateSources(apk, pkg, rawClassName)
        }
    }

    /** Manifest package name for an APK, or null if the manifest cannot be read. */
    private fun manifestPackageName(apk: File): String? = try {
        getPackageArchiveInfo(apk.absolutePath, context.packageManager)?.packageName
    } catch (_: Throwable) {
        null
    }

    private fun instantiateSources(apk: File, pkg: String, rawClassName: String?): LoadedSources {
        val candidateClassName = rawClassName?.takeIf { it.isNotBlank() }
            ?: extractManifestMetadata(apk).className
            ?: return LoadedSources(
                emptyList(),
                "Extension manifest declares no tachiyomi.extension.class"
            )

        val classNames = parseExtensionClassNames(pkg, candidateClassName)
        if (classNames.isEmpty()) {
            return LoadedSources(
                emptyList(),
                "Extension manifest declares no tachiyomi.extension.class"
            )
        }

        try {
            // Android 14 (API 34+) strictly requires dynamically loaded code to be read-only (W^X policy).
            // A writable dex/apk file triggers: SecurityException: Writable dex file '...' is not allowed.
            if (apk.canWrite()) {
                apk.setReadOnly()
            }
            val classLoader = classLoaders.getOrPut(pkg) {
                ChildFirstPathClassLoader(
                    dexPath = apk.absolutePath,
                    librarySearchPath = nativeLibSearchPath(apk),
                    parent = context.classLoader,
                )
            }

            val sources = mutableListOf<Source>()
            for (className in classNames) {
                val loadedClass = classLoader.loadClass(className)
                val instance = loadedClass.getDeclaredConstructor().newInstance()
                if (instance is Source) {
                    sources.add(instance)
                } else if (instance is SourceFactory) {
                    sources.addAll(instance.createSources())
                } else {
                    // Check for multi-source extension via reflection
                    try {
                        val createSourcesMethod = loadedClass.getMethod("createSources")
                        @Suppress("UNCHECKED_CAST")
                        val result = createSourcesMethod.invoke(instance) as? List<Source>
                        if (result != null) {
                            sources.addAll(result)
                        }
                    } catch (_: NoSuchMethodException) {
                        try {
                            val getSourcesMethod = loadedClass.getMethod("getSources")
                            @Suppress("UNCHECKED_CAST")
                            val result = getSourcesMethod.invoke(instance) as? List<Source>
                            if (result != null) {
                                sources.addAll(result)
                            }
                        } catch (_: NoSuchMethodException) {
                            try {
                                val sourcesField = loadedClass.getDeclaredField("sources")
                                sourcesField.isAccessible = true
                                @Suppress("UNCHECKED_CAST")
                                val result = sourcesField.get(instance) as? List<Source>
                                if (result != null) {
                                    sources.addAll(result)
                                }
                            } catch (_: Throwable) {}
                        }
                    }
                }
            }

            if (sources.isEmpty()) {
                return LoadedSources(emptyList(), "No sources produced by ${classNames.joinToString()}")
            }
            for (s in sources) {
                loadedSources[s.id] = s
                sourceToPkg[s.id] = pkg
            }
            sourcesByPkg[pkg] = sources
            // Remember which APK owns each source so a later cache miss loads
            // this package alone instead of scanning every extension.
            rememberSources(sources, apk)
            return LoadedSources(sources, null)
        } catch (e: Throwable) {
            Log.e(tag, "Failed to load sources from className: ${classNames.joinToString()} in ${apk.name}", e)
            MihonBreadcrumb.mark("load ${apk.name} FAILED ${e.javaClass.simpleName}: ${e.message}")
            return LoadedSources(
                emptyList(),
                "${e.javaClass.simpleName}: ${e.message ?: "unknown error"}"
            )
        }
    }

    fun serializeFilters(filterList: FilterList): List<Map<String, Any?>> {
        return serializeFilterItems(filterList)
    }

    private fun serializeFilterItems(items: Iterable<Filter<*>>): List<Map<String, Any?>> {
        val result = mutableListOf<Map<String, Any?>>()
        var index = 0
        for (filter in items) {
            val currentIndex = index++
            try {
                val map: Map<String, Any?>? = when (filter) {
                    is Filter.Header -> mapOf(
                        "index" to currentIndex,
                        "type" to "header",
                        "name" to filter.name,
                    )
                    is Filter.Separator -> mapOf(
                        "index" to currentIndex,
                        "type" to "separator",
                        "name" to filter.name,
                    )
                    is Filter.Select<*> -> mapOf(
                        "index" to currentIndex,
                        "type" to "select",
                        "name" to filter.name,
                        "values" to filter.values.map { it?.toString() ?: "" },
                        "state" to filter.state,
                    )
                    is Filter.Text -> mapOf(
                        "index" to currentIndex,
                        "type" to "text",
                        "name" to filter.name,
                        "state" to filter.state,
                    )
                    is Filter.CheckBox -> mapOf(
                        "index" to currentIndex,
                        "type" to "checkbox",
                        "name" to filter.name,
                        "state" to filter.state,
                    )
                    is Filter.TriState -> mapOf(
                        "index" to currentIndex,
                        "type" to "tristate",
                        "name" to filter.name,
                        "state" to filter.state,
                    )
                    is Filter.Group<*> -> {
                        val children = (filter.state as? Iterable<*>)
                            ?.filterIsInstance<Filter<*>>()
                            ?: emptyList()
                        mapOf(
                            "index" to currentIndex,
                            "type" to "group",
                            "name" to filter.name,
                            "items" to serializeFilterItems(children),
                        )
                    }
                    is Filter.Sort -> mapOf(
                        "index" to currentIndex,
                        "type" to "sort",
                        "name" to filter.name,
                        "values" to filter.values.map { it },
                        "state" to filter.state?.let {
                            mapOf("index" to it.index, "ascending" to it.ascending)
                        },
                    )
                }
                if (map != null) result.add(map)
            } catch (e: Throwable) {
                Log.w(tag, "Failed to serialize filter item: ${e.message}")
            }
        }
        return result
    }

    private fun filterTypeOf(filter: Filter<*>): String = when (filter) {
        is Filter.Header -> "header"
        is Filter.Separator -> "separator"
        is Filter.Select<*> -> "select"
        is Filter.Text -> "text"
        is Filter.CheckBox -> "checkbox"
        is Filter.TriState -> "tristate"
        is Filter.Group<*> -> "group"
        is Filter.Sort -> "sort"
    }

    /** Resolve a filter by exact type+index first (disambiguates duplicate
     *  names), then fall back to a name match. */
    private fun resolveFilter(filters: List<Filter<*>>, fState: Map<String, Any?>): Filter<*>? {
        val index = (fState["index"] as? Number)?.toInt()
        val type = fState["type"] as? String
        if (index != null && index in filters.indices && !type.isNullOrEmpty()) {
            val candidate = filters[index]
            if (filterTypeOf(candidate) == type) return candidate
        }
        val name = fState["name"] as? String ?: return null
        if (!type.isNullOrEmpty()) {
            filters.firstOrNull { it.name == name && filterTypeOf(it) == type }?.let { return it }
        }
        return filters.firstOrNull { it.name == name }
    }

    fun applyFilters(filterList: FilterList, rawFilterState: List<Map<String, Any?>>) {
        applyFilterItems(filterList, rawFilterState)
    }

    private fun applyFilterItems(filters: List<Filter<*>>, rawFilterState: List<Map<String, Any?>>) {
        for (fState in rawFilterState) {
            val filter = resolveFilter(filters, fState) ?: continue
            when (filter) {
                is Filter.Select<*> -> {
                    val maxIdx = filter.values.size - 1
                    if (maxIdx >= 0) {
                        (fState["state"] as? Number)?.toInt()?.let {
                            filter.state = it.coerceIn(0, maxIdx)
                        }
                    }
                }
                is Filter.Text -> {
                    (fState["state"] as? String)?.let { filter.state = it }
                }
                is Filter.CheckBox -> {
                    (fState["state"] as? Boolean)?.let { filter.state = it }
                }
                is Filter.TriState -> {
                    (fState["state"] as? Number)?.toInt()?.let { filter.state = it.coerceIn(0, 2) }
                }
                is Filter.Sort -> {
                    @Suppress("UNCHECKED_CAST")
                    val sortMap = fState["state"] as? Map<String, Any?>
                    val maxIdx = filter.values.size - 1
                    if (sortMap != null && maxIdx >= 0) {
                        val index = ((sortMap["index"] as? Number)?.toInt() ?: 0).coerceIn(0, maxIdx)
                        val ascending = sortMap["ascending"] as? Boolean ?: false
                        filter.state = Filter.Sort.Selection(index, ascending)
                    } else if (fState.containsKey("state") && sortMap == null) {
                        filter.state = null
                    }
                }
                is Filter.Group<*> -> {
                    @Suppress("UNCHECKED_CAST")
                    val items = fState["items"] as? List<Map<String, Any?>> ?: continue
                    val groupFilters = (filter.state as? List<*>)?.filterIsInstance<Filter<*>>() ?: emptyList()
                    applyFilterItems(groupFilters, items)
                }
                is Filter.Header, is Filter.Separator -> {}
            }
        }
    }

    private fun getPackageArchiveInfo(
        archiveFilePath: String,
        pm: PackageManager,
        flags: Int = PackageManager.GET_META_DATA
    ): PackageInfo? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getPackageArchiveInfo(
                archiveFilePath,
                PackageManager.PackageInfoFlags.of(flags.toLong())
            )
        } else {
            @Suppress("DEPRECATION")
            pm.getPackageArchiveInfo(archiveFilePath, flags)
        }
    }

    private fun getVersionCode(pkgInfo: PackageInfo): Long {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            pkgInfo.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            pkgInfo.versionCode.toLong()
        }
    }

    private fun drawableToByteArray(drawable: Drawable, maxDimPx: Int = 128): ByteArray {
        var createdBitmap: Bitmap? = null
        var scaledBitmap: Bitmap? = null
        val bitmap = if (drawable is BitmapDrawable && drawable.bitmap != null) {
            drawable.bitmap
        } else {
            val width = if (drawable.intrinsicWidth > 0) drawable.intrinsicWidth.coerceAtMost(maxDimPx) else 96
            val height = if (drawable.intrinsicHeight > 0) drawable.intrinsicHeight.coerceAtMost(maxDimPx) else 96
            val bm = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            createdBitmap = bm
            val canvas = Canvas(bm)
            drawable.setBounds(0, 0, canvas.width, canvas.height)
            drawable.draw(canvas)
            bm
        }
        val output = if (bitmap.width > maxDimPx || bitmap.height > maxDimPx) {
            val scale = maxDimPx.toFloat() / maxOf(bitmap.width, bitmap.height).toFloat()
            val targetW = (bitmap.width * scale).toInt().coerceAtLeast(1)
            val targetH = (bitmap.height * scale).toInt().coerceAtLeast(1)
            Bitmap.createScaledBitmap(bitmap, targetW, targetH, true).also {
                scaledBitmap = it
            }
        } else {
            bitmap
        }
        return try {
            val stream = ByteArrayOutputStream()
            output.compress(Bitmap.CompressFormat.PNG, 90, stream)
            stream.toByteArray()
        } finally {
            if (scaledBitmap != null && scaledBitmap !== bitmap) {
                scaledBitmap?.recycle()
            }
            createdBitmap?.recycle()
        }
    }
}

/**
 * Child-first [PathClassLoader] for Mihon extension APKs so extension-bundled
 * libraries do not collide with the host app's versions, while shared
 * JDK/Android/host/Mihon ABI packages (including `org.jsoup.`, which
 * `ParsedHttpSource` exposes across the classloader boundary) remain strictly
 * parent-first to prevent `LinkageError` / `ClassCastException`.
 */
internal class ChildFirstPathClassLoader(
    dexPath: String,
    parent: ClassLoader,
    librarySearchPath: String? = null,
) : PathClassLoader(dexPath, librarySearchPath, parent) {
    override fun loadClass(name: String, resolve: Boolean): Class<*> {
        if (isParentFirstPackage(name)) {
            return super.loadClass(name, resolve)
        }
        synchronized(this) {
            var c = findLoadedClass(name)
            if (c == null) {
                c = try {
                    findClass(name)
                } catch (_: ClassNotFoundException) {
                    super.loadClass(name, false)
                }
            }
            if (resolve) {
                resolveClass(c)
            }
            return c
        }
    }

    companion object {
        private val PARENT_FIRST_PREFIXES = arrayOf(
            "java.",
            "javax.",
            "sun.",
            "dalvik.",
            "android.",
            "androidx.",
            "org.w3c.",
            "org.xml.",
            "org.json.",
            "org.jsoup.",
            "kotlin.",
            "kotlinx.",
            "eu.kanade.tachiyomi.",
            "app.koma.reader.",
            "okhttp3.",
            "okio.",
            "rx.",
            "uy.kohesive.injekt.",
        )

        internal fun isParentFirstPackage(name: String): Boolean {
            if (name.startsWith("eu.kanade.tachiyomi.extension.")) return false
            return PARENT_FIRST_PREFIXES.any { name.startsWith(it) }
        }
    }
}
