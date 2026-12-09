package com.example.vinland

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.widget.Toast

/**
 * Cible du menu « Partager » d'Android (TikTok, navigateur...). Ne montre
 * rien : depose le texte partage dans SharedTextInbox, affiche un petit
 * message et se ferme aussitot, pour que l'utilisateur continue de
 * scroller. Vinland traite le lien en arriere-plan s'il tourne, sinon a sa
 * prochaine ouverture (page « Partagé à Vinland »).
 */
class ShareReceiverActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val text = if (intent?.action == Intent.ACTION_SEND) {
            intent.getStringExtra(Intent.EXTRA_TEXT)
        } else {
            null
        }
        if (text.isNullOrBlank()) {
            Toast.makeText(this, "Rien à envoyer à Vinland", Toast.LENGTH_SHORT).show()
        } else {
            SharedTextInbox.add(this, text)
            Toast.makeText(this, "Envoyé à Vinland 🎵", Toast.LENGTH_SHORT).show()
        }
        finish()
    }
}
