package page.puzzak.speech

import android.Manifest
import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.speech.ModelDownloadListener
import android.speech.RecognitionListener
import android.speech.RecognitionService
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.xmlpull.v1.XmlPullParser
import java.util.Locale
import java.util.concurrent.Executors

class SpeechNativeBridge(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler, SpeechCoreManager.TtsEventListener {

    companion object {
        const val METHOD_CHANNEL = "page.puzzak.speech/native"
        const val EVENT_CHANNEL = "page.puzzak.speech/stt_events"
        private const val REQUEST_RECORD_AUDIO = 4401
        private const val PAIOS_PACKAGE = "page.puzzak.paios"
        private const val ANDROID_XML_NS = "http://schemas.android.com/apk/res/android"
        private const val READY_WATCHDOG_TIMEOUT_MS = 2500L
        private const val ERROR_SERVER_DISCONNECTED = 11
        private const val ERROR_LANGUAGE_NOT_SUPPORTED = 12
        private const val ERROR_LANGUAGE_UNAVAILABLE = 13
    }

    private enum class RecognizerBackend {
        SYSTEM_SERVICE,
        ON_DEVICE,
        DEFAULT,
        TINY_ASR,
    }

    private val appContext = activity.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newCachedThreadPool()
    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL)
    private val eventChannel = EventChannel(messenger, EVENT_CHANNEL)

    private var eventSink: EventChannel.EventSink? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var speechRecognizer: SpeechRecognizer? = null
    @Volatile
    private var activeBackend: RecognizerBackend? = null
    private var listeningSessionId = 0L
    private var readyWatchdogRunnable: Runnable? = null

    init {
        SpeechCoreManager.init(appContext)
        SpeechCoreManager.addTtsEventListener(this)
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    override fun onTtsEvent(payload: Map<String, Any?>) {
        emitEvent(payload)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    private fun emitEvent(payload: Map<String, Any?>) {
        mainHandler.post {
            eventSink?.success(payload)
        }
    }

    private fun emitTrace(detail: String) {
        emitEvent(mapOf("type" to "trace", "detail" to detail))
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "checkCapabilities" -> {
                ioExecutor.execute {
                    val caps = SpeechCoreManager.buildCapabilitiesMap(appContext, waitForTts = false)
                    mainHandler.post { result.success(caps) }
                }
            }
            "requestMicPermission" -> handleRequestMicPermission(result)
            "startListening" -> handleStartListening(call, result)
            "stopListening" -> {
                mainHandler.post {
                    cancelReadyWatchdog()
                    if (activeBackend == RecognizerBackend.TINY_ASR) {
                        TinyAsrEngine.stopListening()
                    } else {
                        speechRecognizer?.stopListening()
                    }
                    result.success(true)
                }
            }
            "cancelListening" -> {
                mainHandler.post {
                    listeningSessionId++
                    cancelReadyWatchdog()
                    if (activeBackend == RecognizerBackend.TINY_ASR) {
                        TinyAsrEngine.cancelListening()
                    }
                    activeBackend = null
                    speechRecognizer?.cancel()
                    result.success(true)
                }
            }
            "speak" -> handleSpeak(call, result)
            "stopSpeaking" -> result.success(SpeechCoreManager.stopSpeaking())
            "openSystemTtsInstall" -> result.success(launchSystemTtsInstall())
            "openSystemTtsSettings" -> result.success(launchSystemTtsSettings())
            "openSystemSttSettings" -> {
                val locale = call.argument<String>("locale")?.trim().orEmpty()
                result.success(launchSystemSttSettings(locale))
            }
            "openAppSettings" -> result.success(launchAppSettings())
            "unloadTinyAsrModel" -> {
                ioExecutor.execute {
                    TinyAsrEngine.unloadModel()
                    mainHandler.post { result.success(true) }
                }
            }
            "triggerSttModelDownload" -> handleTriggerSttModelDownload(call, result)
            "openPaios" -> result.success(launchPaios())
            "getTinyAsrModelsDir" -> result.success(SpeechCoreManager.ensureTinyAsrDir(appContext).absolutePath)
            else -> result.notImplemented()
        }
    }

    private fun handleRequestMicPermission(result: MethodChannel.Result) {
        val granted = ContextCompat.checkSelfPermission(
            appContext,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        if (granted) {
            result.success(true)
            return
        }
        pendingPermissionResult?.success(false)
        pendingPermissionResult = result
        ActivityCompat.requestPermissions(
            activity,
            arrayOf(Manifest.permission.RECORD_AUDIO),
            REQUEST_RECORD_AUDIO,
        )
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQUEST_RECORD_AUDIO) return false
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        val pending = pendingPermissionResult
        pendingPermissionResult = null
        pending?.success(granted)
        return true
    }

    private fun cancelReadyWatchdog() {
        readyWatchdogRunnable?.let { mainHandler.removeCallbacks(it) }
        readyWatchdogRunnable = null
    }

    private fun handleStartListening(call: MethodCall, result: MethodChannel.Result) {
        val locale = call.argument<String>("locale")?.trim().orEmpty()
        val nullableLocale = locale.takeIf { it.isNotEmpty() && !it.equals("auto", ignoreCase = true) }
        val requestedBackend = call.argument<String>("backend")?.trim().orEmpty().ifEmpty { "auto" }
        val requestedOffline = call.argument<Boolean>("preferOffline") ?: true
        val partialResults = call.argument<Boolean>("partialResults") ?: true
        val vadSensitivity = call.argument<String>("vadSensitivity")?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?: SpeechCoreManager.getVadSensitivity(appContext)
        val effectivePreferOffline = if (requestedBackend.equals("on_device", ignoreCase = true)) {
            true
        } else if (requestedOffline &&
            SpeechCoreManager.cachedInstalledOfflineTags.isNotEmpty() &&
            !SpeechCoreManager.isLocaleInstalledOffline(locale)
        ) {
            false
        } else {
            requestedOffline
        }

        mainHandler.post {
            val micGranted = ContextCompat.checkSelfPermission(
                appContext,
                Manifest.permission.RECORD_AUDIO,
            ) == PackageManager.PERMISSION_GRANTED
            if (!micGranted) {
                emitTrace("error(code=-1,msg=no_mic_perm)")
                emitEvent(
                    mapOf(
                        "type" to "error",
                        "code" to -1,
                        "message" to "Microphone permission is required.",
                    ),
                )
                result.success(false)
                return@post
            }

            if (requestedBackend.equals("tiny_asr", ignoreCase = true)) {
                val modelsDir = SpeechCoreManager.ensureTinyAsrDir(appContext)
                if (!TinyAsrEngine.isNativeAvailable()) {
                    emitTrace("error(code=-4,msg=tiny_asr_native_unavailable)")
                    emitEvent(
                        mapOf(
                            "type" to "error",
                            "code" to -4,
                            "message" to "TinyASR native engine is unavailable on this device.",
                        ),
                    )
                    result.success(false)
                    return@post
                }
                if (!TinyAsrEngine.hasModelForLocale(modelsDir, nullableLocale)) {
                    emitTrace("error(code=-5,msg=tiny_asr_model_missing)")
                    emitEvent(
                        mapOf(
                            "type" to "error",
                            "code" to -5,
                            "message" to "No TinyASR model installed for this language.",
                        ),
                    )
                    result.success(false)
                    return@post
                }
            }

            val backends = buildBackendOrder(
                requestedBackend = requestedBackend,
                preferOffline = requestedOffline,
                locale = locale,
                nullableLocale = nullableLocale,
            )
            if (backends.isEmpty()) {
                emitTrace("error(code=-2,msg=no_backend:$requestedBackend)")
                emitEvent(
                    mapOf(
                        "type" to "error",
                        "code" to -2,
                        "message" to "SpeechRecognizer is unavailable on this device.",
                    ),
                )
                result.success(false)
                return@post
            }

            val sessionId = ++listeningSessionId
            val primaryBackend = backends[0]
            val remainingBackends = backends.drop(1)
            val started = startListeningAttempt(
                sessionId = sessionId,
                locale = locale,
                preferOffline = effectivePreferOffline,
                partialResults = partialResults,
                vadSensitivity = vadSensitivity,
                backend = primaryBackend,
                remainingBackends = remainingBackends,
                allowOnlineRetry = effectivePreferOffline &&
                    !requestedBackend.equals("on_device", ignoreCase = true) &&
                    !requestedBackend.equals("tiny_asr", ignoreCase = true),
            )
            result.success(started)
        }
    }

    private fun startListeningAttempt(
        sessionId: Long,
        locale: String,
        preferOffline: Boolean,
        partialResults: Boolean,
        vadSensitivity: String,
        backend: RecognizerBackend,
        remainingBackends: List<RecognizerBackend>,
        allowOnlineRetry: Boolean,
    ): Boolean {
        if (sessionId != listeningSessionId) return false
        cancelReadyWatchdog()

        return try {
            if (activeBackend == RecognizerBackend.TINY_ASR) {
                TinyAsrEngine.cancelListening()
            }
            runCatching { speechRecognizer?.destroy() }
            speechRecognizer = null
            activeBackend = null

            val localeTag = locale.ifEmpty { "auto" }
            if (backend == RecognizerBackend.TINY_ASR) {
                val modelsDir = SpeechCoreManager.ensureTinyAsrDir(appContext)
                val nullableLocale = locale.takeIf { it.isNotEmpty() && !it.equals("auto", ignoreCase = true) }
                emitTrace("start(backend=TINY_ASR,offline=true,locale=$localeTag,vad=$vadSensitivity)")
                activeBackend = RecognizerBackend.TINY_ASR
                var rmsActiveLogged = false
                val started = TinyAsrEngine.startListening(
                    context = appContext,
                    modelsDir = modelsDir,
                    localeTag = nullableLocale,
                    partialResults = partialResults,
                    vadSensitivity = vadSensitivity,
                    listener = object : TinyAsrListener {
                        override fun onReady(engineInfo: String) {
                            if (sessionId != listeningSessionId) return
                            emitTrace("ready($engineInfo)")
                            emitEvent(mapOf("type" to "ready", "engine" to engineInfo))
                        }

                        override fun onBeginningOfSpeech() {
                            if (sessionId != listeningSessionId) return
                            emitTrace("speech_start")
                            emitEvent(mapOf("type" to "speech_start"))
                        }

                        override fun onRmsChanged(rmsdB: Float) {
                            if (sessionId != listeningSessionId) return
                            if (!rmsActiveLogged && rmsdB > -1.5f) {
                                rmsActiveLogged = true
                                emitTrace("rms_active(${String.format(Locale.US, "%.1f", rmsdB)}dB)")
                            }
                            emitEvent(mapOf("type" to "rms", "rms" to rmsdB.toDouble()))
                        }

                        override fun onPartialResult(text: String) {
                            if (sessionId != listeningSessionId) return
                            if (text.isNotEmpty()) {
                                emitTrace("partial(len=${text.length})")
                                emitEvent(mapOf("type" to "partial", "text" to text))
                            }
                        }

                        override fun onEndOfSpeech() {
                            if (sessionId != listeningSessionId) return
                            emitTrace("end")
                            emitEvent(mapOf("type" to "end"))
                        }

                        override fun onFinalResult(text: String) {
                            if (sessionId != listeningSessionId) return
                            activeBackend = null
                            emitTrace("final(len=${text.length})")
                            emitEvent(
                                mapOf(
                                    "type" to "final",
                                    "text" to text,
                                    "results" to if (text.isNotEmpty()) listOf(text) else emptyList<String>(),
                                ),
                            )
                        }

                        override fun onError(code: Int, message: String) {
                            if (sessionId != listeningSessionId) return
                            activeBackend = null
                            emitTrace("error(code=$code,msg=$message)")
                            if (remainingBackends.isNotEmpty()) {
                                val nextBackend = remainingBackends[0]
                                emitTrace("fallback(to=${nextBackend.name})")
                                mainHandler.post {
                                    startListeningAttempt(
                                        sessionId = sessionId,
                                        locale = locale,
                                        preferOffline = preferOffline,
                                        partialResults = partialResults,
                                        vadSensitivity = vadSensitivity,
                                        backend = nextBackend,
                                        remainingBackends = remainingBackends.drop(1),
                                        allowOnlineRetry = allowOnlineRetry,
                                    )
                                }
                                return
                            }
                            emitEvent(
                                mapOf(
                                    "type" to "error",
                                    "code" to code,
                                    "message" to message,
                                ),
                            )
                        }
                    },
                )
                if (!started) {
                    activeBackend = null
                    if (remainingBackends.isNotEmpty()) {
                        val nextBackend = remainingBackends[0]
                        emitTrace("fallback(to=${nextBackend.name})")
                        return startListeningAttempt(
                            sessionId = sessionId,
                            locale = locale,
                            preferOffline = preferOffline,
                            partialResults = partialResults,
                            vadSensitivity = vadSensitivity,
                            backend = nextBackend,
                            remainingBackends = remainingBackends.drop(1),
                            allowOnlineRetry = allowOnlineRetry,
                        )
                    }
                    emitTrace("error(code=-4,msg=tiny_asr_start_failed)")
                    emitEvent(
                        mapOf(
                            "type" to "error",
                            "code" to -4,
                            "message" to "Failed to start TinyASR engine.",
                        ),
                    )
                    return false
                }
                return true
            }

            val backendLabel = if (backend == RecognizerBackend.SYSTEM_SERVICE) {
                val comp = SpeechCoreManager.resolveSystemRecognitionService(appContext)
                "${backend.name}(${comp?.packageName ?: "none"})"
            } else {
                backend.name
            }
            emitTrace("start(backend=$backendLabel,offline=$preferOffline,locale=$localeTag)")

            val recognizer = createRecognizerForBackend(backend)
            if (recognizer == null) {
                if (remainingBackends.isNotEmpty()) {
                    val nextBackend = remainingBackends[0]
                    emitTrace("fallback(to=${nextBackend.name})")
                    return startListeningAttempt(
                        sessionId = sessionId,
                        locale = locale,
                        preferOffline = preferOffline,
                        partialResults = partialResults,
                        vadSensitivity = vadSensitivity,
                        backend = nextBackend,
                        remainingBackends = remainingBackends.drop(1),
                        allowOnlineRetry = allowOnlineRetry,
                    )
                }
                emitTrace("error(code=-2,msg=recognizer_null)")
                emitEvent(
                    mapOf(
                        "type" to "error",
                        "code" to -2,
                        "message" to "SpeechRecognizer is unavailable on this device.",
                    ),
                )
                return false
            }

            speechRecognizer = recognizer
            activeBackend = backend
            var readyReceived = false
            var rmsActiveLogged = false

            recognizer.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {
                    if (sessionId != listeningSessionId) return
                    readyReceived = true
                    cancelReadyWatchdog()
                    emitTrace("ready")
                    emitEvent(mapOf("type" to "ready"))
                }

                override fun onBeginningOfSpeech() {
                    if (sessionId != listeningSessionId) return
                    emitTrace("speech_start")
                    emitEvent(mapOf("type" to "speech_start"))
                }

                override fun onRmsChanged(rmsdB: Float) {
                    if (sessionId != listeningSessionId) return
                    if (!rmsActiveLogged && rmsdB > -1.5f) {
                        rmsActiveLogged = true
                        emitTrace("rms_active(${String.format(Locale.US, "%.1f", rmsdB)}dB)")
                    }
                    emitEvent(mapOf("type" to "rms", "rms" to rmsdB.toDouble()))
                }

                override fun onBufferReceived(buffer: ByteArray?) {}

                override fun onEndOfSpeech() {
                    if (sessionId != listeningSessionId) return
                    emitTrace("end")
                    emitEvent(mapOf("type" to "end"))
                }

                override fun onError(error: Int) {
                    if (sessionId != listeningSessionId) return
                    cancelReadyWatchdog()
                    activeBackend = null
                    val errMsg = mapRecognitionError(error)
                    emitTrace("error(code=$error,msg=$errMsg)")

                    val isRetryableBackendError = error == ERROR_SERVER_DISCONNECTED ||
                        error == SpeechRecognizer.ERROR_CLIENT ||
                        error == ERROR_LANGUAGE_NOT_SUPPORTED ||
                        error == ERROR_LANGUAGE_UNAVAILABLE

                    if (isRetryableBackendError && remainingBackends.isNotEmpty()) {
                        val nextBackend = remainingBackends[0]
                        emitTrace("fallback(to=${nextBackend.name})")
                        startListeningAttempt(
                            sessionId = sessionId,
                            locale = locale,
                            preferOffline = preferOffline,
                            partialResults = partialResults,
                            vadSensitivity = vadSensitivity,
                            backend = nextBackend,
                            remainingBackends = remainingBackends.drop(1),
                            allowOnlineRetry = allowOnlineRetry,
                        )
                        return
                    }

                    val isLanguageError = error == ERROR_LANGUAGE_NOT_SUPPORTED ||
                        error == ERROR_LANGUAGE_UNAVAILABLE
                    if (isLanguageError && preferOffline && allowOnlineRetry) {
                        val onlineBackend = when {
                            !SpeechCoreManager.isDefaultRecognizerSelf(appContext) &&
                                SpeechRecognizer.isRecognitionAvailable(activity) -> RecognizerBackend.DEFAULT
                            SpeechCoreManager.resolveSystemRecognitionService(appContext) != null ->
                                RecognizerBackend.SYSTEM_SERVICE
                            else -> backend
                        }
                        emitTrace("fallback(to=${onlineBackend.name}_online)")
                        startListeningAttempt(
                            sessionId = sessionId,
                            locale = locale,
                            preferOffline = false,
                            partialResults = partialResults,
                            vadSensitivity = vadSensitivity,
                            backend = onlineBackend,
                            remainingBackends = emptyList(),
                            allowOnlineRetry = false,
                        )
                        return
                    }

                    emitEvent(
                        mapOf(
                            "type" to "error",
                            "code" to error,
                            "message" to errMsg,
                        ),
                    )
                }

                override fun onResults(results: Bundle?) {
                    if (sessionId != listeningSessionId) return
                    cancelReadyWatchdog()
                    activeBackend = null
                    val matches = results
                        ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        ?: arrayListOf()
                    val top = matches.firstOrNull() ?: ""
                    emitTrace("final(len=${top.length})")
                    emitEvent(
                        mapOf(
                            "type" to "final",
                            "text" to top,
                            "results" to matches,
                        ),
                    )
                }

                override fun onPartialResults(partialResultsBundle: Bundle?) {
                    if (sessionId != listeningSessionId) return
                    val matches = partialResultsBundle
                        ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        ?: arrayListOf()
                    val top = matches.firstOrNull() ?: ""
                    if (top.isNotEmpty()) {
                        emitTrace("partial(len=${top.length})")
                        emitEvent(
                            mapOf(
                                "type" to "partial",
                                "text" to top,
                            ),
                        )
                    }
                }

                override fun onEvent(eventType: Int, params: Bundle?) {}
            })

            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, appContext.packageName)
                putExtra(
                    RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                    RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
                )
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, partialResults)
                if (preferOffline) {
                    putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                }
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
                if (locale.isNotEmpty() && locale != "auto") {
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, locale)
                }
            }

            if (remainingBackends.isNotEmpty()) {
                val nextBackend = remainingBackends[0]
                val watchdog = Runnable {
                    if (sessionId != listeningSessionId || readyReceived) return@Runnable
                    readyWatchdogRunnable = null
                    emitTrace("fallback(to=${nextBackend.name})")
                    startListeningAttempt(
                        sessionId = sessionId,
                        locale = locale,
                        preferOffline = preferOffline,
                        partialResults = partialResults,
                        vadSensitivity = vadSensitivity,
                        backend = nextBackend,
                        remainingBackends = remainingBackends.drop(1),
                        allowOnlineRetry = allowOnlineRetry,
                    )
                }
                readyWatchdogRunnable = watchdog
                mainHandler.postDelayed(watchdog, READY_WATCHDOG_TIMEOUT_MS)
            }

            recognizer.startListening(intent)
            true
        } catch (e: Exception) {
            cancelReadyWatchdog()
            activeBackend = null
            emitTrace("error(code=-3,msg=${e.javaClass.simpleName})")
            if (remainingBackends.isNotEmpty()) {
                val nextBackend = remainingBackends[0]
                emitTrace("fallback(to=${nextBackend.name})")
                return startListeningAttempt(
                    sessionId = sessionId,
                    locale = locale,
                    preferOffline = preferOffline,
                    partialResults = partialResults,
                    vadSensitivity = vadSensitivity,
                    backend = nextBackend,
                    remainingBackends = remainingBackends.drop(1),
                    allowOnlineRetry = allowOnlineRetry,
                )
            }
            emitEvent(
                mapOf(
                    "type" to "error",
                    "code" to -3,
                    "message" to (e.message ?: "Failed to start SpeechRecognizer"),
                ),
            )
            false
        }
    }

    private fun buildBackendOrder(
        requestedBackend: String = "auto",
        preferOffline: Boolean = true,
        locale: String = "",
        nullableLocale: String? = null,
    ): List<RecognizerBackend> {
        val isDefaultSelf = SpeechCoreManager.isDefaultRecognizerSelf(appContext)
        val hasSystemService = SpeechCoreManager.resolveSystemRecognitionService(appContext) != null
        val hasOnDevice = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            SpeechRecognizer.isOnDeviceRecognitionAvailable(activity)
        val hasDefault = SpeechRecognizer.isRecognitionAvailable(activity)
        val modelsDir = SpeechCoreManager.ensureTinyAsrDir(appContext)
        val hasTinyAsr = TinyAsrEngine.isNativeAvailable() &&
            TinyAsrEngine.hasModelForLocale(modelsDir, nullableLocale)

        return when (requestedBackend.lowercase(Locale.ROOT)) {
            "tiny_asr" -> if (hasTinyAsr) listOf(RecognizerBackend.TINY_ASR) else emptyList()
            "default" -> when {
                !isDefaultSelf && hasDefault -> listOf(RecognizerBackend.DEFAULT)
                hasSystemService -> listOf(RecognizerBackend.SYSTEM_SERVICE)
                else -> emptyList()
            }
            "on_device" -> if (hasOnDevice) listOf(RecognizerBackend.ON_DEVICE) else emptyList()
            "system_service" -> if (hasSystemService) listOf(RecognizerBackend.SYSTEM_SERVICE) else emptyList()
            else -> {
                val order = LinkedHashSet<RecognizerBackend>(4)
                if (preferOffline) {
                    val androidOfflineMissing = nullableLocale == null ||
                        (SpeechCoreManager.cachedInstalledOfflineTags.isNotEmpty() &&
                            !SpeechCoreManager.isLocaleInstalledOffline(locale))
                    if (hasTinyAsr && androidOfflineMissing) {
                        order.add(RecognizerBackend.TINY_ASR)
                    }
                    if (hasOnDevice && !androidOfflineMissing) {
                        order.add(RecognizerBackend.ON_DEVICE)
                    }
                    if (hasTinyAsr) {
                        order.add(RecognizerBackend.TINY_ASR)
                    }
                    if (hasSystemService) {
                        order.add(RecognizerBackend.SYSTEM_SERVICE)
                    }
                    if (!isDefaultSelf && hasDefault) {
                        order.add(RecognizerBackend.DEFAULT)
                    }
                    if (hasOnDevice) {
                        order.add(RecognizerBackend.ON_DEVICE)
                    }
                } else {
                    if (!isDefaultSelf && hasDefault) {
                        order.add(RecognizerBackend.DEFAULT)
                    }
                    if (hasSystemService) {
                        order.add(RecognizerBackend.SYSTEM_SERVICE)
                    }
                    if (hasOnDevice) {
                        order.add(RecognizerBackend.ON_DEVICE)
                    }
                }
                order.toList()
            }
        }
    }

    private fun createRecognizerForBackend(backend: RecognizerBackend): SpeechRecognizer? {
        return when (backend) {
            RecognizerBackend.SYSTEM_SERVICE -> {
                val systemComp = SpeechCoreManager.resolveSystemRecognitionService(appContext) ?: return null
                SpeechRecognizer.createSpeechRecognizer(activity, systemComp)
            }
            RecognizerBackend.ON_DEVICE -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                    SpeechRecognizer.isOnDeviceRecognitionAvailable(activity)
                ) {
                    SpeechRecognizer.createOnDeviceSpeechRecognizer(activity)
                } else {
                    null
                }
            }
            RecognizerBackend.DEFAULT -> {
                if (!SpeechCoreManager.isDefaultRecognizerSelf(appContext) &&
                    SpeechRecognizer.isRecognitionAvailable(activity)
                ) {
                    SpeechRecognizer.createSpeechRecognizer(activity)
                } else {
                    null
                }
            }
            RecognizerBackend.TINY_ASR -> null
        }
    }

    private fun handleSpeak(call: MethodCall, result: MethodChannel.Result) {
        val text = call.argument<String>("text")?.trim().orEmpty()
        val localeTag = call.argument<String>("locale")?.trim()
        val voiceName = call.argument<String>("voiceName")?.trim()
        val rate = call.argument<Double>("rate")
        val pitch = call.argument<Double>("pitch")
        val rawQueueMode = call.argument<String>("queueMode")?.trim()?.takeIf { it.isNotEmpty() }
        val queueFlush = if (rawQueueMode != null) {
            !rawQueueMode.equals("add", ignoreCase = true)
        } else {
            call.argument<Boolean>("queueFlush") ?: true
        }

        if (text.isEmpty()) {
            result.success(false)
            return
        }

        ioExecutor.execute {
            val spoke = SpeechCoreManager.speak(
                context = appContext,
                text = text,
                localeOverride = localeTag,
                voiceNameOverride = voiceName,
                rateOverride = rate,
                pitchOverride = pitch,
                queueFlush = queueFlush,
                queueMode = rawQueueMode,
            )
            mainHandler.post { result.success(spoke) }
        }
    }

    private fun tryStartSettingsIntents(
        intents: List<Intent>,
        requireResolved: Boolean = false,
    ): Boolean {
        val pm = appContext.packageManager
        for (intent in intents) {
            try {
                if (requireResolved) {
                    val resolved = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        pm.resolveActivity(
                            intent,
                            PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_DEFAULT_ONLY.toLong()),
                        )
                    } else {
                        @Suppress("DEPRECATION")
                        pm.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
                    }
                    if (resolved == null) continue
                }
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                appContext.startActivity(intent)
                return true
            } catch (_: Exception) {
                // Try next fallback intent.
            }
        }
        return false
    }

    private fun discoverRecognitionSettingsComponents(): List<ComponentName> {
        val discovered = LinkedHashSet<ComponentName>()
        val pm = appContext.packageManager
        val queryIntent = Intent(RecognitionService.SERVICE_INTERFACE)
        val services: List<ResolveInfo> = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.queryIntentServices(
                    queryIntent,
                    PackageManager.ResolveInfoFlags.of(PackageManager.GET_META_DATA.toLong()),
                )
            } else {
                @Suppress("DEPRECATION")
                pm.queryIntentServices(queryIntent, PackageManager.GET_META_DATA)
            }
        } catch (_: Exception) {
            emptyList()
        }

        for (info in services) {
            val sInfo = info.serviceInfo ?: continue
            if (sInfo.packageName == appContext.packageName) continue
            try {
                val parser = sInfo.loadXmlMetaData(pm, RecognitionService.SERVICE_META_DATA)
                    ?: continue
                parser.use { xml ->
                    var eventType = xml.eventType
                    while (eventType != XmlPullParser.END_DOCUMENT) {
                        if (eventType == XmlPullParser.START_TAG &&
                            xml.name == "recognition-service"
                        ) {
                            val rawSettings = xml.getAttributeValue(ANDROID_XML_NS, "settingsActivity")
                                ?: xml.getAttributeValue(null, "settingsActivity")
                            val trimmed = rawSettings?.trim().orEmpty()
                            if (trimmed.isNotEmpty()) {
                                val className = if (trimmed.startsWith(".")) {
                                    "${sInfo.packageName}$trimmed"
                                } else if (!trimmed.contains(".")) {
                                    "${sInfo.packageName}.$trimmed"
                                } else {
                                    trimmed
                                }
                                discovered.add(ComponentName(sInfo.packageName, className))
                            }
                        }
                        eventType = xml.next()
                    }
                }
            } catch (_: Exception) {
                // Ignore malformed service XML metadata.
            }
        }
        return discovered.toList()
    }

    private fun launchSystemTtsInstall(): Boolean {
        return tryStartSettingsIntents(
            listOf(
                Intent(TextToSpeech.Engine.ACTION_INSTALL_TTS_DATA),
                Intent("com.android.settings.TTS_SETTINGS"),
                Intent(Settings.ACTION_SETTINGS),
            ),
        )
    }

    private fun launchSystemTtsSettings(): Boolean {
        return tryStartSettingsIntents(
            listOf(
                Intent("com.android.settings.TTS_SETTINGS"),
                Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS),
                Intent(Settings.ACTION_SETTINGS),
            ),
        )
    }

    private fun launchSystemSttSettings(requestedLocale: String = ""): Boolean {
        val effectiveLocale = if (requestedLocale.isNotEmpty() && requestedLocale != "auto") {
            requestedLocale
        } else {
            Locale.getDefault().toLanguageTag().takeIf { it != "und" } ?: "en-US"
        }

        val candidates = ArrayList<Intent>()

        candidates.add(Intent("com.google.android.speech.embedded.MANAGE_LANGUAGES"))
        candidates.add(
            Intent(Intent.ACTION_MAIN).setComponent(
                ComponentName(
                    "com.google.android.googlequicksearchbox",
                    "com.google.android.voicesearch.greco3.languagepack.InstallActivity",
                ),
            ),
        )
        candidates.add(
            Intent(Intent.ACTION_MAIN).setComponent(
                ComponentName(
                    "com.google.android.googlequicksearchbox",
                    "com.google.android.apps.gsa.settingsui.VoiceSearchPreferences",
                ),
            ),
        )
        candidates.add(
            Intent("com.google.recognition.action.DOWNLOAD_LANGUAGE").apply {
                setPackage("com.google.android.tts")
                addCategory(Intent.CATEGORY_DEFAULT)
                putExtra("calling_package", appContext.packageName)
                putExtra("com.google.recognition.extra.LANGUAGE", effectiveLocale)
            },
        )

        for (comp in discoverRecognitionSettingsComponents()) {
            if (comp.className.endsWith(".DownloadActivity") ||
                comp.className.endsWith("DownloadActivity")
            ) {
                continue
            }
            candidates.add(Intent(Intent.ACTION_MAIN).setComponent(comp))
        }

        candidates.add(Intent("android.settings.LANGUAGE_SETTINGS"))
        candidates.add(Intent(Settings.ACTION_LOCALE_SETTINGS))
        candidates.add(Intent(Settings.ACTION_SETTINGS))

        return tryStartSettingsIntents(candidates, requireResolved = true) ||
            tryStartSettingsIntents(candidates, requireResolved = false)
    }

    private fun handleTriggerSttModelDownload(call: MethodCall, result: MethodChannel.Result) {
        val locale = call.argument<String>("locale")?.trim().orEmpty()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(false)
            return
        }

        val effectiveLocale = if (locale.isNotEmpty() && locale != "auto") {
            locale
        } else {
            Locale.getDefault().toLanguageTag().takeIf { it != "und" } ?: "en-US"
        }

        mainHandler.post {
            try {
                val recognizer = if (SpeechRecognizer.isOnDeviceRecognitionAvailable(activity)) {
                    SpeechRecognizer.createOnDeviceSpeechRecognizer(activity)
                } else {
                    val systemComp = SpeechCoreManager.resolveSystemRecognitionService(appContext)
                    if (systemComp != null) {
                        SpeechRecognizer.createSpeechRecognizer(activity, systemComp)
                    } else if (!SpeechCoreManager.isDefaultRecognizerSelf(appContext) &&
                        SpeechRecognizer.isRecognitionAvailable(activity)
                    ) {
                        SpeechRecognizer.createSpeechRecognizer(activity)
                    } else {
                        null
                    }
                }

                if (recognizer == null) {
                    result.success(false)
                    return@post
                }

                val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE, effectiveLocale)
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, effectiveLocale)
                }

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    recognizer.triggerModelDownload(
                        intent,
                        ioExecutor,
                        object : ModelDownloadListener {
                            override fun onProgress(completedPercent: Int) {
                                emitEvent(
                                    mapOf(
                                        "type" to "stt_model_download",
                                        "locale" to effectiveLocale,
                                        "status" to "progress",
                                        "progress" to completedPercent,
                                    ),
                                )
                            }

                            override fun onSuccess() {
                                emitEvent(
                                    mapOf(
                                        "type" to "stt_model_download",
                                        "locale" to effectiveLocale,
                                        "status" to "success",
                                    ),
                                )
                                mainHandler.post { runCatching { recognizer.destroy() } }
                            }

                            override fun onScheduled() {
                                emitEvent(
                                    mapOf(
                                        "type" to "stt_model_download",
                                        "locale" to effectiveLocale,
                                        "status" to "scheduled",
                                    ),
                                )
                                mainHandler.post { runCatching { recognizer.destroy() } }
                            }

                            override fun onError(error: Int) {
                                emitEvent(
                                    mapOf(
                                        "type" to "stt_model_download",
                                        "locale" to effectiveLocale,
                                        "status" to "error",
                                        "code" to error,
                                    ),
                                )
                                mainHandler.post { runCatching { recognizer.destroy() } }
                            }
                        },
                    )
                } else {
                    recognizer.triggerModelDownload(intent)
                    emitEvent(
                        mapOf(
                            "type" to "stt_model_download",
                            "locale" to effectiveLocale,
                            "status" to "scheduled",
                        ),
                    )
                    mainHandler.postDelayed({ runCatching { recognizer.destroy() } }, 1500)
                }
                result.success(true)
            } catch (_: Exception) {
                result.success(false)
            }
        }
    }

    private fun launchAppSettings(): Boolean {
        return try {
            val intent = Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:${appContext.packageName}"),
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            appContext.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun launchPaios(): Boolean {
        return try {
            val launchIntent = appContext.packageManager.getLaunchIntentForPackage(PAIOS_PACKAGE)
            if (launchIntent != null) {
                launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                appContext.startActivity(launchIntent)
                true
            } else {
                false
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun mapRecognitionError(code: Int): String = when (code) {
        SpeechRecognizer.ERROR_AUDIO -> "Audio recording error"
        SpeechRecognizer.ERROR_CLIENT -> "Client recognition error"
        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "Microphone permission required"
        SpeechRecognizer.ERROR_NETWORK -> "Network error"
        SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "Network timeout"
        SpeechRecognizer.ERROR_NO_MATCH -> "No speech recognized"
        SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "Speech recognizer busy"
        SpeechRecognizer.ERROR_SERVER -> "Recognition service error"
        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "No speech input detected"
        ERROR_SERVER_DISCONNECTED -> "Recognition service disconnected"
        ERROR_LANGUAGE_NOT_SUPPORTED -> "Language not supported"
        ERROR_LANGUAGE_UNAVAILABLE -> "Offline language pack unavailable"
        else -> "Recognition error ($code)"
    }

    fun dispose() {
        SpeechCoreManager.removeTtsEventListener(this)
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        ioExecutor.shutdownNow()
        mainHandler.post {
            listeningSessionId++
            cancelReadyWatchdog()
            if (activeBackend == RecognizerBackend.TINY_ASR) {
                TinyAsrEngine.cancelListening()
            }
            activeBackend = null
            speechRecognizer?.destroy()
            speechRecognizer = null
        }
    }
}
