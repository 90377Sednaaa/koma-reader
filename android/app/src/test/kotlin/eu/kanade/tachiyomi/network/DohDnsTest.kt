package eu.kanade.tachiyomi.network

import okhttp3.Dns
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.net.InetAddress
import java.util.concurrent.atomic.AtomicInteger

class DohDnsTest {
    @Test
    fun providerFromIdResolvesAllKnownProvidersAndUsesPort443() {
        assertEquals(DohProvider.OFF, DohProvider.fromId(null))
        assertEquals(DohProvider.OFF, DohProvider.fromId("unknown"))
        assertEquals(DohProvider.CLOUDFLARE, DohProvider.fromId("cloudflare"))
        assertEquals(DohProvider.QUAD9, DohProvider.fromId("QUAD9"))
        assertEquals(DohProvider.ADGUARD, DohProvider.fromId(" adguard "))
        assertEquals(DohProvider.GOOGLE, DohProvider.fromId("google"))

        // Every active provider must use standard HTTPS port 443 (RFC 8484).
        for (provider in DohProvider.entries) {
            if (provider == DohProvider.OFF) continue
            val endpoint = provider.endpoint!!
            assertTrue("Expected https:// endpoint for $provider", endpoint.startsWith("https://"))
            assertFalse("Must not use non-standard port in $endpoint", endpoint.contains(":5053"))
        }
    }

    @Test
    fun shouldBypassDohHandlesLocalHostsAndLiteralIps() {
        assertTrue(DohDns.shouldBypassDoh(""))
        assertTrue(DohDns.shouldBypassDoh("localhost"))
        assertTrue(DohDns.shouldBypassDoh("nas.local"))
        assertTrue(DohDns.shouldBypassDoh("127.0.0.1"))
        assertTrue(DohDns.shouldBypassDoh("192.168.1.5"))
        assertTrue(DohDns.shouldBypassDoh("2001:4860:4860::8888"))
        assertFalse(DohDns.shouldBypassDoh("example.com"))
        assertFalse(DohDns.shouldBypassDoh("api.mangadex.org"))
    }

    @Test
    fun encodeAndDecodeWirePacketExtractsIpv4AndSkipsCname() {
        val query = DohDns.encodeDnsQuery("example.com", DohDns.TYPE_A)
        assertNotNull(query)

        val response = buildDnsResponse(
            question = query!!,
            rcode = 0,
            answers = listOf(
                // CNAME (type 5) with compression pointer to offset 12
                AnswerRecord(type = 5, ttl = 300, rdata = byteArrayOf(0x03, 'c'.code.toByte(), 'd'.code.toByte(), 'n'.code.toByte(), 0x00)),
                AnswerRecord(type = DohDns.TYPE_A, ttl = 120, rdata = byteArrayOf(93, 184.toByte(), 216.toByte(), 34)),
                AnswerRecord(type = DohDns.TYPE_A, ttl = 240, rdata = byteArrayOf(93, 184.toByte(), 216.toByte(), 35)),
            ),
        )

        val parsed = DohDns.decodeDnsResponse("example.com", response)
        assertNotNull(parsed)
        assertEquals(listOf("93.184.216.34", "93.184.216.35"), parsed!!.addresses.map { it.hostAddress })
        assertEquals("example.com", parsed.addresses.first().hostName)
        assertEquals(120L, parsed.ttlSeconds)
    }

    @Test
    fun decodeDnsResponseHandlesIpv6AndRejectsErrorOrCnameOnly() {
        val query = DohDns.encodeDnsQuery("ipv6.example.com", DohDns.TYPE_AAAA)!!
        val ipv6Bytes = InetAddress.getByName("2606:2800:220:1:248:1893:25c8:1946").address
        val okResp = buildDnsResponse(
            question = query,
            rcode = 0,
            answers = listOf(AnswerRecord(type = DohDns.TYPE_AAAA, ttl = 180, rdata = ipv6Bytes)),
        )
        val parsed = DohDns.decodeDnsResponse("ipv6.example.com", okResp)
        assertNotNull(parsed)
        assertEquals(1, parsed!!.addresses.size)
        assertEquals(180L, parsed.ttlSeconds)

        val nxDomain = buildDnsResponse(question = query, rcode = 3, answers = emptyList())
        assertNull(DohDns.decodeDnsResponse("ipv6.example.com", nxDomain))

        val cnameOnly = buildDnsResponse(
            question = query,
            rcode = 0,
            answers = listOf(AnswerRecord(type = 5, ttl = 60, rdata = byteArrayOf(0x00))),
        )
        assertNull(DohDns.decodeDnsResponse("ipv6.example.com", cnameOnly))
    }

