package com.sakuratv.anime.network

import android.util.Base64
import com.sakuratv.anime.model.SiteConstants
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.cert.X509Certificate
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManager
import javax.net.ssl.X509TrustManager

/**
 * 自动突破 /_guard/auto.js 双 Cookie 反爬盾（guardret RC4 + guardpow SHA-256 PoW）。
 * 多线程并行解算 PoW，一次过盾后会话内全局复用。
 */
class YhdmtvGuardInterceptor : Interceptor {
    private val cookies = ConcurrentHashMap<String, String>()
    private val powRegex = Regex("""window\["__ccpow"\]=\{s:"([^"]+)",c:"([^"]*)",b:(\d+)""")

    override fun intercept(chain: Interceptor.Chain): Response {
        val original = chain.request()
        val isSiteHost = original.url.host.contains("yhdmtv.")

        var resp = chain.proceed(prepareRequest(original, isSiteHost))
        if (!isSiteHost) return resp

        repeat(2) {
            absorbSetCookies(resp)
            val ct = resp.header("Content-Type").orEmpty()
            if (!ct.contains("text/html", ignoreCase = true)) {
                return resp
            }

            val peekBody = resp.peekBody(64 * 1024).string()
            if (!peekBody.contains("/_guard/auto.js")) {
                return resp
            }

            val respGuard = extractGuardFromResponse(resp)

            synchronized(this) {
                val activeGuard = respGuard?.takeIf { it.length >= 13 }
                    ?: cookies["guard"]?.takeIf { it.length >= 13 }

                if (activeGuard != null) {
                    cookies["guard"] = activeGuard
                    cookies["guardret"] = computeGuardret(activeGuard)
                    powRegex.find(peekBody)?.let { m ->
                        val s = m.groupValues[1]
                        val c = m.groupValues[2]
                        val b = m.groupValues[3].toInt()
                        val existingPow = cookies["guardpow"]
                        if (c.isEmpty() || existingPow?.startsWith("$c.") != true) {
                            val nonce = solveGuardPowParallel(s, c, b)
                            cookies["guardpow"] = if (c.isNotEmpty()) "$c.$nonce" else nonce.toString()
                        }
                    }
                }
            }

            resp.close()
            resp = chain.proceed(prepareRequest(original, true))
        }
        absorbSetCookies(resp)
        return resp
    }

    private fun prepareRequest(req: Request, isSiteHost: Boolean): Request {
        val builder = req.newBuilder()
        if (req.header("User-Agent") == null) {
            builder.header("User-Agent", SiteConstants.USER_AGENT)
        }
        if (isSiteHost) {
            builder.header("Accept-Language", "zh-CN,zh;q=0.9")
            if (req.header("Referer") == null) {
                builder.header("Referer", "${SiteConstants.BASE_URL}/")
            }
            if (req.header("Accept") == null) {
                builder.header(
                    "Accept",
                    "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
                )
            }
            if (cookies.isNotEmpty()) {
                val cookieStr = cookies.entries.joinToString("; ") { "${it.key}=${it.value}" }
                builder.header("Cookie", cookieStr)
            }
        }
        return builder.build()
    }

    private fun extractGuardFromResponse(resp: Response): String? {
        for (raw in resp.headers("Set-Cookie")) {
            val kv = raw.substringBefore(';')
            val idx = kv.indexOf('=')
            if (idx > 0) {
                val k = kv.substring(0, idx).trim()
                val v = kv.substring(idx + 1).trim()
                if (k == "guard" && v.length >= 13) return v
            }
        }
        return null
    }

    private fun absorbSetCookies(resp: Response) {
        resp.headers("Set-Cookie").forEach { raw ->
            val kv = raw.substringBefore(';')
            val idx = kv.indexOf('=')
            if (idx > 0) {
                val k = kv.substring(0, idx).trim()
                val v = kv.substring(idx + 1).trim()
                if (v.isEmpty()) return@forEach
                if (k == "guard" && v.length < 13) return@forEach
                cookies[k] = v
            }
        }
    }

