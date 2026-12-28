package com.sakuratv.anime.player

import com.sakuratv.anime.network.HttpClients
import okhttp3.Request
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder
import java.util.concurrent.Executors

/**
 * 端侧环回 HLS 流媒体代理服务器（127.0.0.1 随机端口）：
 * 1. 使用 Android 原生 OkHttp/BoringSSL 拉取远端 m3u8 / AES-128 enc.key / ts 分片，
 *    彻底解决 libmpv 内置 mbedTLS 对部分 CDN 握手失败 (-0x6600) 的问题；
 * 2. 自动重写 m3u8 内的相对路径与 #EXT-X-KEY URI 指向本机环回代理；
 * 3. 内置 HLS #EXT-X-DISCONTINUITY 插播广告切片清理。
 */
object LocalHlsProxy {
    private val pool = Executors.newCachedThreadPool()

    @Volatile
    private var serverSocket: ServerSocket? = null

    @Volatile
    private var port: Int = 0

    @Synchronized
    fun ensureStarted(): Int {
        if (serverSocket != null && port > 0) return port
        val ss = ServerSocket(0, 64, InetAddress.getByName("127.0.0.1"))
        serverSocket = ss
        port = ss.localPort
        Thread({
            while (!ss.isClosed) {
                try {
                    val client = ss.accept()
                    pool.execute { handleClient(client) }
                } catch (_: Exception) {
                    if (ss.isClosed) break
                }
            }
        }, "SakuraHlsProxy").apply { isDaemon = true }.start()
        return port
    }

    fun wrapUrl(remoteUrl: String): String {
        val p = ensureStarted()
        val encoded = URLEncoder.encode(remoteUrl, "UTF-8")
        return "http://127.0.0.1:$p/p?u=$encoded"
    }

    private fun handleClient(socket: Socket) {
        socket.use { s ->
            try {
                s.soTimeout = 20_000
                val reader = BufferedReader(InputStreamReader(s.getInputStream(), Charsets.ISO_8859_1))
                val requestLine = reader.readLine() ?: return
                val parts = requestLine.split(" ")
                if (parts.size < 2) return
                val method = parts[0]
                val pathAndQuery = parts[1]

                var rangeHeader: String? = null
                while (true) {
                    val line = reader.readLine() ?: break
                    if (line.isEmpty()) break
                    if (line.startsWith("Range:", ignoreCase = true)) {
                        rangeHeader = line.substringAfter(':').trim()
                    }
                }

                val targetEncoded = Regex("""[?&]u=([^&]+)""").find(pathAndQuery)?.groupValues?.get(1)
                val out = s.getOutputStream()
                if (targetEncoded.isNullOrBlank()) {
                    writeSimpleResponse(out, 400, "Bad Request")
                    return
                }
                val targetUrl = URLDecoder.decode(targetEncoded, "UTF-8")

                val reqBuilder = Request.Builder().url(targetUrl)
                if (method.equals("HEAD", ignoreCase = true)) reqBuilder.head()
                if (!rangeHeader.isNullOrBlank()) reqBuilder.header("Range", rangeHeader)

                HttpClients.mediaClient.newCall(reqBuilder.build()).execute().use { resp ->
                    val code = resp.code
                    val ct = resp.header("Content-Type") ?: "application/octet-stream"
                    if (code !in 200..299) {
                        writeSimpleResponse(out, code, "Upstream $code")
                        return
                    }

                    val isPlaylist = targetUrl.substringBefore('?').endsWith(".m3u8", ignoreCase = true) ||
                        ct.contains("mpegurl", ignoreCase = true)

                    if (isPlaylist && !method.equals("HEAD", ignoreCase = true)) {
                        val rawText = resp.body?.string().orEmpty()
                        val cleaned = if (rawText.contains("#EXT-X-DISCONTINUITY")) stripM3u8Ads(rawText) else rawText
                        val rewritten = rewritePlaylist(cleaned, targetUrl)
                        val bytes = rewritten.toByteArray(Charsets.UTF_8)
                        val headers = buildString {
                            append("HTTP/1.1 200 OK\r\n")
                            append("Content-Type: application/vnd.apple.mpegurl; charset=utf-8\r\n")
                            append("Content-Length: ${bytes.size}\r\n")
                            append("Connection: close\r\n\r\n")
                        }
                        out.write(headers.toByteArray(Charsets.ISO_8859_1))
                        out.write(bytes)
                        out.flush()
                    } else {
                        val contentLength = resp.body?.contentLength() ?: -1L
                        val contentRange = resp.header("Content-Range")
                        val statusText = if (code == 206) "Partial Content" else "OK"
                        val headers = buildString {
                            append("HTTP/1.1 $code $statusText\r\n")
                            append("Content-Type: $ct\r\n")
                            if (contentLength >= 0) append("Content-Length: $contentLength\r\n")
                            if (!contentRange.isNullOrBlank()) append("Content-Range: $contentRange\r\n")
                            append("Accept-Ranges: bytes\r\n")
                            append("Connection: close\r\n\r\n")
                        }
                        out.write(headers.toByteArray(Charsets.ISO_8859_1))
                        if (!method.equals("HEAD", ignoreCase = true)) {
                            resp.body?.byteStream()?.use { input ->
                                val buf = ByteArray(16 * 1024)
                                while (true) {
                                    val n = input.read(buf)
                                    if (n <= 0) break
                                    out.write(buf, 0, n)
                                }
                            }
                        }
                        out.flush()
                    }
                }
            } catch (_: Exception) {
                // 客户端主动断开或超时属于正常流控行为
            }
        }
    }

