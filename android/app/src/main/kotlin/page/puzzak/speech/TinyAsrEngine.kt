package page.puzzak.speech

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import ai.onnxruntime.TensorInfo
import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.speech.SpeechRecognizer
import android.util.Log
import java.io.File
import java.nio.FloatBuffer
import java.nio.LongBuffer
import java.util.ArrayDeque
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.sqrt

interface TinyAsrListener {
    fun onReady(engineInfo: String)
    fun onBeginningOfSpeech()
    fun onRmsChanged(rmsdB: Float)
    fun onPartialResult(text: String)
    fun onEndOfSpeech()
    fun onFinalResult(text: String)
    fun onError(code: Int, message: String)
}

internal object TinyAsrNative {
    val isLoaded: Boolean = try {
        System.loadLibrary("tinyasr_jni")
        true
    } catch (_: Throwable) {
        false
    }

    external fun nativeInitContext(modelPath: String): Long
    external fun nativeFreeContext(contextPtr: Long)
    external fun nativeTranscribe(
        contextPtr: Long,
        pcmSamples: FloatArray,
        language: String?,
        numThreads: Int,
    ): String
    external fun nativeRequestAbort()
    external fun nativeResetAbort()
}

object TinyAsrEngine {
    private const val TAG = "TinyAsrEngine"

    private const val MIN_MODEL_BYTES = 1_000_000L
    private const val MIN_VAD_BYTES = 100_000L

    private const val MODEL_TINY_EN = "ggml-tiny.en-q5_1.bin"
    private const val MODEL_TINY_MULTI = "ggml-tiny-q5_1.bin"
    private const val MODEL_SILERO_VAD = "silero_vad.onnx"

    private const val SAMPLE_RATE = 16_000
    private const val FRAME_SAMPLES = 512 // 32 ms at 16 kHz
    private const val PRE_ROLL_FRAMES = 10 // ~320 ms pre-roll for VAD trigger
    private const val MANUAL_STOP_MAX_FRAMES = 312 // ~10 s fallback buffer if user taps Stop before VAD triggers
    private const val MAX_UTTERANCE_SAMPLES = SAMPLE_RATE * 30 // 30 seconds
    private const val MIN_UTTERANCE_SAMPLES = 1_600 // 100 ms
    private const val MIN_PARTIAL_SAMPLES = 8_000 // 500 ms

    private const val INITIAL_NO_SPEECH_TIMEOUT_MS = 8_000L
    private const val PARTIAL_DECODE_INTERVAL_MS = 1_400L
    private const val RMS_EMIT_INTERVAL_MS = 50L
    private const val IDLE_UNLOAD_DELAY_MS = 60_000L

    private data class VadConfig(
        val sileroThreshold: Float,
        val rmsThreshold: Float,
        val endSilenceMs: Long,
    )

    private val modelLock = Any()
    private var whisperContextPtr: Long = 0L
    private var loadedModelPath: String? = null

    private val sessionCounter = AtomicLong(0L)
    private val isListening = AtomicBoolean(false)
    private val stopRequested = AtomicBoolean(false)
    private val cancelRequested = AtomicBoolean(false)
    private val partialInFlight = AtomicBoolean(false)

    @Volatile
    private var activeAudioRecord: AudioRecord? = null

    @Volatile
    private var captureThread: Thread? = null

