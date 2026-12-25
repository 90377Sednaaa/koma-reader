package eu.kanade.tachiyomi.network.interceptor

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.ScriptHandler
import androidx.webkit.UserAgentMetadata
import androidx.webkit.WebSettingsCompat
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import app.koma.reader.mihon.MihonBreadcrumb
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.io.IOException
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

/**
 * Result of one headless Cloudflare verification attempt.
 *
 * [solved] is true only when a NEW `cf_clearance` cookie for the challenged
 * host landed in the shared [CookieManager] - the same store the OkHttp
 * [eu.kanade.tachiyomi.network.AndroidCookieJar] reads from, so a solved
 * challenge is picked up by the very next request without any cookie
 * marshalling between layers.
 *
 * [interactive] means the page asked for a human (Turnstile checkbox). A
 * hidden WebView can never satisfy that, so callers should surface the
 * visible-WebView fallback immediately instead of retrying headlessly.
 */
data class CloudflareSolveResult(
    val solved: Boolean,
    val reason: String,
    val interactive: Boolean = false,
)

/** A challenge that the headless pass could not clear; the UI must fall back. */
class CloudflareChallengeException(message: String, val url: String) : IOException(message)

/**
 * Headless-first Cloudflare challenge solver.
 *
 * The WebView is created, configured and destroyed EXCLUSIVELY on the main
 * looper (Android requires it), while callers wait on a bounded latch off the
 * main thread. The WebView's user agent (AND its client-hint metadata) is set
 * to the exact UA of the challenged request, because Cloudflare binds
 * `cf_clearance` to UA + IP; a clearance minted with a different UA is
 * rejected on the retry.
 *
 * A challenge response is proof that any cookie we already held was rejected,
 * so the solver always deletes `cf_clearance` and requires the value to change
 * before reporting success. The old "a cookie exists" fast path turned every
 * expired/stale clearance into a permanent failure: the interceptor retried
 * with the same dead cookie and the source stayed blocked forever.
 *
 * Verification runs at most once per host at a time. Parallel extension calls
 * to the same blocked host share the running solve's result through
 * [SolveGate] instead of opening a WebView each; a follower that outlives its
 * own wait budget gives up with a named reason instead of blocking past its
 * caller's deadline. A failed solve is remembered for [FAILURE_TTL_MS] so the
 * rest of the burst fails fast rather than each paying the full timeout.
 */
object CloudflareSolver {
    /**
     * Kept short on purpose: extension browse calls are bounded by a 15s
     * native guard, so a 30s hidden wait could never finish in time. Most JS
     * challenges clear in 1-3s; an interactive one aborts as soon as the page
     * reports `interactiveBegin`.
     */
    const val DEFAULT_TIMEOUT_MS = 8_000L

    /**
     * How long a failed headless solve keeps answering other requests of the
     * same host with its reason. Long enough to cover one browse call's
     * parallel requests, short enough that a site which recovers is retried
     * without the user touching anything. `solveCloudflare` bypasses it with
     * `force = true`; a successful visible-WebView solve clears it.
     */
    const val FAILURE_TTL_MS = 30_000L

    private val mainHandler = Handler(Looper.getMainLooper())

    /** One headless verify per host at a time; concurrent callers share it. */
    private val gate = SolveGate<CloudflareSolveResult>()

    /** Last failed verify per host, so a burst fails fast with a real reason. */
    private val failures = FailureMemo<CloudflareSolveResult>(FAILURE_TTL_MS)

    @Volatile
    private var appContext: Context? = null

    /** Called from [eu.kanade.tachiyomi.network.NetworkHelper.attachContext]. */
    fun attach(context: Context) {
        appContext = context.applicationContext
        ClearanceUserAgents.attach(context)
    }

    /** The `cf_clearance` value currently stored for [url], if any. */
    fun clearanceValue(url: String): String? = try {
        CookieManager.getInstance().getCookie(url).orEmpty()
            .split(';')
            .map { it.trim() }
            .firstOrNull { it.startsWith("cf_clearance=", ignoreCase = true) }
            ?.substringAfter('=')
            ?.takeIf { it.isNotBlank() }
    } catch (_: Throwable) {
        null
    }

