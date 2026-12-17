package page.puzzak.speech

import android.app.Application

/**
 * Initializes [SpeechCoreManager] and registers the headless M3x Mesh handler
 * at process creation so PAIOS can call Speech Services even when no UI Activity
 * is running.
 */
class SpeechApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        SpeechCoreManager.init(this)
    }
}
