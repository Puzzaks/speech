package page.puzzak.speech

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

class SpeechCoreManagerTest {

    @Test
    fun parseDoublePref_handlesFlutterEncodedDoublesAndNumbers() {
        val encoded = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBEb3VibGUu1.35"
        assertEquals(1.35, SpeechCoreHelpers.parseDoublePref(encoded, 1.0), 0.0001)
        assertEquals(0.85, SpeechCoreHelpers.parseDoublePref(0.85f, 1.0), 0.0001)
        assertEquals(1.0, SpeechCoreHelpers.parseDoublePref("invalid", 1.0), 0.0001)
        assertEquals(1.2, SpeechCoreHelpers.parseDoublePref(null, 1.2), 0.0001)
    }

    @Test
    fun isLocaleInstalledOffline_matchesExactAndLanguageCode() {
        val offline = setOf("en-US", "fr-FR")
        assertTrue(SpeechCoreHelpers.isLocaleInstalledOffline("en-US", offline))
        assertTrue(SpeechCoreHelpers.isLocaleInstalledOffline("en-GB", offline))
        assertTrue(SpeechCoreHelpers.isLocaleInstalledOffline("fr-CA", offline))
        assertFalse(SpeechCoreHelpers.isLocaleInstalledOffline("uk-UA", offline))
        assertFalse(SpeechCoreHelpers.isLocaleInstalledOffline("en-US", emptySet()))
    }

    @Test
    fun resolveTtsLocaleTag_and_voicePreservationWorkHeadlessly() {
        assertEquals(
            "fr-FR",
            SpeechCoreHelpers.resolveTtsLocaleTag(
                localeOverride = null,
                savedTtsLocale = "fr-FR",
                systemDefaultTag = "en-US",
            ),
        )
        assertEquals(
            "en-US",
            SpeechCoreHelpers.resolveTtsLocaleTag(
                localeOverride = null,
                savedTtsLocale = "auto",
                systemDefaultTag = "en-US",
            ),
        )
        // Same-language sample keeps saved voice
        assertEquals(
            "en-us-x-tpf-local",
            SpeechCoreHelpers.resolveEffectiveVoiceName(
                voiceNameOverride = null,
                savedVoiceName = "en-us-x-tpf-local",
                localeOverride = "en-GB",
                savedTtsLocale = "en-US",
                resolvedLocaleTag = "en-GB",
            ),
        )
        // Cross-language call drops mismatched saved voice
        assertEquals(
            "",
            SpeechCoreHelpers.resolveEffectiveVoiceName(
                voiceNameOverride = null,
                savedVoiceName = "en-us-x-tpf-local",
                localeOverride = "uk-UA",
                savedTtsLocale = "en-US",
                resolvedLocaleTag = "uk-UA",
            ),
        )
    }

    @Test
    fun formatLocaleDisplayName_avoidsNestedParentheses() {
        val hu = SpeechCoreHelpers.formatLocaleDisplayName(Locale.forLanguageTag("hu-HU"))
        assertFalse(hu.contains("("))
        assertTrue(hu.contains("Hungarian"))
    }

    @Test
    fun hasMatchingTinyAsrFile_enforcesMinBytesAndLocaleRules() {
        val en = Locale.forLanguageTag("en-US")
        val enGb = Locale.forLanguageTag("en-GB")
        val uk = Locale.forLanguageTag("uk-UA")

        // Empty map
        assertFalse(SpeechCoreHelpers.hasMatchingTinyAsrFile(en, emptyMap()))

        // Undersized / corrupt file rejected (< 1_000_000 bytes)
        val tooSmall = mapOf(
            SpeechCoreHelpers.TINY_ASR_EN_MODEL to 999_999L,
            SpeechCoreHelpers.TINY_ASR_MULTI_MODEL to 512L,
        )
        assertFalse(SpeechCoreHelpers.hasMatchingTinyAsrFile(en, tooSmall))
        assertFalse(SpeechCoreHelpers.hasMatchingTinyAsrFile(uk, tooSmall))

        // English-only model matches en* but not uk-UA
        val enOnly = mapOf(SpeechCoreHelpers.TINY_ASR_EN_MODEL to 32_000_000L)
        assertTrue(SpeechCoreHelpers.hasMatchingTinyAsrFile(en, enOnly))
        assertTrue(SpeechCoreHelpers.hasMatchingTinyAsrFile(enGb, enOnly))
        assertFalse(SpeechCoreHelpers.hasMatchingTinyAsrFile(uk, enOnly))

        // Multilingual model matches both en* and non-English locales
        val multiOnly = mapOf(SpeechCoreHelpers.TINY_ASR_MULTI_MODEL to 32_000_000L)
        assertTrue(SpeechCoreHelpers.hasMatchingTinyAsrFile(en, multiOnly))
        assertTrue(SpeechCoreHelpers.hasMatchingTinyAsrFile(uk, multiOnly))
    }

    @Test
    fun toJsonValue_serializesNestedMapsListsAndArrays() {
        val payload = mapOf(
            "sttLanguages" to listOf(
                mapOf("tag" to "en-US", "hasTinyAsrPack" to true),
                mapOf("tag" to "uk-UA", "hasTinyAsrPack" to false),
            ),
            "tags" to arrayOf("offline", "local"),
            "meta" to mapOf("count" to 2, "note" to null),
        )

        val converted = SpeechCoreHelpers.toJsonValue(payload)
        assertTrue(converted is JSONObject)
        val root = converted as JSONObject

        val sttLanguages = root.getJSONArray("sttLanguages")
        assertEquals(2, sttLanguages.length())
        val firstLang = sttLanguages.getJSONObject(0)
        assertEquals("en-US", firstLang.getString("tag"))
        assertTrue(firstLang.getBoolean("hasTinyAsrPack"))

        val tags = root.getJSONArray("tags")
        assertTrue(tags is JSONArray)
        assertEquals(2, tags.length())
        assertEquals("offline", tags.getString(0))

        val meta = root.getJSONObject("meta")
        assertEquals(2, meta.getInt("count"))
        assertTrue(meta.isNull("note"))
    }
}
