package net.bdfz.recite.network

import com.sun.net.httpserver.HttpExchange
import com.sun.net.httpserver.HttpServer
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.net.InetSocketAddress
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

class ForumSignInExchangeTest {
    private lateinit var server: HttpServer
    private lateinit var baseUrl: String
    private val replyStatus = AtomicInteger(200)
    private val replyBody = AtomicReference(SUCCESS)
    private val exchangeCalls = AtomicInteger(0)
    private val redirectTargetCalls = AtomicInteger(0)
    private val lastMethod = AtomicReference("")
    private val lastBody = AtomicReference("")
    private val lastContentType = AtomicReference<String?>(null)
    private val lastOrigin = AtomicReference<String?>(null)
    private val lastCookie = AtomicReference<String?>(null)

    @Before
    fun setUp() {
        server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        baseUrl = "http://127.0.0.1:${server.address.port}"
        server.createContext("/api/session/native-exchange") { exchange ->
            exchangeCalls.incrementAndGet()
            lastMethod.set(exchange.requestMethod)
            lastBody.set(exchange.requestBody.bufferedReader().use { it.readText() })
            lastContentType.set(exchange.requestHeaders.getFirst("Content-Type"))
            lastOrigin.set(exchange.requestHeaders.getFirst("Origin"))
            lastCookie.set(exchange.requestHeaders.getFirst("Cookie"))
            if (replyStatus.get() in 300..399) {
                exchange.responseHeaders.add("Location", "$baseUrl/elsewhere")
            }
            exchange.respond(replyStatus.get(), replyBody.get())
        }
        server.createContext("/elsewhere") { exchange ->
            redirectTargetCalls.incrementAndGet()
            exchange.requestBody.use { it.readBytes() }
            exchange.respond(200, SUCCESS)
        }
        server.start()
    }

    @After
    fun tearDown() {
        server.stop(0)
    }

    @Test
    fun exchangePostsTheContractBodyAndStoresOnlyTheCookiePair() {
        val session = client().exchangeForumSignIn(CODE, VERIFIER)

        assertEquals("POST", lastMethod.get())
        assertEquals("application/json", lastContentType.get())
        assertNull(lastOrigin.get())
        assertNull(lastCookie.get())
        val body = JSONObject(lastBody.get())
        assertEquals(setOf("client", "code", "codeVerifier"), body.keys().asSequence().toSet())
        assertEquals("recite-android", body.getString("client"))
        assertEquals(CODE, body.getString("code"))
        assertEquals(VERIFIER, body.getString("codeVerifier"))

        assertEquals("reader-1", session.slug)
        assertEquals("Reader One", session.displayName)
        assertEquals("bdfz_uc_session=$TOKEN", session.cookie)
        assertFalse(session.toString().contains(CODE))
        assertFalse(session.toString().contains(VERIFIER))
    }

    @Test
    fun exchangedSessionWorksForFollowUpCallsLikeAPasswordSession() {
        val seenCookie = AtomicReference("")
        server.createContext("/api/progress") { exchange ->
            seenCookie.set(exchange.requestHeaders.getFirst("Cookie").orEmpty())
            exchange.respond(200, """{"items":[]}""")
        }
        val client = client()

        client.pullProgress(client.exchangeForumSignIn(CODE, VERIFIER))

        assertEquals("bdfz_uc_session=$TOKEN", seenCookie.get())
    }

    @Test
    fun displayNameAcceptsSnakeCaseAndFallsBackToSlug() {
        replyBody.set(
            """{"ok":true,"client":"recite-android","token":"$TOKEN","user":{"slug":"reader-2","display_name":"Reader Two"}}""",
        )
        assertEquals("Reader Two", client().exchangeForumSignIn(CODE, VERIFIER).displayName)

        replyBody.set(
            """{"ok":true,"client":"recite-android","token":"$TOKEN","user":{"slug":"reader-3","displayName":null}}""",
        )
        assertEquals("reader-3", client().exchangeForumSignIn(CODE, VERIFIER).displayName)
    }

