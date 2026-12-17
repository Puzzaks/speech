package page.puzzak.speech

import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognitionService
import android.speech.RecognitionSupport
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.annotation.RequiresApi
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/**
 * M3x / Android [RecognitionService] entry point for Speech Services (`page.puzzak.speech`).
 *
 * Allows sibling M3x apps (such as PAIOS `page.puzzak.paios`) to bind via:
 * `SpeechRecognizer.createSpeechRecognizer(context, ComponentName("page.puzzak.speech", "page.puzzak.speech.TinyAsrRecognitionService"))`
 *
 * Reads persisted Speech Services preferences (`FlutterSharedPreferences`) when the caller does
 * not specify an explicit `EXTRA_LANGUAGE`. When TinyASR native inference and a matching
 * local Whisper model are available, runs local TinyASR recognition directly; otherwise
 * delegates safely to Android's on-device or external system recognizer without self-recursion.
 */
class TinyAsrRecognitionService : RecognitionService() {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val sessionCounter = AtomicInteger(0)

    private var delegateRecognizer: SpeechRecognizer? = null

    @Volatile
    private var activeTinyAsr = false

    override fun onCreate() {
        super.onCreate()
        SpeechCoreManager.init(applicationContext)
    }

    override fun onStartListening(recognizerIntent: Intent?, listener: Callback?) {
        if (listener == null) return
        val sessionId = sessionCounter.incrementAndGet()

        ioExecutor.execute {
            val settings = SpeechCoreManager.readSettings(applicationContext)
            val callerLocale = recognizerIntent
                ?.getStringExtra(RecognizerIntent.EXTRA_LANGUAGE)
                ?.trim()
                .orEmpty()
            val callerPreferOffline = recognizerIntent
                ?.getBooleanExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                ?: true
            val partialResults = recognizerIntent
                ?.getBooleanExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                ?: true

            var resolvedLocale = when {
                callerLocale.isNotEmpty() && !callerLocale.equals("auto", ignoreCase = true) ->
                    callerLocale
                settings.sttLocale.isNotEmpty() && !settings.sttLocale.equals("auto", ignoreCase = true) ->
                    settings.sttLocale
                else ->
                    Locale.getDefault().toLanguageTag().takeIf { it != "und" } ?: "en-US"
            }

            val modelsDir = SpeechCoreManager.ensureTinyAsrDir(applicationContext)
            val canUseTinyAsr = TinyAsrEngine.isNativeAvailable() &&
                TinyAsrEngine.hasModelForLocale(modelsDir, resolvedLocale)

            if (canUseTinyAsr) {
                val vadSensitivity = SpeechCoreManager.getVadSensitivity(applicationContext)
                mainHandler.post {
                    if (sessionCounter.get() != sessionId) return@post
                    startTinyAsrOnMain(
                        sessionId = sessionId,
                        sourceIntent = recognizerIntent,
                        resolvedLocale = resolvedLocale,
                        partialResults = partialResults,
                        vadSensitivity = vadSensitivity,
                        listener = listener,
                    )
                }
                return@execute
            }

            var isOfflineInstalled =
                SpeechCoreManager.isLocaleInstalledOfflineSync(applicationContext, resolvedLocale)

            // If caller left language automatic, offline wasn't found for OS locale, and
            // fallback_to_english is enabled, prefer offline English if installed and on-device is requested.
            if (!isOfflineInstalled &&
                callerLocale.isEmpty() &&
                settings.sttLocale.equals("auto", ignoreCase = true) &&
                settings.fallbackToEnglish &&
                SpeechCoreManager.isLocaleInstalledOfflineSync(applicationContext, "en-US")
            ) {
                resolvedLocale = "en-US"
                isOfflineInstalled = true
            }

            val useOnDevice = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                callerPreferOffline &&
                isOfflineInstalled &&
                SpeechRecognizer.isOnDeviceRecognitionAvailable(applicationContext)

            mainHandler.post {
                if (sessionCounter.get() != sessionId) return@post
                startDelegateOnMain(
                    sessionId = sessionId,
                    sourceIntent = recognizerIntent,
                    resolvedLocale = resolvedLocale,
                    useOnDevice = useOnDevice,
                    listener = listener,
                )
            }
        }
    }

