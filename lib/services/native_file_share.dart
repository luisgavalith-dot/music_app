import 'package:flutter/services.dart';

/// Shares a file as a plain document (application/octet-stream) via a native
/// ACTION_SEND intent served by [ShareDocumentProvider], which always reports
/// a generic MIME type. WhatsApp classifies attachments by the MIME reported
/// by the content provider — share_plus's FileProvider reports the extension
/// MIME (.m4a -> audio/mp4), so songs arrived as audio notes instead of files.
class NativeFileShare {
  static const _channel = MethodChannel('com.lxmw.musicapp/share');

  /// Shares [path] as a document with a friendly [text] caption.
  /// Throws [PlatformException] on failure (e.g. file missing).
  static Future<void> shareFile(String path, {String? text}) async {
    await _channel.invokeMethod<void>('shareFile', {
      'path': path,
      'text': text,
    });
  }
}
