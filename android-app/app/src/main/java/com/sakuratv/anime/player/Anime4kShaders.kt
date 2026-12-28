package com.sakuratv.anime.player

import android.content.Context
import java.io.File

enum class Anime4kMode(val label: String, val desc: String, val shaders: List<String>) {
    OFF(
        label = "关闭",
        desc = "原始画质输出",
        shaders = emptyList(),
    ),
    FAST_A(
        label = "轻量超分",
        desc = "Anime4K Mode A (Fast) · 推荐流畅清晰",
        shaders = listOf(
            "Anime4K_Clamp_Highlights.glsl",
            "Anime4K_Restore_CNN_S.glsl",
            "Anime4K_Upscale_CNN_x2_S.glsl",
        ),
    ),
    HQ_A(
        label = "高清重建",
        desc = "Anime4K Mode A (HQ) · 极致线条锐度",
        shaders = listOf(
            "Anime4K_Clamp_Highlights.glsl",
            "Anime4K_Restore_CNN_M.glsl",
            "Anime4K_Upscale_CNN_x2_M.glsl",
        ),
    ),
    SOFT_B(
        label = "柔和去噪",
        desc = "Anime4K Mode B (Soft) · 适合老番降噪",
        shaders = listOf(
            "Anime4K_Clamp_Highlights.glsl",
            "Anime4K_Restore_CNN_Soft_M.glsl",
            "Anime4K_Upscale_CNN_x2_S.glsl",
        ),
    ),
}

enum class InterpolationMode(val label: String, val tscale: String, val desc: String) {
    OVERSAMPLE("丝滑无伪影", "oversample", "消除 24fps 抖动，二次元零重影"),
    MITCHELL("柔和插帧", "mitchell", "平滑时间轴混合，观感柔和"),
    CATMULL_ROM("锐利插帧", "catmull_rom", "高清晰度帧间插值，动效更顺"),
}

enum class PlayerEngineType(val label: String, val desc: String) {
    MPV("MPV GPU 增强内核", "支持实时 60 帧插帧与 Anime4K 超分着色器"),
    EXO("ExoPlayer 轻量内核", "原生 Media3 极速省电解码（不含着色器）"),
}

object Anime4kShaders {
    @Volatile
    private var preparedDir: File? = null

    fun ensureExtracted(context: Context): File {
        preparedDir?.let { if (it.exists()) return it }
        val outDir = File(context.filesDir, "anime4k_shaders").apply { mkdirs() }
        val assetsList = context.assets.list("shaders").orEmpty()
        for (name in assetsList) {
            val target = File(outDir, name)
            if (!target.exists() || target.length() == 0L) {
                context.assets.open("shaders/$name").use { input ->
                    target.outputStream().use { output -> input.copyTo(output) }
                }
            }
        }
        preparedDir = outDir
        return outDir
    }

    fun buildGlslShaderChain(context: Context, mode: Anime4kMode): String {
        if (mode == Anime4kMode.OFF || mode.shaders.isEmpty()) return ""
        val dir = ensureExtracted(context)
        return mode.shaders
            .map { File(dir, it) }
            .filter { it.exists() }
            .joinToString(":") { it.absolutePath }
    }
}
