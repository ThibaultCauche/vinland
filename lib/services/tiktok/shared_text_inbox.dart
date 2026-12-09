import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Textes partages a Vinland depuis une autre app (menu « Partager »
/// d'Android), deposes par ShareReceiverActivity sans ouvrir l'app (voir
/// android/.../SharedTextInbox.kt). Rien sur les autres plateformes : sur
/// PC, on colle le lien dans la page « Partagé à Vinland ».
class SharedTextInbox {
  SharedTextInbox() {
    if (isSupported) _channel.setMethodCallHandler(_onCall);
  }

  static const _channel = MethodChannel('vinland/shared_inbox');

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Appele quand un partage arrive pendant que l'app tourne.
  VoidCallback? onPendingChanged;

  Future<dynamic> _onCall(MethodCall call) async {
    if (call.method == 'pendingChanged') onPendingChanged?.call();
  }

  /// Vide la boite et renvoie ce qu'elle contenait.
  Future<List<String>> takePending() async {
    if (!isSupported) return const [];
    try {
      final list = await _channel.invokeListMethod<String>('takePending');
      return list ?? const [];
    } on PlatformException catch (e) {
      debugPrint('[Partage] boite illisible: $e');
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }
}
