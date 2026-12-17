package page.puzzak.speech

import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

/**
 * Pure JVM-safe speech utility helpers shared by [SpeechCoreManager],
 * [TinyAsrRecognitionService], and JVM unit tests.
 */
object SpeechCoreHelpers {

    private const val FLUTTER_DOUBLE_PREFIX = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBEb3VibGUu"

    const val MIN_MODEL_BYTES = 1_000_000L
    const val TINY_ASR_EN_MODEL = "ggml-tiny.en-q5_1.bin"
    const val TINY_ASR_MULTI_MODEL = "ggml-tiny-q5_1.bin"

    /**
     * Recursively converts Kotlin/Java maps, iterables, and arrays into
     * [JSONObject] and [JSONArray] instances so nested structures serialize
     * cleanly instead of calling `toString()`.
     */
    fun toJsonValue(value: Any?): Any {
        return when (value) {
            null -> JSONObject.NULL
            is JSONObject, is JSONArray -> value
            is Map<*, *> -> {
                val obj = JSONObject()
                for ((k, v) in value) {
                    if (k != null) {
                        obj.put(k.toString(), toJsonValue(v))
                    }
                }
                obj
            }
            is Iterable<*> -> {
                val arr = JSONArray()
                for (item in value) {
                    arr.put(toJsonValue(item))
                }
                arr
            }
            is Array<*> -> {
                val arr = JSONArray()
                for (item in value) {
                    arr.put(toJsonValue(item))
                }
                arr
            }
            is Boolean, is Int, is Long, is Short, is Byte, is String -> value
            is Double -> if (value.isFinite()) value else JSONObject.NULL
            is Float -> if (value.isFinite()) value.toDouble() else JSONObject.NULL
            else -> value.toString()
        }
    }

    /**
     * Checks whether [filesMap] (filename -> size in bytes) contains a valid
     * (>= [MIN_MODEL_BYTES]) TinyASR model matching [locale].
     * English locales match `ggml-tiny.en-q5_1.bin` or `ggml-tiny-q5_1.bin`;
     * all other locales require `ggml-tiny-q5_1.bin`.
     */
    fun hasMatchingTinyAsrFile(locale: Locale, filesMap: Map<String, Long>): Boolean {
        if (filesMap.isEmpty()) return false
        val lang = locale.language.lowercase(Locale.ROOT)
        val hasMulti = (filesMap[TINY_ASR_MULTI_MODEL] ?: 0L) >= MIN_MODEL_BYTES
        if (lang == "en") {
            val hasEn = (filesMap[TINY_ASR_EN_MODEL] ?: 0L) >= MIN_MODEL_BYTES
            return hasEn || hasMulti
        }
        return hasMulti
    }

    fun parseDoublePref(raw: Any?, fallback: Double): Double {
        return when (raw) {
            is Number -> raw.toDouble()
            is String -> {
                val cleaned = if (raw.startsWith(FLUTTER_DOUBLE_PREFIX)) {
                    raw.removePrefix(FLUTTER_DOUBLE_PREFIX)
                } else {
                    raw
                }
                cleaned.toDoubleOrNull() ?: fallback
            }
            else -> fallback
        }
    }

    fun isLocaleInstalledOffline(locale: String, offlineTags: Set<String>): Boolean {
        if (offlineTags.isEmpty()) return false
        val target = if (locale.isEmpty() || locale.equals("auto", ignoreCase = true)) {
            Locale.getDefault().toLanguageTag()
        } else {
            locale
        }
        val targetLang = Locale.forLanguageTag(target).language.lowercase(Locale.ROOT)
        return offlineTags.any { tag ->
            tag.equals(target, ignoreCase = true) ||
                (targetLang.isNotEmpty() &&
                    Locale.forLanguageTag(tag).language.lowercase(Locale.ROOT) == targetLang)
        }
    }

    fun capitalizeFirst(value: String, locale: Locale): String {
        val trimmed = value.trim()
        if (trimmed.isEmpty()) return trimmed
        return trimmed.replaceFirstChar { ch ->
            if (ch.isLowerCase()) ch.titlecase(locale) else ch.toString()
        }
    }

    fun formatLocaleDisplayName(locale: Locale): String {
        val englishLang = capitalizeFirst(
            locale.getDisplayLanguage(Locale.ENGLISH),
            Locale.ENGLISH,
        )
        val nativeLang = capitalizeFirst(
            locale.getDisplayLanguage(locale),
            locale,
        )
        return when {
            englishLang.isNotEmpty() &&
                nativeLang.isNotEmpty() &&
                !englishLang.equals(nativeLang, ignoreCase = true) ->
                "$englishLang — $nativeLang"
            englishLang.isNotEmpty() -> englishLang
            nativeLang.isNotEmpty() -> nativeLang
            else -> locale.toLanguageTag()
        }
    }

    fun resolveTtsLocaleTag(
        localeOverride: String?,
        savedTtsLocale: String,
        systemDefaultTag: String,
    ): String {
        val raw = localeOverride?.trim().takeIf { !it.isNullOrEmpty() } ?: savedTtsLocale
        if (raw.isNotEmpty() && !raw.equals("auto", ignoreCase = true)) {
            return raw
        }
        return systemDefaultTag.takeIf { it.isNotEmpty() && it != "und" } ?: "en-US"
    }

    fun resolveEffectiveVoiceName(
        voiceNameOverride: String?,
        savedVoiceName: String,
        localeOverride: String?,
        savedTtsLocale: String,
        resolvedLocaleTag: String,
    ): String {
        if (!voiceNameOverride.isNullOrBlank()) {
            return voiceNameOverride.trim()
        }
        if (savedVoiceName.isEmpty()) return ""
        if (localeOverride.isNullOrBlank() || localeOverride.equals("auto", ignoreCase = true)) {
            return savedVoiceName
        }
        val reqLang = Locale.forLanguageTag(resolvedLocaleTag).language.lowercase(Locale.ROOT)
        val savedLang = Locale.forLanguageTag(
            savedTtsLocale.takeIf { it.isNotEmpty() && it != "auto" } ?: resolvedLocaleTag,
        ).language.lowercase(Locale.ROOT)
        return if (reqLang == savedLang) savedVoiceName else ""
    }
}