    @Test
    fun dohDnsCachesResultsAndFallsBackOnFailure() {
        val calls = AtomicInteger(0)
        var now = 1_000L
        val fallbackAddr = listOf(InetAddress.getByName("127.0.0.1"))
        val fallback = Dns { fallbackAddr }

        val exampleQuery = DohDns.encodeDnsQuery("example.org", DohDns.TYPE_A)!!
        val exampleResp = buildDnsResponse(
            question = exampleQuery,
            rcode = 0,
            answers = listOf(
                AnswerRecord(
                    type = DohDns.TYPE_A,
                    ttl = 120,
                    rdata = byteArrayOf(93, 184.toByte(), 216.toByte(), 34),
                ),
            ),
        )

        val dns = DohDns(
            provider = DohProvider.CLOUDFLARE,
            fallback = fallback,
            nowMs = { now },
            wireFetcher = { _, queryBytes ->
                calls.incrementAndGet()
                if (queryBytes.contentEquals(exampleQuery)) exampleResp else null
            },
        )

        val first = dns.lookup("example.org")
        val second = dns.lookup("example.org")
        assertEquals(listOf("93.184.216.34"), first.map { it.hostAddress })
        assertEquals(first, second)
        assertEquals(1, calls.get())

        // After TTL expires, it re-queries.
        now += 121_000L
        dns.lookup("example.org")
        assertEquals(2, calls.get())

        // Localhost bypasses DoH without incrementing calls.
        val local = dns.lookup("localhost")
        assertEquals(fallbackAddr, local)
        assertEquals(2, calls.get())

        // Failed DoH lookup falls back cleanly to system DNS.
        val fb = dns.lookup("unreachable.invalid")
        assertEquals(fallbackAddr, fb)
    }

    @Test
    fun switchableDnsUsesFallbackWhenOff() {
        val fallbackAddr = listOf(InetAddress.getByName("127.0.0.1"))
        val switchable = SwitchableDohDns(fallback = Dns { fallbackAddr })

        assertEquals(DohProvider.OFF, switchable.provider)
        assertEquals(fallbackAddr, switchable.lookup("anything.test"))

        switchable.setProvider(DohProvider.GOOGLE)
        assertEquals(DohProvider.GOOGLE, switchable.provider)

        switchable.setProvider(DohProvider.OFF)
        assertEquals(DohProvider.OFF, switchable.provider)
        assertEquals(fallbackAddr, switchable.lookup("anything.test"))
    }

    private data class AnswerRecord(
        val type: Int,
        val ttl: Long,
        val rdata: ByteArray,
    )

    private fun buildDnsResponse(
        question: ByteArray,
        rcode: Int,
        answers: List<AnswerRecord>,
    ): ByteArray {
        val out = ByteArrayOutputStream()
        // Header (12 bytes): ID=0, QR=1 + RD=1 (0x81), RA=1 + rcode
        out.write(0x00); out.write(0x00)
        out.write(0x81); out.write(0x80 or (rcode and 0x0F))
        // QDCOUNT = 1
        out.write(0x00); out.write(0x01)
        // ANCOUNT
        out.write((answers.size ushr 8) and 0xFF); out.write(answers.size and 0xFF)
        // NSCOUNT = 0, ARCOUNT = 0
        out.write(0x00); out.write(0x00)
        out.write(0x00); out.write(0x00)
        // Copy Question section verbatim from encoded query (bytes 12..end)
        out.write(question, 12, question.size - 12)
        for (ans in answers) {
            // Name pointer to offset 12 (0xC00C)
            out.write(0xC0); out.write(0x0C)
            // TYPE
            out.write((ans.type ushr 8) and 0xFF); out.write(ans.type and 0xFF)
            // CLASS IN (1)
            out.write(0x00); out.write(0x01)
            // TTL (32-bit)
            out.write(((ans.ttl ushr 24) and 0xFF).toInt())
            out.write(((ans.ttl ushr 16) and 0xFF).toInt())
            out.write(((ans.ttl ushr 8) and 0xFF).toInt())
            out.write((ans.ttl and 0xFF).toInt())
            // RDLENGTH + RDATA
            out.write((ans.rdata.size ushr 8) and 0xFF); out.write(ans.rdata.size and 0xFF)
            out.write(ans.rdata)
        }
        return out.toByteArray()
    }
}
