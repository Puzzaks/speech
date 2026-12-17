package page.puzzak.speech

import android.Manifest
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.provider.Settings
import android.speech.RecognitionService
import android.speech.RecognitionSupport
import android.speech.RecognitionSupportCallback
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import androidx.core.content.ContextCompat
import com.puzzak.m3x_mesh.M3xMeshContentProvider
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Locale
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Process-wide singleton managing Android TTS, STT capability inspection,
 * FlutterSharedPreferences resolution, and headless M3x Mesh tool execution
 * without requiring an active Flutter Activity.
 */
object SpeechCoreManager {

    private const val PAIOS_PACKAGE = "page.puzzak.paios"
    private const val FLUTTER_PREFS_NAME = "FlutterSharedPreferences"
    private const val FLUTTER_DOUBLE_PREFIX = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBEb3VibGUu"
    private const val TTS_COLD_BOOT_TIMEOUT_MS = 2500L

    interface TtsEventListener {
        fun onTtsEvent(payload: Map<String, Any?>)
    }

    data class PersistedSpeechSettings(
        val sttLocale: String = "auto",
        val ttsLocale: String = "auto",
        val ttsVoiceName: String = "",
        val fallbackToEnglish: Boolean = true,
        val vadSensitivity: String = "balanced",
        val ttsRate: Double = 1.0,
        val ttsPitch: Double = 1.0,
    )

    internal data class ParsedMeshRpcRequest(
        val id: String,
        val toolName: String,
        val args: JSONObject,
    )

    internal data class SttDiscoveryResult(
        val supportedTags: Set<String>,
        val installedOfflineTags: Set<String>,
        val preferredTag: String?,
    )

    @Volatile
    private var appContext: Context? = null

    private val mainHandler: Handler by lazy { Handler(Looper.getMainLooper()) }
    private val ioExecutor by lazy { Executors.newCachedThreadPool() }
    private val ttsListeners = CopyOnWriteArrayList<TtsEventListener>()
    private val ttsLock = Any()

    @Volatile
    private var tts: TextToSpeech? = null

    @Volatile
    var ttsReady: Boolean = false
        private set

    @Volatile
    var ttsInitFailed: Boolean = false
        private set

    @Volatile
    private var ttsInitLatch: CountDownLatch? = null

    @Volatile
    var cachedInstalledOfflineTags: Set<String> = emptySet()
        private set

    fun init(context: Context) {
        val appCtx = context.applicationContext ?: context
        if (appContext == null) {
            appContext = appCtx
        }
        registerHeadlessMeshHandler(appCtx)
        ensureTtsInitializedAsync(appCtx)
    }

    fun registerHeadlessMeshHandler(context: Context) {
        val appCtx = context.applicationContext ?: context
        if (appContext == null) {
            appContext = appCtx
        }
        M3xMeshContentProvider.headlessHandler = { caller, payload, callback ->
            handleHeadlessMeshCall(appCtx, caller, payload, callback)
        }
    }

    fun addTtsEventListener(listener: TtsEventListener) {
        ttsListeners.addIfAbsent(listener)
    }

    fun removeTtsEventListener(listener: TtsEventListener) {
        ttsListeners.remove(listener)
    }

    private fun emitTtsEvent(payload: Map<String, Any?>) {
        mainHandler.post {
            for (listener in ttsListeners) {
                runCatching { listener.onTtsEvent(payload) }
            }
        }
    }

