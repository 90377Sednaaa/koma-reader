package eu.kanade.tachiyomi

object AppInfo {
    fun getVersionName(): String = "2.0.6"
    fun getVersionCode(): Int = 99
    fun getSupportedImageMimeTypes(): List<String> = listOf(
        "image/jpeg",
        "image/png",
        "image/gif",
        "image/webp",
        "image/avif",
        "image/heif",
        "image/jxl",
    )
}