    private fun startTinyAsrOnMain(
        sessionId: Int,
        sourceIntent: Intent?,
        resolvedLocale: String,
        partialResults: Boolean,
        vadSensitivity: String,
        listener: Callback,
    ) {
        try {
            if (activeTinyAsr) {
                TinyAsrEngine.cancelListening()
                activeTinyAsr = false
            }
            delegateRecognizer?.destroy()
            delegateRecognizer = null

            val modelsDir = SpeechCoreManager.ensureTinyAsrDir(applicationContext)
            activeTinyAsr = true
            val started = TinyAsrEngine.startListening(
                context = applicationContext,
                modelsDir = modelsDir,
                localeTag = resolvedLocale,
                partialResults = partialResults,
                vadSensitivity = vadSensitivity,
                listener = object : TinyAsrListener {
                    private fun isCurrentSession(): Boolean = sessionCounter.get() == sessionId

                    override fun onReady(engineInfo: String) {
                        if (isCurrentSession()) {
                            runCatching { listener.readyForSpeech(Bundle()) }
                        }
                    }

                    override fun onBeginningOfSpeech() {
                        if (isCurrentSession()) {
                            runCatching { listener.beginningOfSpeech() }
                        }
                    }

                    override fun onRmsChanged(rmsdB: Float) {
                        if (isCurrentSession()) {
                            runCatching { listener.rmsChanged(rmsdB) }
                        }
                    }

                    override fun onPartialResult(text: String) {
                        if (isCurrentSession()) {
                            val bundle = Bundle().apply {
                                putStringArrayList(
                                    SpeechRecognizer.RESULTS_RECOGNITION,
                                    arrayListOf(text),
                                )
                            }
                            runCatching { listener.partialResults(bundle) }
                        }
                    }

                    override fun onEndOfSpeech() {
                        if (isCurrentSession()) {
                            runCatching { listener.endOfSpeech() }
                        }
                    }

                    override fun onFinalResult(text: String) {
                        if (isCurrentSession()) {
                            activeTinyAsr = false
                            val bundle = Bundle().apply {
                                putStringArrayList(
                                    SpeechRecognizer.RESULTS_RECOGNITION,
                                    arrayListOf(text),
                                )
                            }
                            runCatching { listener.results(bundle) }
                        }
                    }

                    override fun onError(code: Int, message: String) {
                        if (isCurrentSession()) {
                            activeTinyAsr = false
                            runCatching { listener.error(code) }
                        }
                    }
                },
            )
            if (!started) {
                activeTinyAsr = false
                startDelegateOnMain(
                    sessionId = sessionId,
                    sourceIntent = sourceIntent,
                    resolvedLocale = resolvedLocale,
                    useOnDevice = false,
                    listener = listener,
                )
            }
        } catch (_: Exception) {
            activeTinyAsr = false
            runCatching { listener.error(SpeechRecognizer.ERROR_CLIENT) }
        }
    }