    private fun rc4(data: String, key: String): ByteArray {
        val s = IntArray(256) { it }
        val kb = key.map { it.code and 0xFF }
        var j = 0
        for (i in 0 until 256) {
            j = (j + s[i] + kb[i % kb.size]) and 0xFF
            val tmp = s[i]; s[i] = s[j]; s[j] = tmp
        }
        var i = 0
        j = 0
        val out = ByteArray(data.length)
        for (idx in data.indices) {
            i = (i + 1) and 0xFF
            j = (j + s[i]) and 0xFF
            val tmp = s[i]; s[i] = s[j]; s[j] = tmp
            val k = s[(s[i] + s[j]) and 0xFF]
            out[idx] = ((data[idx].code and 0xFF) xor k).toByte()
        }
        return out
    }

    private fun computeGuardret(guard: String): String {
        val key = guard.substring(0, 8)
        val num = guard.substring(12).toLong(10)
        val plain = (num * 2L + 16L).toString()
        return Base64.encodeToString(rc4(plain, key), Base64.NO_WRAP)
    }

    private fun solveGuardPowParallel(seed: String, challenge: String, bits: Int): Long {
        val targetBits = 15 + bits
        val fullZeroBytes = targetBits / 8
        val remBits = targetBits % 8
        val mask = if (remBits > 0) ((0xFF shl (8 - remBits)) and 0xFF) else 0
        val prefix = (seed + challenge).toByteArray(Charsets.UTF_8)

        val workers = Runtime.getRuntime().availableProcessors().coerceIn(2, 6)
        val found = AtomicLong(-1L)
        val latch = CountDownLatch(workers)

        for (w in 0 until workers) {
            Thread {
                try {
                    val md = MessageDigest.getInstance("SHA-256")
                    var nonce = w.toLong()
                    while (nonce < 50_000_000L && found.get() < 0L) {
                        md.reset()
                        md.update(prefix)
                        md.update(nonce.toString().toByteArray(Charsets.US_ASCII))
                        val d = md.digest()
                        var ok = true
                        for (i in 0 until fullZeroBytes) {
                            if (d[i].toInt() != 0) {
                                ok = false
                                break
                            }
                        }
                        if (ok && (remBits == 0 || ((d[fullZeroBytes].toInt() and 0xFF) and mask) == 0)) {
                            found.compareAndSet(-1L, nonce)
                            break
                        }
                        nonce += workers
                    }
                } finally {
                    latch.countDown()
                }
            }.start()
        }

        latch.await(20, TimeUnit.SECONDS)
        val ans = found.get()
        if (ans < 0L) throw IllegalStateException("PoW 解算超时")
        return ans
    }
}

object HttpClients {
    private val trustAllManager = object : X509TrustManager {
        override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) {}
        override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {}
        override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
    }

    private fun OkHttpClient.Builder.applyRelaxedSsl(): OkHttpClient.Builder {
        val sslContext = SSLContext.getInstance("TLS")
        sslContext.init(null, arrayOf<TrustManager>(trustAllManager), SecureRandom())
        sslSocketFactory(sslContext.socketFactory, trustAllManager)
        hostnameVerifier { _, _ -> true }
        return this
    }

    val guardInterceptor = YhdmtvGuardInterceptor()

    /** 主站 API 请求客户端（带自动过盾与会话复用） */
    val siteClient: OkHttpClient = OkHttpClient.Builder()
        .addInterceptor(guardInterceptor)
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(25, TimeUnit.SECONDS)
        .writeTimeout(15, TimeUnit.SECONDS)
        .applyRelaxedSsl()
        .build()

    /** 媒体与封面客户端（不发 Referer，兼容所有第三方图床和 m3u8 CDN） */
    val mediaClient: OkHttpClient = OkHttpClient.Builder()
        .addInterceptor { chain ->
            val req = chain.request().newBuilder()
                .removeHeader("Referer")
                .header("User-Agent", SiteConstants.USER_AGENT)
                .build()
            val resp = chain.proceed(req)
            // 站内 /cover/{id}-{hex}.jpg 404 时自动兜底到 /cover/{id}-ffffffff.jpg
            val urlStr = req.url.toString()
            if (resp.code == 404 && urlStr.contains("/cover/")) {
                val fallback = urlStr.replace(
                    Regex("""(/cover/[an]?\d+-)(?!f{8}|0{8})[0-9a-f]{8}(\.jpg)"""),
                    "$1ffffffff$2",
                )
                if (fallback != urlStr) {
                    resp.close()
                    return@addInterceptor chain.proceed(req.newBuilder().url(fallback).build())
                }
            }
            resp
        }
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(25, TimeUnit.SECONDS)
        .applyRelaxedSsl()
        .build()
}
