package com.lxmw.musicapp

import android.net.Uri
import androidx.core.content.FileProvider

/**
 * FileProvider that always reports a generic MIME type.
 *
 * The stock FileProvider infers the MIME from the file extension
 * (.m4a -> "audio/mp4"), and WhatsApp queries the provider instead of
 * trusting the share intent's type — so songs arrived as audio notes.
 * Reporting "application/octet-stream" makes messengers treat the file
 * as a plain document.
 */
class ShareDocumentProvider : FileProvider() {
    override fun getType(uri: Uri): String = "application/octet-stream"
}