    private fun startDelegateOnMain(
        sessionId: Int,
        sourceIntent: Intent?,
        resolvedLocale: String,
        useOnDevice: Boolean,
        listener: Callback,
    ) {
        try {
            if (activeTinyAsr) {
                TinyAsrEngine.cancelListening()
                activeTinyAsr = false
            }
            delegateRecognizer?.destroy()
            delegateRecognizer = null

            val recognizer = if (useOnDevice && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                SpeechRecognizer.createOnDeviceSpeechRecognizer(applicationContext)
            } else {
                val systemComp = SpeechCoreManager.resolveSystemRecognitionService(applicationContext)
                if (systemComp != null) {
                    SpeechRecognizer.createSpeechRecognizer(applicationContext, systemComp)
                } else if (!SpeechCoreManager.isDefaultRecognizerSelf(applicationContext) &&
                    SpeechRecognizer.isRecognitionAvailable(applicationContext)
                ) {
                    SpeechRecognizer.createSpeechRecognizer(applicationContext)
                } else {
                    null
                }
            }

            if (recognizer == null) {
                runCatching { listener.error(SpeechRecognizer.ERROR_CLIENT) }
                return
            }

            delegateRecognizer = recognizer
            recognizer.setRecognitionListener(object : RecognitionListener {
                private fun isCurrentSession(): Boolean = sessionCounter.get() == sessionId

                override fun onReadyForSpeech(params: Bundle?) {
                    if (isCurrentSession()) {
                        runCatching { listener.readyForSpeech(params ?: Bundle.EMPTY) }
                    }
                }

                override fun onBeginningOfSpeech() {
                    if (isCurrentSession()) {
                        runCatching { listener.beginningOfSpeech() }
                    }
                }

                override fun onRmsChanged(rmsdB: Float) {
                    if (isCurrentSession()) {
                        runCatching { listener.rmsChanged(rmsdB) }
                    }
                }

                override fun onBufferReceived(buffer: ByteArray?) {
                    if (buffer != null && isCurrentSession()) {
                        runCatching { listener.bufferReceived(buffer) }
                    }
                }

                override fun onEndOfSpeech() {
                    if (isCurrentSession()) {
                        runCatching { listener.endOfSpeech() }
                    }
                }

                override fun onError(error: Int) {
                    if (isCurrentSession()) {
                        runCatching { listener.error(error) }
                    }
                }

                override fun onResults(results: Bundle?) {
                    if (isCurrentSession()) {
                        runCatching { listener.results(results ?: Bundle.EMPTY) }
                    }
                }

                override fun onPartialResults(partialResults: Bundle?) {
                    if (isCurrentSession()) {
                        runCatching { listener.partialResults(partialResults ?: Bundle.EMPTY) }
                    }
                }

                override fun onEvent(eventType: Int, params: Bundle?) {}
            })

            val effectiveIntent = Intent(sourceIntent ?: Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)).apply {
                action = RecognizerIntent.ACTION_RECOGNIZE_SPEECH
                putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, applicationContext.packageName)
                if (!hasExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL)) {
                    putExtra(
                        RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                        RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
                    )
                }
                if (!hasExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS)) {
                    putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                }
                putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, useOnDevice)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, resolvedLocale)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, resolvedLocale)
            }
            recognizer.startListening(effectiveIntent)
        } catch (_: Exception) {
            runCatching { listener.error(SpeechRecognizer.ERROR_CLIENT) }
        }
    }

    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    override fun onCheckRecognitionSupport(
        recognizerIntent: Intent,
        supportCallback: SupportCallback,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        ioExecutor.execute {
            try {
                val installed = LinkedHashSet<String>()
                val modelsDir = SpeechCoreManager.ensureTinyAsrDir(applicationContext)
                if (TinyAsrEngine.isNativeAvailable()) {
                    if (TinyAsrEngine.hasModelForLocale(modelsDir, "en-US")) {
                        installed.add("en-US")
                        installed.add("en-GB")
                    }
                    if (TinyAsrEngine.hasModelForLocale(modelsDir, "fr-FR")) {
                        val defaultTag = Locale.getDefault().toLanguageTag()
                        if (defaultTag.isNotEmpty() && defaultTag != "und") {
                            installed.add(defaultTag)
                        }
                        installed.addAll(
                            listOf(
                                "en-US",
                                "de-DE",
                                "es-ES",
                                "fr-FR",
                                "it-IT",
                                "pt-BR",
                                "uk-UA",
                                "pl-PL",
                                "nl-NL",
                                "ja-JP",
                                "ko-KR",
                                "zh-CN",
                            ),
                        )
                    }
                }
                installed.addAll(SpeechCoreManager.cachedInstalledOfflineTags)
                val list = installed.toList()
                val support = RecognitionSupport.Builder()
                    .setInstalledOnDeviceLanguages(list)
                    .setSupportedOnDeviceLanguages(list)
                    .build()
                supportCallback.onSupportResult(support)
            } catch (_: Exception) {
                runCatching { supportCallback.onError(SpeechRecognizer.ERROR_CLIENT) }
            }
        }
    }

    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    override fun onTriggerModelDownload(recognizerIntent: Intent) {
        // TinyASR models are managed inside the Speech Services app UI.
    }

    override fun onStopListening(listener: Callback?) {
        mainHandler.post {
            if (activeTinyAsr) {
                TinyAsrEngine.stopListening()
            } else {
                delegateRecognizer?.stopListening()
            }
        }
    }

    override fun onCancel(listener: Callback?) {
        sessionCounter.incrementAndGet()
        mainHandler.post {
            if (activeTinyAsr) {
                TinyAsrEngine.cancelListening()
                activeTinyAsr = false
            }
            delegateRecognizer?.cancel()
            delegateRecognizer?.destroy()
            delegateRecognizer = null
        }
    }

    override fun onDestroy() {
        sessionCounter.incrementAndGet()
        ioExecutor.shutdownNow()
        mainHandler.post {
            if (activeTinyAsr) {
                TinyAsrEngine.cancelListening()
                activeTinyAsr = false
            }
            delegateRecognizer?.destroy()
            delegateRecognizer = null
        }
        super.onDestroy()
    }
}