    private val inferenceExecutor: ExecutorService by lazy {
        Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "TinyAsr-Inference").apply { isDaemon = true }
        }
    }

    private val mainHandler: Handler? by lazy {
        try {
            Looper.getMainLooper()?.let { Handler(it) }
        } catch (_: Throwable) {
            null
        }
    }

    private val idleUnloadRunnable = Runnable {
        if (!isListening.get()) {
            unloadModel()
        }
    }

    fun isNativeAvailable(): Boolean = TinyAsrNative.isLoaded

    fun resolveModelFile(modelsDir: File, localeTag: String?): File? {
        val baseLang = normalizeBaseLanguage(localeTag)
        val tinyEn = File(modelsDir, MODEL_TINY_EN)
        val tinyMulti = File(modelsDir, MODEL_TINY_MULTI)

        return when {
            baseLang == "en" -> when {
                isValidFile(tinyEn, MIN_MODEL_BYTES) -> tinyEn
                isValidFile(tinyMulti, MIN_MODEL_BYTES) -> tinyMulti
                else -> null
            }
            baseLang.isNullOrEmpty() || baseLang == "auto" -> when {
                // Auto mode: prefer multilingual model so both English and Ukrainian (and others) auto-detect.
                isValidFile(tinyMulti, MIN_MODEL_BYTES) -> tinyMulti
                isValidFile(tinyEn, MIN_MODEL_BYTES) -> tinyEn
                else -> null
            }
            else -> {
                if (isValidFile(tinyMulti, MIN_MODEL_BYTES)) tinyMulti else null
            }
        }
    }

    fun hasModelForLocale(modelsDir: File, localeTag: String?): Boolean {
        return resolveModelFile(modelsDir, localeTag) != null
    }

    fun isSileroVadAvailable(modelsDir: File): Boolean {
        return isValidFile(File(modelsDir, MODEL_SILERO_VAD), MIN_VAD_BYTES)
    }

    fun startListening(
        context: Context,
        modelsDir: File,
        localeTag: String?,
        partialResults: Boolean,
        vadSensitivity: String,
        listener: TinyAsrListener,
    ): Boolean {
        if (!isNativeAvailable()) {
            postToMain {
                listener.onError(
                    SpeechRecognizer.ERROR_CLIENT,
                    "Native TinyASR library is unavailable.",
                )
            }
            return false
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
            context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED
        ) {
            postToMain {
                listener.onError(
                    SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS,
                    "Microphone permission is required.",
                )
            }
            return false
        }

        val modelFile = resolveModelFile(modelsDir, localeTag)
        if (modelFile == null) {
            postToMain {
                listener.onError(
                    SpeechRecognizer.ERROR_CLIENT,
                    "Speech model is not installed for the requested locale.",
                )
            }
            return false
        }

        if (isListening.get()) {
            cancelListening()
            try {
                captureThread?.join(250L)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
            }
        }

        cancelIdleUnload()
        val sessionId = sessionCounter.incrementAndGet()
        cancelRequested.set(false)
        stopRequested.set(false)
        partialInFlight.set(false)
        isListening.set(true)
        TinyAsrNative.nativeResetAbort()

        val vadConfig = resolveVadConfig(vadSensitivity)
        val vadFile = File(modelsDir, MODEL_SILERO_VAD)
        val useSileroIfPresent = isValidFile(vadFile, MIN_VAD_BYTES)
        val normalizedLang = normalizeBaseLanguage(localeTag)

        val thread = Thread({
            runCaptureSession(
                sessionId = sessionId,
                modelFile = modelFile,
                vadFile = if (useSileroIfPresent) vadFile else null,
                language = normalizedLang,
                partialResults = partialResults,
                vadConfig = vadConfig,
                listener = listener,
            )
        }, "TinyAsr-Capture-$sessionId")
        captureThread = thread
        thread.start()
        return true
    }

    fun stopListening() {
        stopRequested.set(true)
        activeAudioRecord?.let { record ->
            try {
                if (record.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                    record.stop()
                }
            } catch (_: Throwable) {
                // Ignore stop errors if already stopped/released.
            }
        }
    }

    fun cancelListening() {
        sessionCounter.incrementAndGet()
        cancelRequested.set(true)
        stopRequested.set(true)
        isListening.set(false)
        if (TinyAsrNative.isLoaded) {
            TinyAsrNative.nativeRequestAbort()
        }
        activeAudioRecord?.let { record ->
            try {
                if (record.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                    record.stop()
                }
            } catch (_: Throwable) {
                // Ignore stop errors if already stopped/released.
            }
        }
        scheduleIdleUnload()
    }

    fun unloadModel() {
        cancelIdleUnload()
        synchronized(modelLock) {
            if (whisperContextPtr != 0L) {
                if (TinyAsrNative.isLoaded) {
                    TinyAsrNative.nativeFreeContext(whisperContextPtr)
                }
                whisperContextPtr = 0L
                loadedModelPath = null
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun runCaptureSession(
        sessionId: Long,
        modelFile: File,
        vadFile: File?,
        language: String?,
        partialResults: Boolean,
        vadConfig: VadConfig,
        listener: TinyAsrListener,
    ) {
        var audioRecord: AudioRecord? = null
        var sileroVad: SileroVadSession? = null

        try {
            val ctxPtr = ensureModelLoaded(modelFile)
            if (ctxPtr == 0L) {
                if (isSessionActive(sessionId)) {
                    isListening.set(false)
                    postToMain {
                        listener.onError(
                            SpeechRecognizer.ERROR_CLIENT,
                            "Failed to initialize Whisper model: ${modelFile.name}",
                        )
                    }
                }
                return
            }

            if (!isSessionActive(sessionId)) {
                return
            }

            if (vadFile != null) {
                sileroVad = SileroVadSession.tryCreate(vadFile.absolutePath)
            }

            val minBufBytes = AudioRecord.getMinBufferSize(
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            if (minBufBytes <= 0) {
                if (isSessionActive(sessionId)) {
                    isListening.set(false)
                    postToMain {
                        listener.onError(
                            SpeechRecognizer.ERROR_AUDIO,
                            "AudioRecord buffer size query failed ($minBufBytes).",
                        )
                    }
                }
                return
            }

            val bufferBytes = max(minBufBytes, FRAME_SAMPLES * 2 * 8)
            val record = AudioRecord(
                MediaRecorder.AudioSource.VOICE_RECOGNITION,
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                bufferBytes,
            )
            if (record.state != AudioRecord.STATE_INITIALIZED) {
                record.release()
                if (isSessionActive(sessionId)) {
                    isListening.set(false)
                    postToMain {
                        listener.onError(
                            SpeechRecognizer.ERROR_AUDIO,
                            "Unable to initialize AudioRecord.",
                        )
                    }
                }
                return
            }

            audioRecord = record
            activeAudioRecord = record
            record.startRecording()

            val vadLabel = if (sileroVad != null) "Silero VAD" else "RMS VAD"
            val engineInfo = "whisper.cpp (${modelFile.name}, $vadLabel)"
            Log.i(TAG, "Session #$sessionId ready: $engineInfo, lang=${language ?: "auto"}")
            if (isSessionActive(sessionId)) {
                postToMain { listener.onReady(engineInfo) }
            }

            val shortFrame = ShortArray(FRAME_SAMPLES)
            val preRoll = ArrayDeque<FloatArray>(PRE_ROLL_FRAMES + 1)
            val manualStopBuffer = ArrayDeque<FloatArray>(MANUAL_STOP_MAX_FRAMES + 1)
            val utterance = FloatAccumulator(SAMPLE_RATE * 5)

            val sessionStartMs = System.currentTimeMillis()
            var lastRmsEmitMs = 0L
            var lastPartialMs = sessionStartMs
            var lastSpeechMs = sessionStartMs
            var speechStarted = false
            var consecutiveSpeechFrames = 0
            var noiseFloor = 0.005f
            var timedOutNoSpeech = false

            while (isSessionActive(sessionId) && !stopRequested.get()) {
                val read = record.read(shortFrame, 0, FRAME_SAMPLES)
                if (read <= 0) {
                    if (stopRequested.get() || cancelRequested.get()) {
                        break
                    }
                    continue
                }

                val floatFrame = FloatArray(read)
                var sumSquares = 0.0
                for (i in 0 until read) {
                    val sample = shortFrame[i] / 32768.0f
                    floatFrame[i] = sample
                    sumSquares += sample * sample
                }
                val rms = sqrt(sumSquares / read).toFloat()
                val now = System.currentTimeMillis()

                if (now - lastRmsEmitMs >= RMS_EMIT_INTERVAL_MS) {
                    lastRmsEmitMs = now
                    val rmsdB = rmsToAndroidDb(rms)
                    if (isSessionActive(sessionId)) {
                        postToMain { listener.onRmsChanged(rmsdB) }
                    }
                }

                val isSpeechFrame = detectSpeech(
                    sileroVad = sileroVad,
                    frame = floatFrame,
                    rms = rms,
                    noiseFloor = noiseFloor,
                    config = vadConfig,
                )

                if (!speechStarted) {
                    if (!isSpeechFrame) {
                        noiseFloor = noiseFloor * 0.95f + rms * 0.05f
                        consecutiveSpeechFrames = 0
                    } else {
                        consecutiveSpeechFrames++
                    }

                    preRoll.addLast(floatFrame)
                    while (preRoll.size > PRE_ROLL_FRAMES) {
                        preRoll.removeFirst()
                    }
                    manualStopBuffer.addLast(floatFrame)
                    while (manualStopBuffer.size > MANUAL_STOP_MAX_FRAMES) {
                        manualStopBuffer.removeFirst()
                    }

                    if (consecutiveSpeechFrames >= 2) {
                        speechStarted = true
                        lastSpeechMs = now
                        lastPartialMs = now
                        manualStopBuffer.clear()
                        Log.i(TAG, "Session #$sessionId speech_start (rms=${String.format(Locale.US, "%.4f", rms)}, noise=${String.format(Locale.US, "%.4f", noiseFloor)})")
                        while (preRoll.isNotEmpty()) {
                            utterance.append(preRoll.removeFirst())
                        }
                        if (isSessionActive(sessionId)) {
                            postToMain { listener.onBeginningOfSpeech() }
                        }
                    } else if (now - sessionStartMs >= INITIAL_NO_SPEECH_TIMEOUT_MS) {
                        timedOutNoSpeech = true
                        break
                    }
                } else {
                    utterance.append(floatFrame)
                    if (isSpeechFrame) {
                        lastSpeechMs = now
                    } else {
                        noiseFloor = noiseFloor * 0.98f + rms * 0.02f
                    }

                    if (partialResults &&
                        now - lastPartialMs >= PARTIAL_DECODE_INTERVAL_MS &&
                        utterance.size >= MIN_PARTIAL_SAMPLES &&
                        partialInFlight.compareAndSet(false, true)
                    ) {
                        lastPartialMs = now
                        val snapshot = utterance.toFloatArray()
                        schedulePartialTranscription(
                            sessionId = sessionId,
                            samples = snapshot,
                            language = language,
                            listener = listener,
                        )
                    }

                    val silenceElapsed = now - lastSpeechMs
                    if (silenceElapsed >= vadConfig.endSilenceMs ||
                        utterance.size >= MAX_UTTERANCE_SAMPLES
                    ) {
                        break
                    }
                }
            }

            stopAndReleaseAudio(record)
            audioRecord = null
            activeAudioRecord = null

            if (!isSessionActive(sessionId)) {
                return
            }

            if (timedOutNoSpeech && !speechStarted) {
                isListening.set(false)
                scheduleIdleUnload()
                postToMain {
                    listener.onError(
                        SpeechRecognizer.ERROR_NO_MATCH,
                        "No speech detected.",
                    )
                }
                return
            }

            postToMain { listener.onEndOfSpeech() }

            if (!speechStarted && manualStopBuffer.isNotEmpty()) {
                // User manually stopped listening before VAD triggered; transcribe captured audio.
                while (manualStopBuffer.isNotEmpty()) {
                    utterance.append(manualStopBuffer.removeFirst())
                }
            }

            val finalSamples = utterance.toFloatArray()
            Log.i(TAG, "Session #$sessionId end_of_speech: ${finalSamples.size} samples (${finalSamples.size * 1000 / SAMPLE_RATE}ms), speechStarted=$speechStarted")
            scheduleFinalTranscription(
                sessionId = sessionId,
                samples = finalSamples,
                language = language,
                listener = listener,
            )
        } catch (t: Throwable) {
            Log.e(TAG, "Capture session failed", t)
            if (isSessionActive(sessionId)) {
                isListening.set(false)
                scheduleIdleUnload()
                postToMain {
                    listener.onError(
                        SpeechRecognizer.ERROR_AUDIO,
                        t.message ?: "Audio capture error.",
                    )
                }
            }
        } finally {
            stopAndReleaseAudio(audioRecord)
            if (activeAudioRecord === audioRecord) {
                activeAudioRecord = null
            }
            sileroVad?.close()
        }
    }

    private fun schedulePartialTranscription(
        sessionId: Long,
        samples: FloatArray,
        language: String?,
        listener: TinyAsrListener,
    ) {
        inferenceExecutor.execute {
            try {
                if (!isSessionActive(sessionId) || stopRequested.get()) {
                    return@execute
                }
                val t0 = System.currentTimeMillis()
                val text = transcribeLocked(samples, language)
                val elapsed = System.currentTimeMillis() - t0
                Log.i(TAG, "Session #$sessionId final decode in ${elapsed}ms: len=${text.length}")
                if (text.isNotEmpty() && isSessionActive(sessionId) && !stopRequested.get()) {
                    postToMain { listener.onPartialResult(text) }
                }
            } catch (t: Throwable) {
                Log.w(TAG, "Partial transcription failed", t)
            } finally {
                partialInFlight.set(false)
            }
        }
    }

    private fun scheduleFinalTranscription(
        sessionId: Long,
        samples: FloatArray,
        language: String?,
        listener: TinyAsrListener,
    ) {
        inferenceExecutor.execute {
            try {
                if (!isSessionActive(sessionId)) {
                    return@execute
                }
                if (samples.size < MIN_UTTERANCE_SAMPLES) {
                    isListening.set(false)
                    scheduleIdleUnload()
                    postToMain {
                        listener.onError(
                            SpeechRecognizer.ERROR_NO_MATCH,
                            "No speech recognized.",
                        )
                    }
                    return@execute
                }

                val t0 = System.currentTimeMillis()
                val text = transcribeLocked(samples, language)
                val elapsed = System.currentTimeMillis() - t0
                Log.i(TAG, "Session #$sessionId final decode in ${elapsed}ms: len=${text.length}")
                if (!isSessionActive(sessionId)) {
                    return@execute
                }

                isListening.set(false)
                scheduleIdleUnload()

                if (text.isEmpty()) {
                    postToMain {
                        listener.onError(
                            SpeechRecognizer.ERROR_NO_MATCH,
                            "No speech recognized.",
                        )
                    }
                } else {
                    postToMain { listener.onFinalResult(text) }
                }
            } catch (t: Throwable) {
                Log.e(TAG, "Final transcription failed", t)
                if (isSessionActive(sessionId)) {
                    isListening.set(false)
                    scheduleIdleUnload()
                    postToMain {
                        listener.onError(
                            SpeechRecognizer.ERROR_CLIENT,
                            t.message ?: "Transcription failed.",
                        )
                    }
                }
            }
        }
    }

    private fun ensureModelLoaded(modelFile: File): Long {
        synchronized(modelLock) {
            val targetPath = modelFile.absolutePath
            if (whisperContextPtr != 0L && loadedModelPath == targetPath) {
                return whisperContextPtr
            }
            if (whisperContextPtr != 0L) {
                TinyAsrNative.nativeFreeContext(whisperContextPtr)
                whisperContextPtr = 0L
                loadedModelPath = null
            }
            val ptr = TinyAsrNative.nativeInitContext(targetPath)
            if (ptr != 0L) {
                whisperContextPtr = ptr
                loadedModelPath = targetPath
            }
            return ptr
        }
    }

    private fun transcribeLocked(samples: FloatArray, language: String?): String {
        val numThreads = Runtime.getRuntime().availableProcessors().coerceIn(2, 4)
        synchronized(modelLock) {
            if (whisperContextPtr == 0L || cancelRequested.get()) {
                return ""
            }
            return TinyAsrNative.nativeTranscribe(
                contextPtr = whisperContextPtr,
                pcmSamples = samples,
                language = language,
                numThreads = numThreads,
            ).trim()
        }
    }

    private fun detectSpeech(
        sileroVad: SileroVadSession?,
        frame: FloatArray,
        rms: Float,
        noiseFloor: Float,
        config: VadConfig,
    ): Boolean {
        if (sileroVad != null && frame.size == FRAME_SAMPLES) {
            val prob = sileroVad.detect(frame)
            if (prob != null) {
                return prob >= config.sileroThreshold
            }
        }
        val adaptiveThreshold = max(config.rmsThreshold, noiseFloor * 2.5f)
        return rms >= adaptiveThreshold
    }

    private fun resolveVadConfig(vadSensitivity: String): VadConfig {
        return when (vadSensitivity.trim().lowercase(Locale.US)) {
            "low" -> VadConfig(
                sileroThreshold = 0.25f,
                rmsThreshold = 0.008f,
                endSilenceMs = 1_500L,
            )
            "high" -> VadConfig(
                sileroThreshold = 0.45f,
                rmsThreshold = 0.018f,
                endSilenceMs = 550L,
            )
            else -> VadConfig(
                sileroThreshold = 0.35f,
                rmsThreshold = 0.012f,
                endSilenceMs = 900L,
            )
        }
    }

    private fun rmsToAndroidDb(rms: Float): Float {
        val rawDb = if (rms > 1e-6f) (20.0 * log10(rms.toDouble())).toFloat() else -96f
        // Map [-50 dB .. 0 dB] -> [-2 dB .. 12 dB] to match Android SpeechRecognizer RMS range
        return (((rawDb + 50f) * (14f / 50f)) - 2f).coerceIn(-2f, 12f)
    }

    private fun normalizeBaseLanguage(localeTag: String?): String? {
        val trimmed = localeTag?.trim()?.lowercase(Locale.US) ?: return null
        if (trimmed.isEmpty()) return null
        val sep = trimmed.indexOfAny(charArrayOf('-', '_'))
        return if (sep >= 0) trimmed.substring(0, sep) else trimmed
    }

    private fun isValidFile(file: File, minBytes: Long): Boolean {
        return file.isFile && file.length() >= minBytes
    }

    private fun isSessionActive(sessionId: Long): Boolean {
        return sessionCounter.get() == sessionId && !cancelRequested.get()
    }

    private fun stopAndReleaseAudio(record: AudioRecord?) {
        if (record == null) return
        try {
            if (record.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                record.stop()
            }
        } catch (_: Throwable) {
            // Ignore
        }
        try {
            record.release()
        } catch (_: Throwable) {
            // Ignore
        }
    }

    private fun scheduleIdleUnload() {
        mainHandler?.let { handler ->
            handler.removeCallbacks(idleUnloadRunnable)
            handler.postDelayed(idleUnloadRunnable, IDLE_UNLOAD_DELAY_MS)
        }
    }

    private fun cancelIdleUnload() {
        mainHandler?.removeCallbacks(idleUnloadRunnable)
    }

    private fun postToMain(action: () -> Unit) {
        val handler = mainHandler
        if (handler != null) {
            handler.post(action)
        } else {
            action()
        }
    }

    private class FloatAccumulator(initialCapacity: Int) {
        private var buffer = FloatArray(initialCapacity)
        var size: Int = 0
            private set

        fun append(samples: FloatArray) {
            val needed = size + samples.size
            if (needed > buffer.size) {
                val newCap = max(needed, buffer.size * 2)
                buffer = buffer.copyOf(newCap)
            }
            System.arraycopy(samples, 0, buffer, size, samples.size)
            size = needed
        }

        fun toFloatArray(): FloatArray = buffer.copyOf(size)
    }

    private class SileroVadSession private constructor(
        private val env: OrtEnvironment,
        private val session: OrtSession,
        private val srIsScalar: Boolean,
    ) : AutoCloseable {
        private var state = FloatArray(2 * 1 * 128)
        private val context = FloatArray(64) // Silero VAD v5 16 kHz requires 64 context samples
        private val inputWithContext = FloatArray(64 + FRAME_SAMPLES)
        private var failed = false

        fun detect(frame512: FloatArray): Float? {
            if (failed) return null
            var inputTensor: OnnxTensor? = null
            var stateTensor: OnnxTensor? = null
            var srTensor: OnnxTensor? = null
            var result: OrtSession.Result? = null
            return try {
                System.arraycopy(context, 0, inputWithContext, 0, 64)
                System.arraycopy(frame512, 0, inputWithContext, 64, FRAME_SAMPLES)
                System.arraycopy(frame512, FRAME_SAMPLES - 64, context, 0, 64)

                inputTensor = OnnxTensor.createTensor(
                    env,
                    FloatBuffer.wrap(inputWithContext),
                    longArrayOf(1, inputWithContext.size.toLong()),
                )
                stateTensor = OnnxTensor.createTensor(
                    env,
                    FloatBuffer.wrap(state),
                    longArrayOf(2, 1, 128),
                )
                srTensor = if (srIsScalar) {
                    OnnxTensor.createTensor(env, SAMPLE_RATE.toLong())
                } else {
                    OnnxTensor.createTensor(
                        env,
                        LongBuffer.wrap(longArrayOf(SAMPLE_RATE.toLong())),
                        longArrayOf(1),
                    )
                }

                val inputs = mapOf(
                    "input" to inputTensor,
                    "state" to stateTensor,
                    "sr" to srTensor,
                )
                result = session.run(inputs)

                val outVal = result[0].value
                val prob = when (outVal) {
                    is Array<*> -> (outVal.firstOrNull() as? FloatArray)?.firstOrNull()
                    is FloatArray -> outVal.firstOrNull()
                    else -> null
                }

                if (result.size() > 1) {
                    val nextStateVal = result[1].value
                    updateState(nextStateVal)
                }

                prob
            } catch (t: Throwable) {
                Log.w(TAG, "Silero VAD inference failed; falling back to RMS VAD", t)
                failed = true
                null
            } finally {
                try { result?.close() } catch (_: Throwable) {}
                try { inputTensor?.close() } catch (_: Throwable) {}
                try { stateTensor?.close() } catch (_: Throwable) {}
                try { srTensor?.close() } catch (_: Throwable) {}
            }
        }

        private fun updateState(value: Any?) {
            val outer = value as? Array<*> ?: return
            var idx = 0
            for (d0 in outer) {
                val mid = d0 as? Array<*> ?: continue
                for (d1 in mid) {
                    val inner = d1 as? FloatArray ?: continue
                    val copyLen = minOf(inner.size, state.size - idx)
                    if (copyLen > 0) {
                        System.arraycopy(inner, 0, state, idx, copyLen)
                        idx += copyLen
                    }
                }
            }
        }

        override fun close() {
            try {
                session.close()
            } catch (_: Throwable) {
                // Ignore
            }
        }

        companion object {
            fun tryCreate(modelPath: String): SileroVadSession? {
                return try {
                    val env = OrtEnvironment.getEnvironment()
                    val opts = OrtSession.SessionOptions().apply {
                        setIntraOpNumThreads(1)
                        setInterOpNumThreads(1)
                    }
                    val session = opts.use { env.createSession(modelPath, it) }
                    val srInfo = session.inputInfo["sr"]?.info as? TensorInfo
                    val srIsScalar = srInfo != null && srInfo.shape.isEmpty()
                    SileroVadSession(env, session, srIsScalar)
                } catch (t: Throwable) {
                    Log.w(TAG, "Unable to initialize Silero VAD from $modelPath; using RMS VAD", t)
                    null
                }
            }
        }
    }
}
