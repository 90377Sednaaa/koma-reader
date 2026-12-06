package eu.kanade.tachiyomi.network

import okhttp3.Dns
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.ByteArrayOutputStream
import java.net.InetAddress
import java.net.UnknownHostException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/**
 * Supported DNS-over-HTTPS resolvers using standard RFC 8484 wire format
 * (`application/dns-message`) over HTTPS port 443.
 *
 * Wire IDs (`off`, `cloudflare`, `quad9`, `adguard`, `google`) are shared with
 * Dart settings and persisted in Android SharedPreferences so DoH applies on
 * the very first cold-start request before Flutter attaches.
 */
enum class DohProvider(
    val id: String,
    val endpoint: String?,
    val bootstrapHost: String?,
    val bootstrapIps: List<String>,
) {
    OFF("off", null, null, emptyList()),
    CLOUDFLARE(
        id = "cloudflare",
        endpoint = "https://cloudflare-dns.com/dns-query",
        bootstrapHost = "cloudflare-dns.com",
        bootstrapIps = listOf("1.1.1.1", "1.0.0.1"),
    ),
    QUAD9(
        id = "quad9",
        endpoint = "https://dns.quad9.net/dns-query",
        bootstrapHost = "dns.quad9.net",
        bootstrapIps = listOf("9.9.9.9", "149.112.112.112"),
    ),
    ADGUARD(
        id = "adguard",
        endpoint = "https://dns.adguard-dns.com/dns-query",
        bootstrapHost = "dns.adguard-dns.com",
        bootstrapIps = listOf("94.140.14.14", "94.140.15.15"),
    ),
    GOOGLE(
        id = "google",
        endpoint = "https://dns.google/dns-query",
        bootstrapHost = "dns.google",
        bootstrapIps = listOf("8.8.8.8", "8.8.4.4"),
    );

    companion object {
        fun fromId(raw: String?): DohProvider {
            val normalized = raw?.trim()?.lowercase() ?: return OFF
            return entries.firstOrNull { it.id == normalized } ?: OFF
        }
    }
}

/**
 * Runtime-switchable [Dns] attached once to [NetworkHelper.client].
 *
 * Loaded Mihon extensions cache their reference to [NetworkHelper.client], so
 * routing lookups through this wrapper lets toggling DoH in Settings take
 * effect immediately without restarting the app.
 */
class SwitchableDohDns(
    private val fallback: Dns = Dns.SYSTEM,
) : Dns {
    @Volatile
    private var activeProvider: DohProvider = DohProvider.OFF

    @Volatile
    private var activeDelegate: DohDns? = null

    val provider: DohProvider
        get() = activeProvider

    fun setProvider(provider: DohProvider) {
        if (activeProvider == provider) return
        activeProvider = provider
        activeDelegate = if (provider == DohProvider.OFF) {
            null
        } else {
            DohDns(provider = provider, fallback = fallback)
        }
    }

    override fun lookup(hostname: String): List<InetAddress> {
        val delegate = activeDelegate ?: return fallback.lookup(hostname)
        return delegate.lookup(hostname)
    }
}

/**
 * Pure-Kotlin RFC 8484 DNS-over-HTTPS resolver (`application/dns-message` over
 * HTTPS port 443, zero extra Maven dependencies).
 *
 * - Uses hardcoded bootstrap IPs for the DoH endpoint itself so ISP DNS blocks
 *   on the resolver hostname cannot defeat DoH.
 * - Bypasses DoH for literal IPs and local/single-label hostnames (`localhost`,
 *   `.local`).
 * - Deduplicates concurrent lookups per host via per-host locks and caches
 *   resolved records up to their TTL (clamped 60s–600s).
 * - Falls back to [fallback] on transient errors so offline/DNS failures behave
 *   normally.
 */
