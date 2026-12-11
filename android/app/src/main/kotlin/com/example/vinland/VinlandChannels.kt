package com.example.vinland

import android.content.Context
import io.flutter.embedding.engine.FlutterEngine

/**
 * Canaux natifs propres a Vinland, a brancher sur chaque FlutterEngine qui
 * fait tourner main() : celui de l'activite (MainActivity) et celui demarre
 * sans ecran par ResumePlaybackService quand un appareil Bluetooth de
 * confiance se connecte. C'est le meme engine dans les deux cas (celui
 * d'audio_service, voir AudioServicePlugin.getFlutterEngine) : l'appli
 * ouverte ensuite reprend l'engine qui joue deja.
 */
object VinlandChannels {
    fun registerAll(engine: FlutterEngine, context: Context) {
        val appContext = context.applicationContext
        // Marqueur "l'app tourne deja dans ce process".
        io.flutter.embedding.engine.FlutterEngineCache.getInstance()
            .put(MainActivity.MAIN_ENGINE_ID, engine)
        BluetoothTrustedDevices.registerWith(engine, appContext)
        AudioVisualizer.registerWith(engine, appContext)
        SharedTextInbox.registerWith(engine, appContext)
    }
}