    /** Clears any memoized headless failure for [url]'s host. */
    fun clearFailure(url: String) {
        val host = ClearanceUserAgents.hostOf(url).ifEmpty { url }
        failures.clear(host)
    }

    /**
     * Removes `cf_clearance` for [url] (host-only, domain-scoped, and apex
     * parent-domain variants). A failed challenge can leave a useless cookie
     * behind; a valid one must be replaced, never trusted.
     */
    fun clearClearance(url: String) {
        try {
            val manager = CookieManager.getInstance()
            manager.setCookie(url, "cf_clearance=; Max-Age=0; Path=/")
            val host = ClearanceUserAgents.hostOf(url)
            if (host.isNotEmpty()) {
                manager.setCookie(url, "cf_clearance=; Max-Age=0; Path=/; Domain=$host")
                manager.setCookie(url, "cf_clearance=; Max-Age=0; Path=/; Domain=.$host")
                // Expire PSL-aware apex domain (handles .co.uk / .com.br cleanly).
                val apex = ClearanceUserAgents.apexOfHost(host)
                if (apex != null && apex != host) {
                    manager.setCookie(url, "cf_clearance=; Max-Age=0; Path=/; Domain=$apex")
                    manager.setCookie(url, "cf_clearance=; Max-Age=0; Path=/; Domain=.$apex")
                }
            }
        } catch (_: Throwable) {
            // A jar that refuses the deletion is handled by the value-change
            // check: the stale cookie can never be mistaken for a fresh one.
        }
    }

    /**
     * Attempts to clear the challenge for [url] using a hidden WebView running
     * [userAgent]. Safe to call from an OkHttp worker thread; never blocks the
     * main thread for longer than the WebView setup itself.
     *
     * [headers] are the challenged request's headers, forwarded to the WebView
     * (minus headers Chromium refuses). [method] decides the URL to load: a
     * WebView can only issue GETs, and loading a POST endpoint as GET often
     * answers without a challenge, so non-GET requests earn the clearance on
     * the site root instead.
     *
     * [staleClearance] is the cookie value that was present when the request
     * was challenged. If another thread already minted a different one while
     * this caller waited, the fresh clearance is reused instead of being
     * deleted and solved again.
     *
     * [force] skips the remembered-failure memo. Only a user-initiated solve
     * (`solveCloudflare`) sets it: tapping "Solve challenge" must never be
     * answered with an error recorded seconds earlier.
     */
    fun solve(
        url: String,
        userAgent: String,
        headers: Map<String, String> = emptyMap(),
        method: String = "GET",
        staleClearance: String? = clearanceValue(url),
        timeoutMs: Long = DEFAULT_TIMEOUT_MS,
        force: Boolean = false,
    ): CloudflareSolveResult {
        // Every phase of a headless solve is breadcrumbed: a phone run must be
        // able to say WHY a challenge did not clear (setup failure, no
        // challenge served, interactive widget, or a plain timeout) instead of
        // the bare "timed out after 15s" the browse guard reports.
        val host = ClearanceUserAgents.hostOf(url)
        val startedAt = SystemClock.elapsedRealtime()
        MihonBreadcrumb.mark(
            "cf solve start host=$host ua=${if (userAgent.contains("Mobile")) "mobile" else "desktop"} method=$method",
        )
        val result = solveInner(url, userAgent, headers, method, staleClearance, timeoutMs, force)
        MihonBreadcrumb.mark(
            "cf solve end host=$host solved=${result.solved} interactive=${result.interactive} " +
                "ms=${MihonBreadcrumb.elapsedSince(startedAt)} reason=${result.reason}",
        )
        return result
    }

    /** Drops a remembered failure, so the next solve really runs. */
    fun forgetFailures(url: String) {
        failures.clear(ClearanceUserAgents.hostOf(url).ifEmpty { url })
    }