    @Test
    fun expiredOrUsedCodeIsACalmFailure() {
        replyStatus.set(401)
        replyBody.set("""{"ok":false,"error":"invalid_grant $CODE"}""")

        val error = assertThrows(ApiException::class.java) {
            client().exchangeForumSignIn(CODE, VERIFIER)
        }

        assertEquals(401, error.statusCode)
        assertEquals("這次登入已失效，請再試一次。", error.message)
        assertEquals(1, exchangeCalls.get())
    }

    @Test
    fun anyStatusOtherThan200Fails() {
        listOf(201, 204, 400, 403, 429, 500).forEach { code ->
            replyStatus.set(code)
            replyBody.set(if (code == 204) "" else """{"ok":true,"message":"server said $VERIFIER"}""")

            val error = assertThrows(ApiException::class.java) {
                client().exchangeForumSignIn(CODE, VERIFIER)
            }

            assertEquals(code, error.statusCode)
            assertEquals("登入未完成，請再試一次。", error.message)
        }
    }

    @Test
    fun unexpectedSuccessShapesFail() {
        listOf(
            """{"ok":false,"client":"recite-android","token":"$TOKEN","user":{"slug":"reader-1"}}""",
            """{"client":"recite-android","token":"$TOKEN","user":{"slug":"reader-1"}}""",
            """{"ok":true,"client":"yuwen-android","token":"$TOKEN","user":{"slug":"reader-1"}}""",
            """{"ok":true,"token":"$TOKEN","user":{"slug":"reader-1"}}""",
            """{"ok":true,"client":"recite-android","user":{"slug":"reader-1"}}""",
            """{"ok":true,"client":"recite-android","token":null,"user":{"slug":"reader-1"}}""",
            """{"ok":true,"client":"recite-android","token":"","user":{"slug":"reader-1"}}""",
            """{"ok":true,"client":"recite-android","token":"a; other=1","user":{"slug":"reader-1"}}""",
            """{"ok":true,"client":"recite-android","token":"a\r\nX-Injected: 1","user":{"slug":"reader-1"}}""",
            """{"ok":true,"client":"recite-android","token":"$TOKEN"}""",
            """{"ok":true,"client":"recite-android","token":"$TOKEN","user":{"slug":""}}""",
            "not json",
        ).forEach { body ->
            replyBody.set(body)

            val error = assertThrows(body, ApiException::class.java) {
                client().exchangeForumSignIn(CODE, VERIFIER)
            }

            assertFalse(body, error.message.contains(TOKEN))
        }
    }

    @Test
    fun redirectIsNotFollowedWithTheOneTimeCode() {
        listOf(301, 302, 307, 308).forEach { code ->
            replyStatus.set(code)

            val error = assertThrows(ApiException::class.java) {
                client().exchangeForumSignIn(CODE, VERIFIER)
            }

            assertEquals(code, error.statusCode)
        }
        assertEquals(0, redirectTargetCalls.get())
    }

    @Test
    fun networkFailureHasNoStatusAndIsNotRetried() {
        server.stop(0)

        val error = assertThrows(ApiException::class.java) {
            client().exchangeForumSignIn(CODE, VERIFIER)
        }

        assertNull(error.statusCode)
        assertEquals("網路暫時不可用，請稍後再試。", error.message)
        assertTrue(error.cause != null)
        assertEquals(0, exchangeCalls.get())
    }

    private fun client() = ReciteApiClient(userCenterUrl = baseUrl)

    private fun HttpExchange.respond(status: Int, body: String) {
        val bytes = body.toByteArray()
        responseHeaders.add("Content-Type", "application/json")
        if (bytes.isEmpty()) {
            sendResponseHeaders(status, -1)
            close()
        } else {
            sendResponseHeaders(status, bytes.size.toLong())
            responseBody.use { it.write(bytes) }
        }
    }

    private companion object {
        const val VERIFIER = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        const val TOKEN = "opaque.session-token_0123456789"
        val CODE = "0123456789abcdef".repeat(4)
        val SUCCESS =
            """{"ok":true,"client":"recite-android","token":"$TOKEN","user":{"slug":"reader-1","displayName":"Reader One"}}"""
    }
}
