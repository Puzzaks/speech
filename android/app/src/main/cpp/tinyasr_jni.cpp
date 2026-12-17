#include <jni.h>
#include <android/log.h>
#include "whisper.h"

#include <algorithm>
#include <atomic>
#include <cctype>
#include <string>

#define LOG_TAG "TinyAsrJNI"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, LOG_TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

namespace {

std::atomic<bool> g_abort_requested{false};

bool tinyasr_abort_callback(void * /* user_data */) {
    return g_abort_requested.load(std::memory_order_relaxed);
}

std::string trim_whitespace(const std::string & input) {
    const auto first = std::find_if_not(input.begin(), input.end(), [](unsigned char ch) {
        return std::isspace(ch) != 0;
    });
    if (first == input.end()) {
        return "";
    }
    const auto last = std::find_if_not(input.rbegin(), input.rend(), [](unsigned char ch) {
        return std::isspace(ch) != 0;
    }).base();
    return std::string(first, last);
}

std::string to_lower_ascii(const std::string & input) {
    std::string out = input;
    std::transform(out.begin(), out.end(), out.begin(), [](unsigned char ch) {
        return static_cast<char>(std::tolower(ch));
    });
    return out;
}

std::string extract_base_language(const std::string & locale) {
    std::string trimmed = trim_whitespace(locale);
    if (trimmed.empty()) {
        return "";
    }
    const auto sep = trimmed.find_first_of("-_");
    std::string base = (sep == std::string::npos) ? trimmed : trimmed.substr(0, sep);
    return to_lower_ascii(base);
}

bool is_non_speech_artifact(const std::string & trimmed) {
    if (trimmed.empty()) {
        return true;
    }

    // If the entire output is a single bracketed [...] or parenthesized (...) tag
    // (e.g., [BLANK_AUDIO], [MUSIC], (silence), (applause), [inaudible]).
    const char front = trimmed.front();
    const char back = trimmed.back();
    if ((front == '[' && back == ']') || (front == '(' && back == ')')) {
        const char close_ch = (front == '[') ? ']' : ')';
        // Ensure there's no spoken text between multiple tags
        if (trimmed.find(close_ch) == trimmed.size() - 1) {
            return true;
        }
    }

    const std::string lower = to_lower_ascii(trimmed);
    static const char * kKnownArtifacts[] = {
        "[blank_audio]",
        "(blank audio)",
        "(silence)",
        "[silence]",
        "[music]",
        "(music)",
        "[applause]",
        "(applause)",
        "[laughter]",
        "(laughter)",
        "[inaudible]",
        "(inaudible)",
        "[no speech]",
        "(no speech)",
        "[background noise]",
        "(background noise)"
    };
    for (const char * artifact : kKnownArtifacts) {
        if (lower == artifact) {
            return true;
        }
    }

    return false;
}

} // namespace