    private fun writeSimpleResponse(out: OutputStream, code: Int, msg: String) {
        val body = msg.toByteArray(Charsets.UTF_8)
        val hdr = "HTTP/1.1 $code $msg\r\nContent-Length: ${body.size}\r\nConnection: close\r\n\r\n"
        runCatching {
            out.write(hdr.toByteArray(Charsets.ISO_8859_1))
            out.write(body)
            out.flush()
        }
    }

    private fun resolveUrl(baseUrl: String, ref: String): String {
        return try {
            URI(baseUrl).resolve(ref).toString()
        } catch (_: Exception) {
            ref
        }
    }

    private fun rewritePlaylist(playlist: String, baseUrl: String): String {
        val sb = StringBuilder(playlist.length + 512)
        for (rawLine in playlist.lineSequence()) {
            val line = rawLine.trim()
            if (line.isEmpty()) continue
            if (line.startsWith("#")) {
                if (line.contains("URI=\"")) {
                    val replaced = Regex("""URI="([^"]+)"""").replace(line) { m ->
                        val abs = resolveUrl(baseUrl, m.groupValues[1])
                        """URI="${wrapUrl(abs)}""""
                    }
                    sb.append(replaced).append('\n')
                } else {
                    sb.append(line).append('\n')
                }
            } else {
                val abs = resolveUrl(baseUrl, line)
                sb.append(wrapUrl(abs)).append('\n')
            }
        }
        return sb.toString()
    }

    /** 剔除通过 #EXT-X-DISCONTINUITY 切入的异目录或孤立短块广告切片 */
    private fun stripM3u8Ads(text: String): String {
        val lines = text.lines()
        data class Seg(val n: String, val d: Double)
        data class Block(val from: Int, var to: Int, val segs: MutableList<Seg> = mutableListOf())

        val blocks = mutableListOf(Block(0, 0))
        var dur = 0.0
        for (i in lines.indices) {
            val l = lines[i].trim()
            when {
                l.startsWith("#EXT-X-DISCONTINUITY") && !l.startsWith("#EXT-X-DISCONTINUITY-SEQUENCE") -> {
                    blocks.last().to = i
                    blocks += Block(i, 0)
                }
                l.startsWith("#EXTINF:") -> {
                    dur = l.removePrefix("#EXTINF:").substringBefore(',').toDoubleOrNull() ?: 0.0
                }
                l.isNotEmpty() && !l.startsWith("#") -> {
                    blocks.last().segs += Seg(l, dur)
                    dur = 0.0
                }
            }
        }
        blocks.last().to = lines.size
        val allSegs = blocks.flatMap { it.segs }
        val total = allSegs.sumOf { it.d }
        if (blocks.size < 2 || total <= 0.0) return text

        fun dirOf(n: String): String {
            val p = n.substringBefore('?')
            val k = p.lastIndexOf('/')
            return if (k < 0) "" else p.substring(0, k)
        }

        val byDir = HashMap<String, Double>()
        for (s in allSegs) {
            val d = dirOf(s.n)
            byDir[d] = (byDir[d] ?: 0.0) + s.d
        }
        val mainDir = byDir.maxByOrNull { it.value }?.key.orEmpty()
        val blen = blocks.map { b -> b.segs.sumOf { it.d } }
        val longSum = blen.filter { it >= 120.0 }.sum()

        val adBlocks = HashSet<Int>()
        for (idx in 1 until blocks.size) {
            val b = blocks[idx]
            if (b.segs.isEmpty()) continue
            if (blen[idx] <= 90.0 && b.segs.all { dirOf(it.n) != mainDir }) {
                adBlocks += idx
            }
        }
        if (total >= 600.0 && longSum >= total * 0.8) {
            for (x in blocks.indices) {
                if (blocks[x].segs.isEmpty() || blen[x] < 120.0) continue
                val run = mutableListOf<Int>()
                var runSum = 0.0
                var okRun = true
                var y = x + 1
                while (y < blocks.size) {
                    if (blocks[y].segs.isEmpty()) { y++; continue }
                    if (blen[y] >= 120.0) break
                    if (blen[y] > 30.0 || blocks[y].segs.size > 8) { okRun = false; break }
                    run += y
                    runSum += blen[y]
                    y++
                }
                if (okRun && run.isNotEmpty() && y < blocks.size && runSum in 10.0..60.0) {
                    adBlocks.addAll(run)
                }
            }
        }

        if (adBlocks.isEmpty()) return text
        val removed = adBlocks.sumOf { blen[it] }
        if (removed > total * 0.2) return text

        val out = StringBuilder(text.length)
        for (idx in blocks.indices) {
            if (idx in adBlocks) continue
            val b = blocks[idx]
            for (i in b.from until b.to) {
                out.append(lines[i]).append('\n')
            }
        }
        return out.toString()
    }
}
