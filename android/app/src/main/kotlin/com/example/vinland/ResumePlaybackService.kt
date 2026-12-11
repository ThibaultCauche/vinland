package com.example.vinland

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import com.ryanheise.audioservice.AudioServicePlugin
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel

private const val CHANNEL_ID = "vinland_bt_resume"
private const val NOTIFICATION_ID = 4242

/**
 * Foreground service transitoire, demarre par BluetoothConnectReceiver quand
 * un appareil de confiance se connecte. Android exige un foreground service
 * actif pendant les quelques secondes ou l'app demarre et charge le titre ;
 * il se retire des que le service de lecture d'audio_service a pris le
 * relai (notification de lecture normale).
 *
 * Il demarre l'app elle-meme (main(), sans ecran), sur l'engine partage
 * d'audio_service. Avant (jusqu'a la 2.4.1), il lancait un second engine
 * a part (bluetoothResumeMain) : audio_service en demarrait alors un
 * troisieme pour son propre service, la lecture partait sur le mauvais, et
 * ce service detruisait le sien au bout de 5 s. Resultat : la notification
 * « Reprise de la lecture » s'affichait puis rien (retour utilisateur,
 * 2026-12-11).
 */
class ResumePlaybackService : Service() {
    private val handler = Handler(Looper.getMainLooper())

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForeground(NOTIFICATION_ID, buildNotification())
        BluetoothTrustedDevices.onResumeDone = { ok ->
            handler.post {
                handler.removeCallbacksAndMessages(null)
                // Laisse quelques secondes au service d'audio_service pour
                // prendre le relai avant de retirer le notre.
                handler.postDelayed({ stopSelfSafely() }, if (ok) 5_000L else 0L)
            }
        }
        startResume()
        // Filet de securite : NAS injoignable, app qui plante... ne pas
        // rester en foreground indefiniment.
        handler.postDelayed({ stopSelfSafely() }, 30_000)
        return START_NOT_STICKY
    }

    private fun buildNotification(): Notification {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            val channel = NotificationChannel(
                CHANNEL_ID, "Reprise automatique", NotificationManager.IMPORTANCE_LOW
            )
            manager.createNotificationChannel(channel)
        }
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("Vinland")
            .setContentText("Reprise de la lecture...")
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setOngoing(true)
            .build()
    }

    private fun startResume() {
        val alreadyRunning = FlutterEngineCache.getInstance()
            .get(AudioServicePlugin.getFlutterEngineId()) != null
        BluetoothTrustedDevices.pendingResume = true
        // Cree l'engine et lance main() s'il n'existe pas encore (app fermee
        // ou tuee par Android), sinon renvoie celui qui tourne deja.
        val engine = AudioServicePlugin.getFlutterEngine(applicationContext)
        VinlandChannels.registerAll(engine, applicationContext)
        if (alreadyRunning) {
            // L'app tourne deja : AppState a deja lu le drapeau au demarrage,
            // on le previent directement.
            MethodChannel(engine.dartExecutor.binaryMessenger, "vinland/bluetooth_devices")
                .invokeMethod("trustedDeviceConnected", null)
        }
    }

    private fun stopSelfSafely() {
        handler.removeCallbacksAndMessages(null)
        BluetoothTrustedDevices.onResumeDone = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        BluetoothTrustedDevices.onResumeDone = null
        super.onDestroy()
    }
}