    private fun ensureTtsInitializedAsync(context: Context): CountDownLatch {
        synchronized(ttsLock) {
            if (ttsReady && tts != null) {
                return CountDownLatch(0)
            }
            val existingLatch = ttsInitLatch
            if (existingLatch != null && existingLatch.count > 0 && tts != null) {
                return existingLatch
            }
            val newLatch = CountDownLatch(1)
            ttsInitLatch = newLatch
            ttsInitFailed = false
            val appCtx = context.applicationContext ?: context

            mainHandler.post {
                try {
                    runCatching { tts?.shutdown() }
                    tts = TextToSpeech(appCtx) { status ->
                        if (status == TextToSpeech.SUCCESS) {
                            ttsReady = true
                            ttsInitFailed = false
                            tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                                override fun onStart(utteranceId: String?) {
                                    emitTtsEvent(
                                        mapOf(
                                            "type" to "tts_start",
                                            "utteranceId" to (utteranceId ?: ""),
                                        ),
                                    )
                                }

                                override fun onDone(utteranceId: String?) {
                                    emitTtsEvent(
                                        mapOf(
                                            "type" to "tts_done",
                                            "utteranceId" to (utteranceId ?: ""),
                                        ),
                                    )
                                }

                                @Deprecated("Deprecated in Java")
                                override fun onError(utteranceId: String?) {
                                    emitTtsEvent(
                                        mapOf(
                                            "type" to "tts_error",
                                            "utteranceId" to (utteranceId ?: ""),
                                            "message" to "TextToSpeech playback failed",
                                        ),
                                    )
                                }

                                override fun onError(utteranceId: String?, errorCode: Int) {
                                    emitTtsEvent(
                                        mapOf(
                                            "type" to "tts_error",
                                            "utteranceId" to (utteranceId ?: ""),
                                            "code" to errorCode,
                                            "message" to "TextToSpeech error ($errorCode)",
                                        ),
                                    )
                                }
                            })
                        } else {
                            ttsReady = false
                            ttsInitFailed = true
                        }
                        newLatch.countDown()
                    }
                } catch (_: Exception) {
                    ttsReady = false
                    ttsInitFailed = true
                    newLatch.countDown()
                }
            }
            return newLatch
        }
    }

    /**
     * Ensures TTS is ready, awaiting cold-boot initialization up to [timeoutMs]
     * when invoked from a background thread (e.g. headless ContentProvider IPC).
     */
    fun ensureTtsReadyBlocking(context: Context, timeoutMs: Long = TTS_COLD_BOOT_TIMEOUT_MS): Boolean {
        if (ttsReady && tts != null) return true
        val latch = ensureTtsInitializedAsync(context)
        if (Looper.myLooper() == Looper.getMainLooper()) {
            return ttsReady && tts != null
        }
        try {
            latch.await(timeoutMs, TimeUnit.MILLISECONDS)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
        }
        return ttsReady && tts != null
    }

    internal fun parseDoublePref(raw: Any?, fallback: Double): Double =
        SpeechCoreHelpers.parseDoublePref(raw, fallback)

    fun readSettings(context: Context): PersistedSpeechSettings {
        val prefs = context.getSharedPreferences(FLUTTER_PREFS_NAME, Context.MODE_PRIVATE)
        val all = prefs.all

        fun readString(vararg keys: String, default: String): String {
            for (k in keys) {
                val v = all[k]?.toString()?.trim()
                if (!v.isNullOrEmpty()) return v
            }
            return default
        }

        fun readBool(vararg keys: String, default: Boolean): Boolean {
            for (k in keys) {
                val v = all[k]
                if (v is Boolean) return v
                if (v is String) {
                    if (v.equals("true", ignoreCase = true)) return true
                    if (v.equals("false", ignoreCase = true)) return false
                }
            }
            return default
        }

        fun readDouble(vararg keys: String, default: Double): Double {
            for (k in keys) {
                if (all.containsKey(k)) {
                    return parseDoublePref(all[k], default)
                }
            }
            return default
        }

        return PersistedSpeechSettings(
            sttLocale = readString(
                "flutter.speech_stt_locale",
                "flutter.selected_stt_locale",
                default = "auto",
            ),
            ttsLocale = readString(
                "flutter.speech_tts_locale",
                "flutter.selected_tts_locale",
                default = "auto",
            ),
            ttsVoiceName = readString(
                "flutter.speech_tts_voice",
                "flutter.selected_tts_voice_name",
                default = "",
            ),
            fallbackToEnglish = readBool(
                "flutter.speech_fallback_en",
                "flutter.fallback_to_english",
                default = true,
            ),
            vadSensitivity = readString(
                "flutter.speech_vad_sensitivity",
                default = "balanced",
            ),
            ttsRate = readDouble(
                "flutter.speech_tts_rate",
                "flutter.tts_rate",
                default = 1.0,
            ).coerceIn(0.25, 3.0),
            ttsPitch = readDouble(
                "flutter.speech_tts_pitch",
                "flutter.tts_pitch",
                default = 1.0,
            ).coerceIn(0.5, 2.0),
        )
    }

    fun getVadSensitivity(context: Context? = null): String {
        val ctx = context?.applicationContext ?: context ?: appContext ?: return "balanced"
        val prefs = ctx.getSharedPreferences(FLUTTER_PREFS_NAME, Context.MODE_PRIVATE)
        val raw = prefs.getString("flutter.speech_vad_sensitivity", null)?.trim()
            ?: prefs.getString("speech_vad_sensitivity", null)?.trim()
        return if (!raw.isNullOrEmpty()) raw else "balanced"
    }

    /**
     * Resolves an external system [RecognitionService] component, excluding
     * this app and sibling `page.puzzak.*` packages to prevent self-recursion.
     * Prefers Google Speech Services / Google Search and deprioritizes
     * `com.google.android.as`.
     */
    fun resolveSystemRecognitionService(context: Context): ComponentName? {
        val appCtx = context.applicationContext ?: context
        val pm = appCtx.packageManager
        val queryIntent = Intent(RecognitionService.SERVICE_INTERFACE)
        val services = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.queryIntentServices(queryIntent, PackageManager.ResolveInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                pm.queryIntentServices(queryIntent, 0)
            }
        } catch (_: Exception) {
            emptyList()
        }
        val excluded = setOf(appCtx.packageName, PAIOS_PACKAGE, "page.puzzak.geminilocal")
        val preferred = listOf(
            "com.google.android.tts",
            "com.google.android.googlequicksearchbox",
        )
        val candidates = services
            .mapNotNull { it.serviceInfo }
            .filter {
                it.packageName.isNotEmpty() &&
                    it.packageName !in excluded &&
                    !it.packageName.startsWith("page.puzzak.")
            }
        for (pkg in preferred) {
            val match = candidates.firstOrNull { it.packageName == pkg }
            if (match != null) return ComponentName(match.packageName, match.name)
        }
        val firstNonAs = candidates.firstOrNull { it.packageName != "com.google.android.as" }
        val chosen = firstNonAs ?: candidates.firstOrNull() ?: return null
        return ComponentName(chosen.packageName, chosen.name)
    }

    /**
     * Returns true if the system default `voice_recognition_service` points
     * to this app or any `page.puzzak.*` package.
     */
    fun isDefaultRecognizerSelf(context: Context): Boolean {
        val appCtx = context.applicationContext ?: context
        return try {
            val current = Settings.Secure.getString(
                appCtx.contentResolver,
                "voice_recognition_service",
            ) ?: return false
            current.contains(appCtx.packageName) || current.contains("page.puzzak.")
        } catch (_: Exception) {
            false
        }
    }

    fun ensureTinyAsrDir(context: Context): File {
        val dir = File(context.filesDir, "models/tinyasr")
        if (!dir.exists()) {
            dir.mkdirs()
        }
        return dir
    }

    fun isPaiosInstalled(context: Context): Boolean {
        return try {
            val pm = context.packageManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageInfo(PAIOS_PACKAGE, PackageManager.PackageInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(PAIOS_PACKAGE, 0)
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    fun formatLocaleDisplayName(locale: Locale): String =
        SpeechCoreHelpers.formatLocaleDisplayName(locale)

    fun isLocaleInstalledOffline(
        locale: String,
        offlineTags: Set<String> = cachedInstalledOfflineTags,
    ): Boolean = SpeechCoreHelpers.isLocaleInstalledOffline(locale, offlineTags)

    /**
     * Checks whether [locale] has an installed offline Android recognition pack,
     * refreshing cached offline tags via [querySystemSttLanguages] if empty.
     */
    fun isLocaleInstalledOfflineSync(context: Context, locale: String): Boolean {
        if (cachedInstalledOfflineTags.isEmpty()) {
            val discovery = querySystemSttLanguages(context)
            cachedInstalledOfflineTags = discovery.installedOfflineTags.toSet()
        }
        return isLocaleInstalledOffline(locale, cachedInstalledOfflineTags)
    }

    private fun queryLanguageDetailsBroadcast(
        context: Context,
        intent: Intent,
        receiverHandler: Handler,
        supported: MutableSet<String>,
        onPreferred: (String) -> Unit,
        timeoutMs: Long,
    ) {
        try {
            val latch = CountDownLatch(1)
            context.sendOrderedBroadcast(
                intent,
                null,
                object : BroadcastReceiver() {
                    override fun onReceive(ctx: Context?, resultIntent: Intent?) {
                        try {
                            val extras = getResultExtras(true)
                            val list = extras?.getStringArrayList(
                                RecognizerIntent.EXTRA_SUPPORTED_LANGUAGES,
                            )
                            if (list != null) {
                                for (raw in list) {
                                    val clean = raw.trim()
                                    if (clean.isNotEmpty()) {
                                        supported.add(clean)
                                    }
                                }
                            }
                            val pref = extras
                                ?.getString(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE)
                                ?.trim()
                            if (!pref.isNullOrEmpty()) {
                                onPreferred(pref)
                                supported.add(pref)
                            }
                        } finally {
                            latch.countDown()
                        }
                    }
                },
                receiverHandler,
                Activity.RESULT_OK,
                null,
                null,
            )
            latch.await(timeoutMs, TimeUnit.MILLISECONDS)
        } catch (_: Exception) {
            // Ignore recognizers that reject language details broadcasts.
        }
    }

    private fun queryRecognitionSupportCompat(
        createRecognizer: () -> SpeechRecognizer?,
        supported: MutableSet<String>,
        installedOffline: MutableSet<String>,
        timeoutMs: Long,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        try {
            val latch = CountDownLatch(1)
            var tempRecognizer: SpeechRecognizer? = null
            mainHandler.post {
                try {
                    val recognizer = createRecognizer()
                    if (recognizer == null) {
                        latch.countDown()
                        return@post
                    }
                    tempRecognizer = recognizer
                    val probeIntent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                    recognizer.checkRecognitionSupport(
                        probeIntent,
                        ioExecutor,
                        object : RecognitionSupportCallback {
                            override fun onSupportResult(support: RecognitionSupport) {
                                for (tag in support.installedOnDeviceLanguages) {
                                    val clean = tag.trim()
                                    if (clean.isNotEmpty()) {
                                        installedOffline.add(clean)
                                        supported.add(clean)
                                    }
                                }
                                for (tag in support.supportedOnDeviceLanguages) {
                                    val clean = tag.trim()
                                    if (clean.isNotEmpty()) {
                                        supported.add(clean)
                                    }
                                }
                                for (tag in support.pendingOnDeviceLanguages) {
                                    val clean = tag.trim()
                                    if (clean.isNotEmpty()) {
                                        supported.add(clean)
                                    }
                                }
                                for (tag in support.onlineLanguages) {
                                    val clean = tag.trim()
                                    if (clean.isNotEmpty()) {
                                        supported.add(clean)
                                    }
                                }
                                latch.countDown()
                            }

                            override fun onError(error: Int) {
                                latch.countDown()
                            }
                        },
                    )
                } catch (_: Exception) {
                    latch.countDown()
                }
            }
            latch.await(timeoutMs, TimeUnit.MILLISECONDS)
            mainHandler.post {
                runCatching { tempRecognizer?.destroy() }
            }
        } catch (_: Exception) {
            // Ignore vendor recognizer support probe issues.
        }
    }

    internal fun querySystemSttLanguages(context: Context): SttDiscoveryResult {
        val supported = LinkedHashSet<String>()
        val installedOffline = LinkedHashSet<String>()
        var preferred: String? = null

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (SpeechRecognizer.isOnDeviceRecognitionAvailable(context)) {
                queryRecognitionSupportCompat(
                    createRecognizer = {
                        SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
                    },
                    supported = supported,
                    installedOffline = installedOffline,
                    timeoutMs = 1500,
                )
            }
            if (!isDefaultRecognizerSelf(context) && SpeechRecognizer.isRecognitionAvailable(context)) {
                queryRecognitionSupportCompat(
                    createRecognizer = {
                        SpeechRecognizer.createSpeechRecognizer(context)
                    },
                    supported = supported,
                    installedOffline = installedOffline,
                    timeoutMs = 1500,
                )
            } else {
                val systemComp = resolveSystemRecognitionService(context)
                if (systemComp != null) {
                    queryRecognitionSupportCompat(
                        createRecognizer = {
                            SpeechRecognizer.createSpeechRecognizer(context, systemComp)
                        },
                        supported = supported,
                        installedOffline = installedOffline,
                        timeoutMs = 1500,
                    )
                }
            }
        }

        val broadcastThread = HandlerThread("SpeechLangDetails").apply { start() }
        try {
            val receiverHandler = Handler(broadcastThread.looper)
            val candidateIntents = ArrayList<Intent>()
            RecognizerIntent.getVoiceDetailsIntent(context)?.let { candidateIntents.add(it) }
            candidateIntents.add(Intent(RecognizerIntent.ACTION_GET_LANGUAGE_DETAILS))
            candidateIntents.add(
                Intent(RecognizerIntent.ACTION_GET_LANGUAGE_DETAILS)
                    .setPackage("com.google.android.tts"),
            )
            candidateIntents.add(
                Intent(RecognizerIntent.ACTION_GET_LANGUAGE_DETAILS)
                    .setPackage("com.google.android.googlequicksearchbox"),
            )

            for (intent in candidateIntents) {
                queryLanguageDetailsBroadcast(
                    context = context,
                    intent = intent,
                    receiverHandler = receiverHandler,
                    supported = supported,
                    onPreferred = { pref -> if (preferred == null) preferred = pref },
                    timeoutMs = 500,
                )
            }
        } finally {
            broadcastThread.quitSafely()
        }

        return SttDiscoveryResult(
            supportedTags = supported,
            installedOfflineTags = installedOffline,
            preferredTag = preferred,
        )
    }

    private fun hasMatchingTinyAsrFile(locale: Locale, filesMap: Map<String, Long>): Boolean =
        SpeechCoreHelpers.hasMatchingTinyAsrFile(locale, filesMap)

    fun buildCapabilitiesMap(context: Context, waitForTts: Boolean = false): Map<String, Any?> {
        val appCtx = context.applicationContext ?: context
        if (waitForTts) {
            ensureTtsReadyBlocking(appCtx, TTS_COLD_BOOT_TIMEOUT_MS)
        }

        val pm = appCtx.packageManager
        val micGranted = ContextCompat.checkSelfPermission(
            appCtx,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        val hasMic = pm.hasSystemFeature(PackageManager.FEATURE_MICROPHONE)
        val sttAvailable = SpeechRecognizer.isRecognitionAvailable(appCtx)
        val onDeviceStt = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            SpeechRecognizer.isOnDeviceRecognitionAvailable(appCtx)
        } else {
            false
        }

        val offlineLocales = LinkedHashSet<String>()
        val voiceInfos = ArrayList<Map<String, Any?>>()
        val ttsSummaryMap = LinkedHashMap<String, MutableMap<String, Any?>>()

        val engineTts = tts
        if (ttsReady && engineTts != null) {
            try {
                val voices = engineTts.voices
                if (voices != null && voices.isNotEmpty()) {
                    val sortedVoices = voices.sortedWith(
                        compareBy<Voice>(
                            { it.locale?.toLanguageTag() ?: "" },
                            { it.isNetworkConnectionRequired },
                            { -it.quality },
                            { it.name },
                        ),
                    )
                    for (voice in sortedVoices) {
                        val locale = voice.locale ?: continue
                        val tag = locale.toLanguageTag()
                        val displayName = formatLocaleDisplayName(locale)
                        val offline = !voice.isNetworkConnectionRequired
                        if (offline) {
                            offlineLocales.add(tag)
                        }
                        voiceInfos.add(
                            mapOf(
                                "name" to voice.name,
                                "localeTag" to tag,
                                "displayName" to displayName,
                                "language" to locale.language,
                                "isOffline" to offline,
                                "quality" to voice.quality,
                            ),
                        )

                        val summary = ttsSummaryMap.getOrPut(tag) {
                            mutableMapOf(
                                "tag" to tag,
                                "displayName" to displayName,
                                "isOfflineReady" to false,
                                "voiceCount" to 0,
                                "defaultVoiceName" to voice.name,
                            )
                        }
                        summary["voiceCount"] = (summary["voiceCount"] as Int) + 1
                        if (offline) {
                            val wasOffline = summary["isOfflineReady"] == true
                            summary["isOfflineReady"] = true
                            if (!wasOffline) {
                                summary["defaultVoiceName"] = voice.name
                            }
                        }
                    }
                } else {
                    @Suppress("DEPRECATION")
                    val avail = engineTts.availableLanguages
                    if (avail != null) {
                        for (locale in avail) {
                            val tag = locale.toLanguageTag()
                            val displayName = formatLocaleDisplayName(locale)
                            offlineLocales.add(tag)
                            ttsSummaryMap.putIfAbsent(
                                tag,
                                mutableMapOf(
                                    "tag" to tag,
                                    "displayName" to displayName,
                                    "isOfflineReady" to true,
                                    "voiceCount" to 1,
                                    "defaultVoiceName" to "",
                                ),
                            )
                        }
                    }
                }
            } catch (_: Exception) {
                // Ignore vendor TTS voice enumeration quirks.
            }
        }

        val ttsLanguages = ttsSummaryMap.values.sortedWith(
            compareByDescending<MutableMap<String, Any?>> { it["isOfflineReady"] == true }
                .thenBy { (it["displayName"] as? String ?: "").lowercase(Locale.ROOT) },
        )

        val dir = ensureTinyAsrDir(appCtx)
        val filesMap = LinkedHashMap<String, Long>()
        dir.listFiles()?.forEach { f ->
            if (f.isFile && !f.name.endsWith(".part")) {
                filesMap[f.name] = f.length()
            }
        }

        val sttDiscovery = querySystemSttLanguages(appCtx)
        cachedInstalledOfflineTags = sttDiscovery.installedOfflineTags.toSet()
        val sttByTag = LinkedHashMap<String, Map<String, Any?>>()
        for (rawTag in sttDiscovery.supportedTags) {
            val locale = Locale.forLanguageTag(rawTag)
            val normalizedTag = locale.toLanguageTag().takeIf { it != "und" } ?: rawTag
            val isOfflineInstalled = sttDiscovery.installedOfflineTags.any {
                it.equals(rawTag, ignoreCase = true) ||
                    it.equals(normalizedTag, ignoreCase = true)
            }

            sttByTag[normalizedTag] = mapOf(
                "tag" to normalizedTag,
                "displayName" to formatLocaleDisplayName(locale),
                "hasSystemPack" to true,
                "isInstalledOffline" to isOfflineInstalled,
                "hasTinyAsrPack" to hasMatchingTinyAsrFile(locale, filesMap),
            )
        }

        val sttLanguages = sttByTag.values.sortedWith(
            compareByDescending<Map<String, Any?>> { it["isInstalledOffline"] == true }
                .thenByDescending { it["hasTinyAsrPack"] == true }
                .thenBy { (it["displayName"] as? String ?: "").lowercase(Locale.ROOT) },
        )

        return mapOf(
            "micPermissionGranted" to micGranted,
            "hasMicrophone" to hasMic,
            "sttAvailable" to sttAvailable,
            "onDeviceSttAvailable" to onDeviceStt,
            "preferredSttLocale" to sttDiscovery.preferredTag,
            "sttLanguages" to sttLanguages,
            "ttsReady" to ttsReady,
            "ttsInitFailed" to ttsInitFailed,
            "ttsOfflineLocales" to offlineLocales.toList().sorted(),
            "ttsVoices" to voiceInfos,
            "ttsLanguages" to ttsLanguages,
            "paiosInstalled" to isPaiosInstalled(appCtx),
            "tinyAsrDir" to dir.absolutePath,
            "tinyAsrFiles" to filesMap,
            "tinyAsrNativeReady" to TinyAsrEngine.isNativeAvailable(),
            "sileroVadInstalled" to TinyAsrEngine.isSileroVadAvailable(dir),
            "androidSdkInt" to Build.VERSION.SDK_INT,
        )
    }

    /**
     * Speaks [text] using explicit overrides or persisted Speech Services settings.
     * Safe to invoke both from the foreground Flutter UI and from headless IPC.
     */
    fun speak(
        context: Context,
        text: String,
        localeOverride: String? = null,
        voiceNameOverride: String? = null,
        rateOverride: Double? = null,
        pitchOverride: Double? = null,
        queueFlush: Boolean = true,
        queueMode: String? = null,
    ): Boolean {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return false

        val appCtx = context.applicationContext ?: context
        if (!ensureTtsReadyBlocking(appCtx, TTS_COLD_BOOT_TIMEOUT_MS)) {
            return false
        }

        val settings = readSettings(appCtx)
        val effectiveTag = SpeechCoreHelpers.resolveTtsLocaleTag(
            localeOverride = localeOverride,
            savedTtsLocale = settings.ttsLocale,
            systemDefaultTag = Locale.getDefault().toLanguageTag(),
        )
        val targetLocale = Locale.forLanguageTag(effectiveTag)

        val effectiveVoiceName = SpeechCoreHelpers.resolveEffectiveVoiceName(
            voiceNameOverride = voiceNameOverride,
            savedVoiceName = settings.ttsVoiceName,
            localeOverride = localeOverride,
            savedTtsLocale = settings.ttsLocale,
            resolvedLocaleTag = effectiveTag,
        )

        val effectiveRate = (rateOverride ?: settings.ttsRate).toFloat().coerceIn(0.25f, 3.0f)
        val effectivePitch = (pitchOverride ?: settings.ttsPitch).toFloat().coerceIn(0.5f, 2.0f)

        val latch = CountDownLatch(1)
        var spokeOk = false

        val task = Runnable {
            val engine = tts
            if (!ttsReady || engine == null) {
                spokeOk = false
                latch.countDown()
                return@Runnable
            }
            selectVoiceOrLocale(engine, targetLocale, effectiveVoiceName)
            engine.setSpeechRate(effectiveRate)
            engine.setPitch(effectivePitch)

            val normalizedQueueMode = queueMode?.trim()?.takeIf { it.isNotEmpty() }
            val androidQueueMode = if (normalizedQueueMode != null) {
                if (normalizedQueueMode.equals("add", ignoreCase = true)) {
                    TextToSpeech.QUEUE_ADD
                } else {
                    TextToSpeech.QUEUE_FLUSH
                }
            } else if (queueFlush) {
                TextToSpeech.QUEUE_FLUSH
            } else {
                TextToSpeech.QUEUE_ADD
            }
            val utteranceId = UUID.randomUUID().toString()
            val status = engine.speak(trimmed, androidQueueMode, Bundle(), utteranceId)
            spokeOk = (status == TextToSpeech.SUCCESS)
            latch.countDown()
        }

        if (Looper.myLooper() == Looper.getMainLooper()) {
            task.run()
        } else {
            mainHandler.post(task)
            try {
                latch.await(1000, TimeUnit.MILLISECONDS)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
            }
        }
        return spokeOk
    }

    fun stopSpeaking(): Boolean {
        val engine = tts ?: return false
        if (Looper.myLooper() == Looper.getMainLooper()) {
            return engine.stop() == TextToSpeech.SUCCESS
        }
        val latch = CountDownLatch(1)
        var stopped = false
        mainHandler.post {
            stopped = (tts?.stop() == TextToSpeech.SUCCESS)
            latch.countDown()
        }
        try {
            latch.await(500, TimeUnit.MILLISECONDS)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
        }
        return stopped
    }

    fun selectVoiceOrLocale(
        engine: TextToSpeech,
        targetLocale: Locale,
        explicitVoiceName: String,
    ) {
        try {
            val voices = engine.voices
            if (voices != null) {
                if (explicitVoiceName.isNotEmpty()) {
                    val exactVoice = voices.firstOrNull { it.name == explicitVoiceName }
                    if (exactVoice != null) {
                        engine.voice = exactVoice
                        return
                    }
                }
                val lang = targetLocale.language.lowercase(Locale.ROOT)
                val country = targetLocale.country.lowercase(Locale.ROOT)
                val candidates = voices.filter { v ->
                    val vl = v.locale ?: return@filter false
                    vl.language.lowercase(Locale.ROOT) == lang && !v.isNetworkConnectionRequired
                }
                val best: Voice? = candidates.firstOrNull { v ->
                    country.isNotEmpty() &&
                        (v.locale?.country?.lowercase(Locale.ROOT) == country) &&
                        v.quality >= Voice.QUALITY_NORMAL
                } ?: candidates.maxByOrNull { it.quality }
                if (best != null) {
                    engine.voice = best
                    return
                }
            }
        } catch (_: Exception) {
            // Fall through to setLanguage
        }
        engine.language = targetLocale
    }

    internal fun parseMeshRpcRequest(payload: String): ParsedMeshRpcRequest? {
        return try {
            val json = JSONObject(payload)
            val id = json.optString("id", System.nanoTime().toString())
            val toolName = json.optString("method")
                .ifBlank { json.optString("name") }
                .ifBlank { json.optString("tool") }
                .trim()
            if (toolName.isEmpty()) return null
            val args = json.optJSONObject("params")
                ?: json.optJSONObject("arguments")
                ?: json.optJSONObject("args")
                ?: JSONObject()
            ParsedMeshRpcRequest(id = id, toolName = toolName, args = args)
        } catch (_: Exception) {
            null
        }
    }

    internal fun buildJsonRpcSuccess(id: String, result: JSONObject): String {
        return JSONObject().apply {
            put("jsonrpc", "2.0")
            put("id", id)
            put("result", result)
        }.toString()
    }

    internal fun buildJsonRpcError(id: String, code: Int, message: String): String {
        return JSONObject().apply {
            put("jsonrpc", "2.0")
            put("id", id)
            put(
                "error",
                JSONObject().apply {
                    put("code", code)
                    put("message", message)
                },
            )
        }.toString()
    }

    private fun handleHeadlessMeshCall(
        context: Context,
        caller: String,
        payload: String,
        callback: (String) -> Unit,
    ): Boolean {
        val rpc = parseMeshRpcRequest(payload) ?: return false
        when (rpc.toolName) {
            "get_speech_capabilities", "speak_text", "stop_speaking" -> Unit
            else -> return false
        }

        ioExecutor.execute {
            try {
                when (rpc.toolName) {
                    "get_speech_capabilities" -> {
                        val caps = buildCapabilitiesMap(context, waitForTts = true)
                        val settings = readSettings(context)
                        val res = JSONObject()
                        for ((k, v) in caps) {
                            res.put(k, SpeechCoreHelpers.toJsonValue(v))
                        }
                        res.put("targetSttLocale", settings.sttLocale)
                        res.put("targetTtsLocale", settings.ttsLocale)
                        res.put("targetTtsVoice", settings.ttsVoiceName)
                        res.put("ttsRate", settings.ttsRate)
                        res.put("ttsPitch", settings.ttsPitch)
                        res.put("vadSensitivity", settings.vadSensitivity)
                        res.put("headless", true)
                        res.put("caller", caller)
                        callback(buildJsonRpcSuccess(rpc.id, res))
                    }

                    "speak_text" -> {
                        val text = rpc.args.optString("text", "").trim()
                        if (text.isEmpty()) {
                            callback(
                                buildJsonRpcError(
                                    rpc.id,
                                    -32602,
                                    "Missing required parameter 'text'.",
                                ),
                            )
                            return@execute
                        }
                        val locale = rpc.args.optString("locale", "").trim().takeIf { it.isNotEmpty() }
                        val voiceName = rpc.args.optString("voiceName", "").trim().takeIf { it.isNotEmpty() }
                        val rate = if (rpc.args.has("rate")) rpc.args.optDouble("rate") else null
                        val pitch = if (rpc.args.has("pitch")) rpc.args.optDouble("pitch") else null
                        val rawQueueMode = rpc.args.optString("queueMode", "").trim().takeIf { it.isNotEmpty() }
                        val queueFlush = if (rawQueueMode != null) {
                            !rawQueueMode.equals("add", ignoreCase = true)
                        } else {
                            rpc.args.optBoolean("queueFlush", true)
                        }
                        val effectiveQueueMode = if (queueFlush) "flush" else "add"

                        val spoken = speak(
                            context = context,
                            text = text,
                            localeOverride = locale,
                            voiceNameOverride = voiceName,
                            rateOverride = rate,
                            pitchOverride = pitch,
                            queueFlush = queueFlush,
                            queueMode = effectiveQueueMode,
                        )
                        val settings = readSettings(context)
                        val resolvedLocale = locale ?: settings.ttsLocale
                        callback(
                            buildJsonRpcSuccess(
                                rpc.id,
                                JSONObject().apply {
                                    put("spoken", spoken)
                                    put("locale", resolvedLocale)
                                    put("queueFlush", queueFlush)
                                    put("queueMode", effectiveQueueMode)
                                    put("headless", true)
                                },
                            ),
                        )
                    }

                    "stop_speaking" -> {
                        val stopped = stopSpeaking()
                        callback(
                            buildJsonRpcSuccess(
                                rpc.id,
                                JSONObject().apply {
                                    put("stopped", stopped)
                                    put("headless", true)
                                },
                            ),
                        )
                    }
                }
            } catch (e: Exception) {
                callback(
                    buildJsonRpcError(
                        rpc.id,
                        -32603,
                        e.message ?: "Headless speech execution failed.",
                    ),
                )
            }
        }
        return true
    }
}