class DohDns(
    private val provider: DohProvider,
    private val fallback: Dns = Dns.SYSTEM,
    private val nowMs: () -> Long = System::currentTimeMillis,
    private val wireFetcher: ((endpoint: String, query: ByteArray) -> ByteArray?)? = null,
) : Dns {
    private data class CacheEntry(
        val addresses: List<InetAddress>,
        val expiresAtMs: Long,
    )

    private val cache = ConcurrentHashMap<String, CacheEntry>()
    private val hostLocks = ConcurrentHashMap<String, Any>()

    private val bootstrapClient: OkHttpClient by lazy {
        val bootstrapDns = Dns { host ->
            if (host.equals(provider.bootstrapHost, ignoreCase = true) &&
                provider.bootstrapIps.isNotEmpty()
            ) {
                provider.bootstrapIps.mapNotNull { ip ->
                    try {
                        InetAddress.getByName(ip)
                    } catch (_: Throwable) {
                        null
                    }
                }.ifEmpty { fallback.lookup(host) }
            } else {
                fallback.lookup(host)
            }
        }
        OkHttpClient.Builder()
            .dns(bootstrapDns)
            .connectTimeout(5, TimeUnit.SECONDS)
            .readTimeout(5, TimeUnit.SECONDS)
            .callTimeout(6, TimeUnit.SECONDS)
            .build()
    }

    override fun lookup(hostname: String): List<InetAddress> {
        val cleanHost = hostname.trim().trimEnd('.').lowercase()
        if (shouldBypassDoh(cleanHost)) {
            return fallback.lookup(hostname)
        }
        val endpoint = provider.endpoint ?: return fallback.lookup(hostname)

        val now = nowMs()
        val cached = cache[cleanHost]
        if (cached != null && cached.expiresAtMs > now) {
            return cached.addresses
        }

        if (hostLocks.size > 256) hostLocks.clear()
        val lock = hostLocks.computeIfAbsent(cleanHost) { Any() }
        synchronized(lock) {
            val freshNow = nowMs()
            val afterLock = cache[cleanHost]
            if (afterLock != null && afterLock.expiresAtMs > freshNow) {
                return afterLock.addresses
            }

            val resolved = queryRecord(endpoint, cleanHost, TYPE_A)
                ?: queryRecord(endpoint, cleanHost, TYPE_AAAA)
            if (resolved != null && resolved.addresses.isNotEmpty()) {
                if (cache.size > 256) cache.clear()
                cache[cleanHost] = CacheEntry(
                    addresses = resolved.addresses,
                    expiresAtMs = freshNow + resolved.ttlSeconds.coerceIn(60L, 600L) * 1000L,
                )
                return resolved.addresses
            }
        }

        return fallback.lookup(hostname)
    }

    private fun queryRecord(
        endpoint: String,
        host: String,
        qtype: Int,
    ): ParsedDohResponse? {
        val wireQuery = encodeDnsQuery(host, qtype) ?: return null
        val wireResponse = try {
            if (wireFetcher != null) {
                wireFetcher.invoke(endpoint, wireQuery)
            } else {
                val request = Request.Builder()
                    .url(endpoint)
                    .header("Accept", DNS_MESSAGE_MIME)
                    .post(wireQuery.toRequestBody(dnsMediaType))
                    .build()
                bootstrapClient.newCall(request).execute().use { response ->
                    if (!response.isSuccessful) null else response.body.bytes()
                }
            }
        } catch (_: Throwable) {
            null
        } ?: return null

        return decodeDnsResponse(host, wireResponse)
    }

    companion object {
        const val TYPE_A = 1
        const val TYPE_AAAA = 28
        private const val CLASS_IN = 1
        private const val DNS_MESSAGE_MIME = "application/dns-message"
        private val dnsMediaType = DNS_MESSAGE_MIME.toMediaType()

        internal data class ParsedDohResponse(
            val addresses: List<InetAddress>,
            val ttlSeconds: Long,
        )

        internal fun shouldBypassDoh(cleanHost: String): Boolean {
            if (cleanHost.isEmpty()) return true
            if (isLiteralIp(cleanHost)) return true
            // Single-label hosts (`localhost`, intranet names) and mDNS `.local`
            // cannot be resolved by public DoH servers.
            if (!cleanHost.contains('.') || cleanHost.endsWith(".local")) return true
            return false
        }

        /**
         * Encodes a minimal RFC 1035 DNS query packet (ID=0 per RFC 8484 §4.1,
         * RD=1, QDCOUNT=1) for [hostname] and [qtype] (`TYPE_A` or `TYPE_AAAA`).
         */
        internal fun encodeDnsQuery(hostname: String, qtype: Int): ByteArray? {
            val labels = hostname.trim().trimEnd('.').split('.')
            if (labels.isEmpty()) return null
            val out = ByteArrayOutputStream(64)
            // Header (12 bytes): ID=0, Flags=0x0100 (RD=1), QDCOUNT=1, AN/NS/AR=0
            out.write(0x00); out.write(0x00)
            out.write(0x01); out.write(0x00)
            out.write(0x00); out.write(0x01)
            out.write(0x00); out.write(0x00)
            out.write(0x00); out.write(0x00)
            out.write(0x00); out.write(0x00)
            for (label in labels) {
                val bytes = label.toByteArray(Charsets.US_ASCII)
                if (bytes.isEmpty() || bytes.size > 63) return null
                out.write(bytes.size)
                out.write(bytes)
            }
            out.write(0x00) // root terminator
            out.write((qtype ushr 8) and 0xFF)
            out.write(qtype and 0xFF)
            out.write((CLASS_IN ushr 8) and 0xFF)
            out.write(CLASS_IN and 0xFF)
            return out.toByteArray()
        }

        /**
         * Decodes `A` (4-byte IPv4) and `AAAA` (16-byte IPv6) answer records
         * from an RFC 1035 wire-format DNS response. Uses `InetAddress.getByAddress`
         * so zero system DNS or reverse lookups are ever triggered.
         */
        internal fun decodeDnsResponse(
            hostname: String,
            packet: ByteArray,
        ): ParsedDohResponse? {
            if (packet.size < 12) return null
            val rcode = packet[3].toInt() and 0x0F
            if (rcode != 0) return null
            val qdCount = readU16(packet, 4)
            val anCount = readU16(packet, 6)
            if (anCount == 0) return null

            var offset = 12
            // Skip Question section.
            for (i in 0 until qdCount) {
                offset = skipDnsName(packet, offset)
                if (offset < 0 || offset + 4 > packet.size) return null
                offset += 4 // QTYPE + QCLASS
            }

            val addresses = mutableListOf<InetAddress>()
            var minTtl = 300L
            var sawTtl = false

            for (i in 0 until anCount) {
                offset = skipDnsName(packet, offset)
                if (offset < 0 || offset + 10 > packet.size) break
                val type = readU16(packet, offset)
                val rrClass = readU16(packet, offset + 2)
                val ttl = readU32(packet, offset + 4)
                val rdLength = readU16(packet, offset + 8)
                offset += 10
                if (offset + rdLength > packet.size) break

                if (rrClass == CLASS_IN &&
                    ((type == TYPE_A && rdLength == 4) ||
                        (type == TYPE_AAAA && rdLength == 16))
                ) {
                    val rawAddr = packet.copyOfRange(offset, offset + rdLength)
                    try {
                        addresses.add(InetAddress.getByAddress(hostname, rawAddr))
                        if (ttl > 0L) {
                            minTtl = if (!sawTtl) ttl else minOf(minTtl, ttl)
                            sawTtl = true
                        }
                    } catch (_: UnknownHostException) {
                        // Ignore malformed length.
                    }
                }
                offset += rdLength
            }

            if (addresses.isEmpty()) return null
            return ParsedDohResponse(addresses = addresses, ttlSeconds = minTtl)
        }

        private fun skipDnsName(packet: ByteArray, start: Int): Int {
            var idx = start
            var steps = 0
            while (idx < packet.size && steps < 128) {
                val len = packet[idx].toInt() and 0xFF
                if (len == 0) return idx + 1
                // Compression pointer (top two bits 11) is always 2 bytes and terminates name.
                if ((len and 0xC0) == 0xC0) {
                    return if (idx + 2 <= packet.size) idx + 2 else -1
                }
                if ((len and 0xC0) != 0) return -1
                idx += 1 + len
                steps++
            }
            return -1
        }

        private fun readU16(buf: ByteArray, offset: Int): Int =
            ((buf[offset].toInt() and 0xFF) shl 8) or (buf[offset + 1].toInt() and 0xFF)

        private fun readU32(buf: ByteArray, offset: Int): Long =
            ((buf[offset].toLong() and 0xFF) shl 24) or
                ((buf[offset + 1].toLong() and 0xFF) shl 16) or
                ((buf[offset + 2].toLong() and 0xFF) shl 8) or
                (buf[offset + 3].toLong() and 0xFF)

        internal fun isLiteralIp(value: String): Boolean {
            if (value.contains(':')) {
                return value.all {
                    it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' || it == ':' || it == '.'
                }
            }
            val parts = value.split('.')
            if (parts.size != 4) return false
            return parts.all { part ->
                val num = part.toIntOrNull() ?: return@all false
                num in 0..255
            }
        }
    }
}
