package com.sakuratv.anime.network

import android.util.Base64

/**
 * 每日动态脚本 window.__iyk 的纯 Kotlin 原生解析执行器。
 * 不硬编码每日魔数，每次进入播放页自动提取当日算子序列、种子、模数和位移，
 * 过滤蜜罐假源（ok）并解密 /openapi/playline/{id} 返回的 data.enc 密文直链（dec）。
 */
class IykRuntime private constructor(
    val d: Int,
    private val seed: Long,
    private val mixOps: List<MixOp>,
    private val okShift: Int,
    private val okMod: Long,
    private val okRem: Long,
    private val decShift: Int,
) {
    private sealed class MixOp {
        data object XorQ : MixOp()
        data object AddQ : MixOp()
        data class XorUshr(val n: Int) : MixOp()
        data class XorShl(val n: Int) : MixOp()
        data class RotL(val a: Int, val b: Int) : MixOp()
        data class RotR(val a: Int, val b: Int) : MixOp()
        data class IMul(val k: Long) : MixOp()
        data class AddK(val k: Long) : MixOp()
        data class XorK(val k: Long) : MixOp()
    }

    private fun mix(vIn: Long, qIn: Long): Long {
        var v = vIn and 0xFFFFFFFFL
        val q = qIn and 0xFFFFFFFFL
        for (op in mixOps) {
            v = when (op) {
                MixOp.XorQ -> (v xor q) and 0xFFFFFFFFL
                MixOp.AddQ -> (v + q) and 0xFFFFFFFFL
                is MixOp.XorUshr -> (v xor (v ushr op.n)) and 0xFFFFFFFFL
                is MixOp.XorShl -> (v xor ((v shl op.n) and 0xFFFFFFFFL)) and 0xFFFFFFFFL
                is MixOp.RotL -> (((v shl op.a) and 0xFFFFFFFFL) or (v ushr op.b)) and 0xFFFFFFFFL
                is MixOp.RotR -> ((v ushr op.a) or ((v shl op.b) and 0xFFFFFFFFL)) and 0xFFFFFFFFL
                is MixOp.IMul -> (v * op.k) and 0xFFFFFFFFL
                is MixOp.AddK -> (v + op.k) and 0xFFFFFFFFL
                is MixOp.XorK -> (v xor op.k) and 0xFFFFFFFFL
            }
        }
        return v
    }

    private fun hash(text: String): Long {
        var v = seed
        for (ch in text) {
            v = mix(v, (ch.code and 0xFF).toLong())
        }
        return v
    }

    fun ok(s: String): Boolean {
        val h = hash(s) ushr okShift
        return (h % okMod) == okRem
    }

    fun dec(enc: String, s: String, sid: Int): String {
        val raw = Base64.decode(enc, Base64.DEFAULT)
        var v = hash("$s$sid")
        val out = ByteArray(raw.size)
        for (i in raw.indices) {
            v = mix(v, (i and 0xFF).toLong())
            val keyByte = ((v ushr decShift) and 0xFFL).toInt()
            out[i] = ((raw[i].toInt() and 0xFF) xor keyByte).toByte()
        }
        return String(out, Charsets.UTF_8)
    }

    companion object {
        private val scriptTagRegex = Regex("""<script[^>]*>(.*?)</script>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))

        fun fromHtml(html: String): IykRuntime? {
            for (m in scriptTagRegex.findAll(html)) {
                val body = m.groupValues[1].trim()
                if (body.contains(".__iyk=") || body.contains(".__iyk =")) {
                    return fromScript(body)
                }
            }
            return null
        }

        fun fromScript(script: String): IykRuntime? {
            val dVal = Regex("""\bd\s*:\s*(\d+)""").find(script)?.groupValues?.get(1)?.toIntOrNull() ?: 0

            val mMix = Regex("""function\s+([a-zA-Z0-9_$]+)\s*\(\s*([a-zA-Z0-9_$]+)\s*,\s*([a-zA-Z0-9_$]+)\s*\)\s*\{([^}]+)\}""")
                .find(script) ?: return null
            val mHash = Regex("""function\s+([a-zA-Z0-9_$]+)\s*\(\s*([a-zA-Z0-9_$]+)\s*\)\s*\{([^}]+)\}""")
                .find(script) ?: return null
            val mOk = Regex("""ok\s*:\s*function\s*\([^)]*\)\s*\{return\s+([^}]+)\}""")
                .find(script) ?: return null
            val mDec = Regex("""dec\s*:\s*function\s*\([^)]*\)\s*\{([^}]+)\}""")
                .find(script) ?: return null

            val vVar = Regex.escape(mMix.groupValues[2])
            val qVar = Regex.escape(mMix.groupValues[3])
            val mixBody = mMix.groupValues[4]

            val ops = mutableListOf<MixOp>()
            val stmts = mixBody.split(';').map { it.trim() }.filter { it.isNotEmpty() && !it.startsWith("return") }

            val rXorQ = Regex("""$vVar=\($vVar\^$qVar\)>>>0""")
            val rAddQ = Regex("""$vVar=\($vVar\+$qVar\)>>>0""")
            val rXorUshr = Regex("""$vVar=\($vVar\^\($vVar>>>(\d+)\)\)>>>0""")
            val rXorShl = Regex("""$vVar=\($vVar\^\($vVar<<(\d+)\)\)>>>0""")
            val rRotL = Regex("""$vVar=\(\($vVar<<(\d+)\)\|\($vVar>>>(\d+)\)\)>>>0""")
            val rRotR = Regex("""$vVar=\(\($vVar>>>(\d+)\)\|\($vVar<<(\d+)\)\)>>>0""")
            val rImul = Regex("""$vVar=Math\.imul\($vVar,(-?\d+)\)>>>0""")
            val rAddK = Regex("""$vVar=\($vVar\+(-?\d+)\)>>>0""")
            val rXorK = Regex("""$vVar=\($vVar\^(-?\d+)\)>>>0""")

            for (st in stmts) {
                when {
                    rXorQ.matches(st) -> ops += MixOp.XorQ
                    rAddQ.matches(st) -> ops += MixOp.AddQ
                    rXorUshr.matches(st) -> ops += MixOp.XorUshr(rXorUshr.find(st)!!.groupValues[1].toInt())
                    rXorShl.matches(st) -> ops += MixOp.XorShl(rXorShl.find(st)!!.groupValues[1].toInt())
                    rRotL.matches(st) -> {
                        val g = rRotL.find(st)!!.groupValues
                        ops += MixOp.RotL(g[1].toInt(), g[2].toInt())
                    }
                    rRotR.matches(st) -> {
                        val g = rRotR.find(st)!!.groupValues
                        ops += MixOp.RotR(g[1].toInt(), g[2].toInt())
                    }
                    rImul.matches(st) -> ops += MixOp.IMul(rImul.find(st)!!.groupValues[1].toLong() and 0xFFFFFFFFL)
                    rAddK.matches(st) -> ops += MixOp.AddK(rAddK.find(st)!!.groupValues[1].toLong() and 0xFFFFFFFFL)
                    rXorK.matches(st) -> ops += MixOp.XorK(rXorK.find(st)!!.groupValues[1].toLong() and 0xFFFFFFFFL)
                    else -> return null
                }
            }

            val seed = Regex("""var\s+[a-zA-Z0-9_$]+\s*=\s*(\d+)""")
                .find(mHash.groupValues[3])?.groupValues?.get(1)?.toLongOrNull()?.and(0xFFFFFFFFL) ?: return null

            val okMatch = Regex("""(?:>>>(\d+)\)?)?\s*%\s*(\d+)\s*===\s*(\d+)""")
                .find(mOk.groupValues[1].trim()) ?: return null
            val okShift = okMatch.groupValues[1].toIntOrNull() ?: 0
            val okMod = okMatch.groupValues[2].toLong()
            val okRem = okMatch.groupValues[3].toLong()

            val decBody = mDec.groupValues[1]
            val decShift = Regex("""\^\(\([a-zA-Z0-9_$]+>>>(\d+)\)&255\)""")
                .find(decBody)?.groupValues?.get(1)?.toIntOrNull() ?: 0

            return IykRuntime(dVal, seed, ops, okShift, okMod, okRem, decShift)
        }
    }
}