    private fun solveInner(
        url: String,
        userAgent: String,
        headers: Map<String, String>,
        method: String,
        staleClearance: String?,
        timeoutMs: Long,
        force: Boolean,
    ): CloudflareSolveResult {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            // The WebView is created on this very looper, so waiting for it
            // here can never finish. Fail loudly instead of stalling the UI.
            return CloudflareSolveResult(
                false,
                "solver must run off the main thread",
            )
        }
        val context = appContext
            ?: return CloudflareSolveResult(false, "solver has no application context")
        val host = ClearanceUserAgents.hostOf(url)
        val key = host.ifEmpty { url }

        // A verify that just failed for this host answers the rest of the
        // burst immediately. Without this, every parallel request paid its own
        // full solve timeout inside the 15s browse guard.
        if (!force) {
            failures.recent(key)?.let { memo ->
                return CloudflareSolveResult(
                    false,
                    "recent verification failed: ${memo.reason}",
                    memo.interactive,
                )
            }
        }

        val result = gate.run(key, waitBudgetMs = timeoutMs) {
            val current = clearanceValue(url)
            val currentUa = ClearanceUserAgents.get(url, current)
            if (!current.isNullOrBlank() &&
                current != staleClearance &&
                (currentUa == null || currentUa == userAgent)
            ) {
                return@run CloudflareSolveResult(
                    true,
                    "clearance minted by a concurrent solve",
                )
            }

            clearClearance(url)
            ClearanceUserAgents.remove(url)
            solveGuarded(
                context = context,
                url = url,
                userAgent = userAgent,
                headers = headers,
                method = method,
                previousClearance = staleClearance,
                timeoutMs = timeoutMs,
            )
        }

        // A follower whose own budget expired learned nothing about the host,
        // so it must not memoize anything: recording this fallback would let a
        // vague "already running" overwrite the leader's real reason.
        if (result == null) {
            return CloudflareSolveResult(false, "verification already running for $host")
        }

