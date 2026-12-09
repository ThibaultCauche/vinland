package com.example.vinland

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray

/**
 * Boite d'arrivee des textes partages a Vinland depuis une autre app
 * (lien d'une video TikTok). ShareReceiverActivity y depose le texte sans
 * ouvrir l'app : l'utilisateur reste dans TikTok. Le code Dart
 * (lib/services/tiktok/shared_text_inbox.dart) vient les chercher au
 * demarrage, au retour au premier plan, ou tout de suite si l'app tourne
 * deja (signal "pendingChanged").
 *
 * Stockage dans des SharedPreferences a part : rien n'est perdu si l'app
 * n'est pas lancee au moment du partage.
 */
object SharedTextInbox {
    private const val TAG = "SharedTextInbox"
    private const val CHANNEL = "vinland/shared_inbox"
    private const val PREFS = "vinland_shared_inbox"
    private const val KEY = "pending"

    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null

    fun registerWith(engine: FlutterEngine, context: Context) {
        val appContext = context.applicationContext
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "takePending" -> result.success(take(appContext))
                    else -> result.notImplemented()
                }
            }
        }
    }

    @Synchronized
    fun add(context: Context, text: String) {
        val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val list = try {
            JSONArray(prefs.getString(KEY, null) ?: "[]")
        } catch (e: Exception) {
            JSONArray()
        }
        list.put(text)
        prefs.edit().putString(KEY, list.toString()).apply()
        main.post {
            try {
                channel?.invokeMethod("pendingChanged", null)
            } catch (e: Exception) {
                Log.w(TAG, "App pas prete, le partage sera lu plus tard: $e")
            }
        }
    }

    @Synchronized
    private fun take(context: Context): List<String> {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val list = try {
            JSONArray(prefs.getString(KEY, null) ?: "[]")
        } catch (e: Exception) {
            JSONArray()
        }
        prefs.edit().remove(KEY).apply()
        return (0 until list.length()).map { list.optString(it) }.filter { it.isNotBlank() }
    }
}
