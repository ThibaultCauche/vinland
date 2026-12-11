import 'package:flutter/services.dart';

class BluetoothDeviceInfo {
  final String name;
  final String address;
  const BluetoothDeviceInfo({required this.name, required this.address});
}

/// Cote Dart du pont natif Android pour la reprise auto au Bluetooth : liste
/// les appareils appaires et lit/ecrit la liste "de confiance" (stockee
/// nativement, relue par BluetoothConnectReceiver sans passer par Dart).
class BluetoothTrustedDevicesService {
  static const _channel = MethodChannel('vinland/bluetooth_devices');

  Future<List<BluetoothDeviceInfo>> getBondedDevices() async {
    final result =
        await _channel.invokeMethod<List<dynamic>>('getBondedDevices') ?? [];
    return result
        .map((e) => BluetoothDeviceInfo(
              name: (e as Map)['name'] as String,
              address: e['address'] as String,
            ))
        .toList();
  }

  Future<Set<String>> getTrustedAddresses() async {
    final result =
        await _channel.invokeMethod<List<dynamic>>('getTrustedDevices') ?? [];
    return result.cast<String>().toSet();
  }

  Future<void> setTrustedAddresses(Set<String> addresses) async {
    await _channel.invokeMethod('setTrustedDevices', addresses.toList());
  }

  /// Appele par ResumePlaybackService (cote natif) quand un appareil de
  /// confiance se connecte alors que l'app tourne deja.
  void onTrustedDeviceConnected(void Function() callback) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'trustedDeviceConnected') callback();
    });
  }

  /// Vrai une seule fois si l'app vient d'etre demarree (sans ecran) par un
  /// appareil Bluetooth de confiance : il faut alors reprendre la lecture.
  Future<bool> consumePendingResume() async {
    try {
      return await _channel.invokeMethod<bool>('consumePendingResume') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Previent le cote natif que la reprise est lancee (ou abandonnee) : il
  /// retire alors sa notification « Reprise de la lecture ».
  Future<void> reportResumeDone(bool started) async {
    try {
      await _channel.invokeMethod('resumeDone', started);
    } on MissingPluginException {
      // Pas de service natif en attente (tests, autre plateforme).
    }
  }
}