        if (result.solved) failures.clear(key) else failures.record(key, result)
        return result
    }

    @SuppressLint("SetJavaScriptEnabled", "JavascriptInterface")
    private fun solveGuarded(
        context: Context,
        url: String,
        userAgent: String,
        headers: Map<String, String>,
        method: String,
        previousClearance: String?,
        timeoutMs: Long,
    ): CloudflareSolveResult {
        val host = ClearanceUserAgents.hostOf(url)
        val challengeUrl = resolveCloudflareChallengeUrl(url, method)
        // Starts BEFORE the WebView is posted: creating the provider can take
        // seconds on a cold process, and that time used to sit OUTSIDE the
        // budget, so a solve could run 5s (setup) + 8s (poll) and blow the 15s
        // browse guard on its own.
        val deadline = SystemClock.elapsedRealtime() + timeoutMs
        val ready = CountDownLatch(1)
        val finished = CountDownLatch(1)
        val webRef = AtomicReference<WebView?>(null)
        val scriptRef = AtomicReference<ScriptHandler?>(null)
        val setupError = AtomicReference<Throwable?>(null)
        val failure = AtomicReference<String?>(null)
        val interactive = AtomicBoolean(false)
        val rendererGone = AtomicBoolean(false)
        val challengeFound = AtomicBoolean(false)
        val scriptInstalled = AtomicBoolean(false)
        val aborted = AtomicBoolean(false)

        fun finish(reason: String) {
            if (failure.compareAndSet(null, reason)) finished.countDown()
        }

        mainHandler.post {
            if (aborted.get()) {
                ready.countDown()
                return@post
            }
            try {
                val manager = CookieManager.getInstance()
                manager.setAcceptCookie(true)
                val web = WebView(context)
                webRef.set(web)
                manager.setAcceptThirdPartyCookies(web, true)
                web.settings.apply {
                    javaScriptEnabled = true
                    domStorageEnabled = true
                    databaseEnabled = true
                    // Images stay ON: a real browser loads them, and Turnstile
                    // probes the page for a rendered widget. Turning them off
                    // was a fingerprint difference that could fail the check.
                    loadsImagesAutomatically = true
                    useWideViewPort = true
                    loadWithOverviewMode = true
                    cacheMode = WebSettings.LOAD_DEFAULT
                    setSupportMultipleWindows(true)
                }
                web.applyUserAgent(userAgent)

                // Cloudflare's page posts {source: 'cloudflare-challenge',
                // event: ...} on window; the injected listener relays it here.
                // A hidden WebView cannot click a Turnstile checkbox, so
                // `interactiveBegin` is an immediate, honest failure.
                web.addJavascriptInterface(
                    object {
                        @JavascriptInterface
                        fun postMessage(event: String?) {
                            when (event) {
                                "interactiveBegin" -> {
                                    interactive.set(true)
                                    finish("interactive challenge")
                                }
                                "fail" -> finish("challenge script reported failure")
                            }
                        }
                    },
                    "mihon",
                )
                if (WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
                    runCatching {
                        scriptRef.set(
                            WebViewCompat.addDocumentStartJavaScript(
                                web,
                                LISTENER_SCRIPT,
                                setOf("*"),
                            ),
                        )
                        scriptInstalled.set(true)
                    }
                }

                web.webViewClient = object : WebViewClient() {
                    override fun onPageFinished(view: WebView, pageUrl: String) {
                        if (isNewClearance(url, previousClearance)) {
                            finish("cleared")
                            return
                        }
                        // Older WebView providers cannot inject at document
                        // start; the challenge page reloads, so injecting once
                        // it has loaded still catches `interactiveBegin`.
                        if (!scriptInstalled.get()) {
                            runCatching {
                                view.evaluateJavascript(LISTENER_SCRIPT, null)
                            }
                        }
                        // The challenge URL loaded but never presented a
                        // challenge, so there is nothing to solve here - abort
                        // instead of burning the whole timeout. A page that
                        // redirected elsewhere may still be mid-challenge, so
                        // only the exact URL we asked for proves that.
                        if (!challengeFound.get() && pageUrl == challengeUrl) {
                            finish("no Cloudflare challenge on the page")
                        }
                    }

                    override fun onReceivedHttpError(
                        view: WebView?,
                        request: WebResourceRequest?,
                        errorResponse: WebResourceResponse?,
                    ) {
                        if (request?.isForMainFrame != true) return
                        if (isNewClearance(url, previousClearance)) {
                            finish("cleared")
                            return
                        }
                        val mitigated = errorResponse?.responseHeaders?.entries
                            ?.firstOrNull { it.key.equals("cf-mitigated", ignoreCase = true) }
                            ?.value
                        val server = errorResponse?.responseHeaders?.entries
                            ?.firstOrNull { it.key.equals("server", ignoreCase = true) }
                            ?.value
                        val code = errorResponse?.statusCode
                        val isCfInterstitial =
                            mitigated?.contains("challenge", ignoreCase = true) == true ||
                                ((code == 403 || code == 503) &&
                                    server?.contains("cloudflare", ignoreCase = true) == true)
                        if (isCfInterstitial) {
                            challengeFound.set(true)
                            MihonBreadcrumb.mark("cf challenge seen host=$host code=$code")
                            // Expected interstitial; keep waiting for the cookie.
                            return
                        }
                        finish(
                            "challenge page answered HTTP ${code ?: "error"}",
                        )
                    }

                    override fun onReceivedError(
                        view: WebView?,
                        request: WebResourceRequest?,
                        error: android.webkit.WebResourceError?,
                    ) {
                        if (request?.isForMainFrame != true) return
                        val desc = try {
                            error?.description?.toString()
                        } catch (_: Throwable) {
                            null
                        }
                        finish("WebView network error: ${desc ?: "unreachable"}")
                    }

                    override fun onReceivedSslError(
                        view: WebView?,
                        handler: android.webkit.SslErrorHandler?,
                        error: android.net.http.SslError?,
                    ) {
                        handler?.cancel()
                        finish("WebView SSL error")
                    }

                    override fun onRenderProcessGone(
                        view: WebView,
                        detail: RenderProcessGoneDetail,
                    ): Boolean {
                        // Not returning true kills the whole app; failing the
                        // bypass is enough and the renderer must not be touched.
                        rendererGone.set(true)
                        finish("WebView renderer gone")
                        return true
                    }
                }
                web.loadUrl(challengeUrl, webViewHeaders(headers))
            } catch (t: Throwable) {
                setupError.set(t)
                finish(t.message ?: t.javaClass.simpleName)
            } finally {
                ready.countDown()
            }
        }

        try {
            // Bounded by the solve's own budget, not a fixed 5s: setup time is
            // part of the solve, so a slow WebView provider cannot add to it.
            if (!ready.await(minOf(5_000L, timeoutMs), TimeUnit.MILLISECONDS)) {
                aborted.set(true)
                return CloudflareSolveResult(false, "WebView setup timed out")
            }
            setupError.get()?.let { t ->
                return CloudflareSolveResult(false, t.message ?: t.javaClass.simpleName)
            }

            while (SystemClock.elapsedRealtime() < deadline) {
                if (isNewClearance(url, previousClearance)) {
                    success(url, userAgent)
                    return CloudflareSolveResult(true, "cf_clearance minted")
                }
                try {
                    if (finished.await(200, TimeUnit.MILLISECONDS)) break
                } catch (e: InterruptedException) {
                    Thread.currentThread().interrupt()
                    clearClearance(url)
                    ClearanceUserAgents.remove(url)
                    return CloudflareSolveResult(false, "verification interrupted")
                }
            }
            if (isNewClearance(url, previousClearance)) {
                success(url, userAgent)
                return CloudflareSolveResult(true, "cf_clearance minted")
            }

            val reason = failure.get() ?: "challenge not cleared within ${timeoutMs}ms"
            // A clearance minted by a FAILED challenge is rejected on retry.
            clearClearance(url)
            ClearanceUserAgents.remove(url)
            return CloudflareSolveResult(false, reason, interactive.get())
        } finally {
            aborted.set(true)
            mainHandler.post {
                val web = webRef.getAndSet(null)
                try {
                    scriptRef.getAndSet(null)?.remove()
                } catch (_: Throwable) {
                    // Feature teardown is best-effort.
                }
                if (web != null) {
                    if (!rendererGone.get()) {
                        try {
                            web.stopLoading()
                        } catch (_: Throwable) {
                        }
                        try {
                            web.webViewClient = WebViewClient()
                        } catch (_: Throwable) {
                        }
                        try {
                            web.onPause()
                        } catch (_: Throwable) {
                        }
                        try {
                            web.loadUrl("about:blank")
                        } catch (_: Throwable) {
                        }
                        try {
                            web.removeJavascriptInterface("mihon")
                        } catch (_: Throwable) {
                        }
                    }
                    try {
                        web.destroy()
                    } catch (_: Throwable) {
                        // Only destroy() is legal when the renderer is gone,
                        // and even that can throw on some OEM WebViews.
                    }
                }
            }
        }
    }

    private fun success(url: String, userAgent: String) {
        val clearance = clearanceValue(url)
        if (!clearance.isNullOrBlank()) {
            ClearanceUserAgents.put(url, clearance, userAgent)
        }
        try {
            CookieManager.getInstance().flush()
        } catch (_: Throwable) {
            // The in-memory jar already has the cookie; persistence is a bonus.
        }
    }

    private fun isNewClearance(url: String, previous: String?): Boolean {
        val current = clearanceValue(url) ?: return false
        return current != previous
    }

    /**
     * Sets the UA string AND a matching client-hint set. Chromium keeps
     * `Sec-CH-UA*` in sync with the real WebView brand otherwise, which
     * contradicts the spoofed UA - Cloudflare's managed challenge advertises
     * `Critical-CH: Sec-CH-UA...` and rejects that mismatch. Every hint is
     * derived from the UA itself ([clientHintsFor]): rewriting only the brand
     * list left `Platform: Android` next to a `Windows NT 10.0` UA, which is
     * exactly the kind of contradiction the challenge checks for.
     */
    private fun WebView.applyUserAgent(userAgent: String) {
        settings.userAgentString = userAgent
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.USER_AGENT_METADATA)) return
        val hints = clientHintsFor(userAgent) ?: return
        try {
            val metadata = WebSettingsCompat.getUserAgentMetadata(settings)
            val brandVersionList = metadata.brandVersionList.map { brandVersion ->
                val brand = when (brandVersion.brand) {
                    WEBVIEW_BRAND -> CHROME_BRAND
                    CHROMIUM_BRAND -> CHROMIUM_BRAND
                    else -> return@map brandVersion
                }
                UserAgentMetadata.BrandVersion.Builder()
                    .setBrand(brand)
                    .setMajorVersion(hints.majorVersion)
                    .setFullVersion(hints.fullVersion)
                    .build()
            }
            val builder = UserAgentMetadata.Builder(metadata)
                .setBrandVersionList(brandVersionList)
                .setFullVersion(hints.fullVersion)
                .setMobile(hints.mobile)
                // Always set the model: WebView's default is the real device
                // model, which would contradict a spoofed desktop UA.
                .setModel(hints.model)
            if (hints.platform.isNotEmpty()) {
                builder.setPlatform(hints.platform)
                builder.setPlatformVersion(hints.platformVersion)
            }
            if (hints.architecture.isNotEmpty()) {
                builder.setArchitecture(hints.architecture)
            }
            if (hints.bitness > 0) {
                builder.setBitness(hints.bitness)
            }
            WebSettingsCompat.setUserAgentMetadata(settings, builder.build())
        } catch (_: Throwable) {
            // Older WebView providers can reject the metadata update; the UA
            // string alone still gives the solver a chance.
        }
    }

    private fun webViewHeaders(headers: Map<String, String>): Map<String, String> {
        return headers.entries
            .filter { (name, value) -> isRequestHeaderSafe(name, value) }
            .associate { it.key to it.value }
    }

    private fun isRequestHeaderSafe(name: String, value: String): Boolean {
        val lowerName = name.lowercase(Locale.ENGLISH)
        val lowerValue = value.lowercase(Locale.ENGLISH)
        if (lowerName in UNSAFE_HEADER_NAMES) return false
        if (lowerName.startsWith("proxy-")) return false
        if (lowerName.startsWith("sec-ch-ua")) return false
        if (lowerName.startsWith("sec-fetch-")) return false
        if (lowerName == "connection" && lowerValue == "upgrade") return false
        return true
    }

    private const val WEBVIEW_BRAND = "Android WebView"
    private const val CHROMIUM_BRAND = "Chromium"
    private const val CHROME_BRAND = "Google Chrome"

    private val UNSAFE_HEADER_NAMES = setOf(
        "accept",
        "accept-encoding",
        "authorization",
        "content-length",
        "content-type",
        "host",
        "trailer",
        "te",
        "upgrade",
        "user-agent",
        "x-requested-with",
        "cookie2",
        "keep-alive",
        "transfer-encoding",
        "set-cookie",
        // The solver has just deleted cf_clearance from the jar; forwarding
        // the challenged request's Cookie header would put the stale value
        // back on the initial navigation. The WebView's own jar already holds
        // every other cookie OkHttp received.
        "cookie",
        // The renderer is killed when Origin does not match the initiator.
        "origin",
    )

    private val LISTENER_SCRIPT = """
        addEventListener("message", ({data}) => {
            if (data?.source === "cloudflare-challenge") {
                mihon?.postMessage(data.event);
            }
        })
    """.trimIndent()
}