extern "C" {

JNIEXPORT jlong JNICALL
Java_page_puzzak_speech_TinyAsrNative_nativeInitContext(
        JNIEnv * env,
        jobject /* thiz */,
        jstring modelPath) {
    if (modelPath == nullptr) {
        LOGE("nativeInitContext called with null modelPath");
        return 0;
    }

    const char * path = env->GetStringUTFChars(modelPath, nullptr);
    if (path == nullptr) {
        LOGE("Failed to extract modelPath UTF chars");
        return 0;
    }

    whisper_context_params cparams = whisper_context_default_params();
    cparams.use_gpu = false;

    whisper_context * ctx = whisper_init_from_file_with_params(path, cparams);
    if (ctx == nullptr) {
        LOGE("whisper_init_from_file_with_params failed for %s", path);
    } else {
        LOGI("Loaded whisper model: %s (multilingual=%d)", path, whisper_is_multilingual(ctx));
    }

    env->ReleaseStringUTFChars(modelPath, path);
    return reinterpret_cast<jlong>(ctx);
}

JNIEXPORT void JNICALL
Java_page_puzzak_speech_TinyAsrNative_nativeFreeContext(
        JNIEnv * /* env */,
        jobject /* thiz */,
        jlong contextPtr) {
    if (contextPtr == 0) {
        return;
    }
    auto * ctx = reinterpret_cast<whisper_context *>(contextPtr);
    whisper_free(ctx);
    LOGI("Freed whisper context");
}

JNIEXPORT void JNICALL
Java_page_puzzak_speech_TinyAsrNative_nativeRequestAbort(
        JNIEnv * /* env */,
        jobject /* thiz */) {
    g_abort_requested.store(true, std::memory_order_relaxed);
}

JNIEXPORT void JNICALL
Java_page_puzzak_speech_TinyAsrNative_nativeResetAbort(
        JNIEnv * /* env */,
        jobject /* thiz */) {
    g_abort_requested.store(false, std::memory_order_relaxed);
}

JNIEXPORT jstring JNICALL
Java_page_puzzak_speech_TinyAsrNative_nativeTranscribe(
        JNIEnv * env,
        jobject /* thiz */,
        jlong contextPtr,
        jfloatArray pcmSamples,
        jstring language,
        jint numThreads) {
    if (contextPtr == 0 || pcmSamples == nullptr) {
        return env->NewStringUTF("");
    }

    const jsize n_samples = env->GetArrayLength(pcmSamples);
    if (n_samples <= 0) {
        return env->NewStringUTF("");
    }

    jfloat * samples = env->GetFloatArrayElements(pcmSamples, nullptr);
    if (samples == nullptr) {
        LOGE("Failed to access PCM float array");
        return env->NewStringUTF("");
    }

    auto * ctx = reinterpret_cast<whisper_context *>(contextPtr);

    whisper_full_params params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.n_threads = numThreads > 0 ? static_cast<int>(numThreads) : 2;
    params.print_realtime = false;
    params.print_progress = false;
    params.print_timestamps = false;
    params.print_special = false;
    params.translate = false;
    params.single_segment = false;
    params.no_context = true;
    params.suppress_blank = true;
    params.suppress_nst = true;
    params.no_timestamps = true;
    params.abort_callback = tinyasr_abort_callback;
    params.abort_callback_user_data = nullptr;

    std::string langStr = "auto";
    if (whisper_is_multilingual(ctx) == 0) {
        langStr = "en";
    } else if (language != nullptr) {
        const char * rawLang = env->GetStringUTFChars(language, nullptr);
        if (rawLang != nullptr) {
            std::string base = extract_base_language(rawLang);
            env->ReleaseStringUTFChars(language, rawLang);
            if (!base.empty() && base != "auto") {
                if (whisper_lang_id(base.c_str()) >= 0) {
                    langStr = base;
                } else {
                    LOGW("Unsupported whisper language '%s', falling back to auto", base.c_str());
                }
            }
        }
    }
    params.language = langStr.c_str();

    const int rc = whisper_full(ctx, params, samples, static_cast<int>(n_samples));
    env->ReleaseFloatArrayElements(pcmSamples, samples, JNI_ABORT);

    if (rc != 0 || g_abort_requested.load(std::memory_order_relaxed)) {
        if (rc != 0) {
            LOGW("whisper_full exited with code %d (aborted=%d)", rc,
                 g_abort_requested.load(std::memory_order_relaxed) ? 1 : 0);
        }
        return env->NewStringUTF("");
    }

    std::string result;
    const int n_segments = whisper_full_n_segments(ctx);
    for (int i = 0; i < n_segments; ++i) {
        const char * seg = whisper_full_get_segment_text(ctx, i);
        if (seg != nullptr) {
            result += seg;
        }
    }

    result = trim_whitespace(result);
    if (is_non_speech_artifact(result)) {
        result.clear();
    }

    return env->NewStringUTF(result.c_str());
}

} // extern "C"
