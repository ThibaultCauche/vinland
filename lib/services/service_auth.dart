/// Identite envoyee aux services maison du NAS (avatars, partages,
/// telechargements, retours) : les memes identifiants Subsonic que pour
/// Navidrome (jeton md5 + sel, ou cle d'API), que chaque service fait
/// verifier par Navidrome (voir services/*/navidrome_auth.py).
///
/// Remplace les cles partagees X-Api-Key compilees dans l'app : l'APK et le
/// zip Windows etant publics sur GitHub, n'importe qui pouvait les lire et
/// agir au nom de n'importe qui (lire la boite de partages d'un autre,
/// changer sa photo, lancer la suppression de la bibliotheque). Le mot de
/// passe ne quitte jamais l'appareil.
class ServiceAuth {
  ServiceAuth._();

  /// Branche par NavidromeService (voir NavidromeService.authParams) :
  /// parametres de la session en cours, ou null tant que personne n'est
  /// connecte.
  static Map<String, String>? Function() paramsProvider = () => null;

  /// En-tetes a ajouter a chaque appel d'un service maison. Vide tant que
  /// personne n'est connecte (le service repondra 401).
  static Map<String, String> headers() =>
      headersFor(paramsProvider() ?? const {});

  static Map<String, String> headersFor(Map<String, String> params) {
    final apiKey = params['apiKey'];
    if (apiKey != null && apiKey.isNotEmpty) {
      return {'X-Subsonic-ApiKey': apiKey};
    }
    final user = params['u'];
    final token = params['t'];
    final salt = params['s'];
    if (user == null || token == null || salt == null) return const {};
    return {
      // Encode : un en-tete HTTP ne porte que de l'ASCII, un pseudo peut
      // contenir des accents. Le service le decode.
      'X-Subsonic-User': Uri.encodeComponent(user),
      'X-Subsonic-Token': token,
      'X-Subsonic-Salt': salt,
    };
  }
}
