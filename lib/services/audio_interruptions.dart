import 'dart:async';

import 'package:audio_session/audio_session.dart';

/// Ce que fait la musique quand une autre app parle (GPS, appli de
/// musculation, appel...) : Android previent Vinland, qui baisse le son le
/// temps de l'annonce, ou se met en pause pour un appel.
///
/// just_audio le gerait seul jusqu'ici, mais pour une app de musique il
/// ne baisse rien quand le GPS demande a « passer devant » (il ne le fait
/// que pour les jeux) : seule la baisse automatique d'Android, legere,
/// s'appliquait, et la voix du GPS restait couverte a moto ou a la salle
/// (retour de Thibault). Pire, a la fin de l'annonce il doublait le volume
/// de la platine, ce qui annulait le volume egalise du titre.
class AudioInterruptions {
  AudioInterruptions({
    required this.isPlaying,
    required this.pause,
    required this.resume,
    required this.setDuck,
    this.duckVolume = 0.25,
  });

  final bool Function() isPlaying;
  final void Function() pause;
  final void Function() resume;

  /// Facteur de volume (0..1) applique a la musique : [duckVolume] pendant
  /// une annonce, 1 sinon.
  final void Function(double factor) setDuck;

  /// Volume de la musique pendant une annonce : 0,25 = -12 dB, la voix
  /// passe nettement au-dessus sans couper la musique.
  final double duckVolume;

  bool _pausedByInterruption = false;
  bool _ducked = false;

  bool get ducked => _ducked;

  void onInterruption(AudioInterruptionEvent event) {
    if (event.begin) {
      switch (event.type) {
        case AudioInterruptionType.duck:
          _ducked = true;
          setDuck(duckVolume);
        case AudioInterruptionType.pause:
        case AudioInterruptionType.unknown:
          // Appel, autre lecteur de musique : pause. On ne reprend
          // ensuite que si c'est nous qui avons mis en pause, et pas apres
          // une perte definitive (unknown : une autre app a pris la main).
          if (isPlaying()) {
            pause();
            _pausedByInterruption = event.type == AudioInterruptionType.pause;
          }
      }
    } else {
      switch (event.type) {
        case AudioInterruptionType.duck:
          _ducked = false;
          setDuck(1);
        case AudioInterruptionType.pause:
          if (_pausedByInterruption && !isPlaying()) resume();
          _pausedByInterruption = false;
        case AudioInterruptionType.unknown:
          _pausedByInterruption = false;
      }
      // Par prudence : jamais de musique qui reste baissee.
      if (_ducked && event.type != AudioInterruptionType.duck) {
        _ducked = false;
        setDuck(1);
      }
    }
  }

  /// Casque debranche (ou Bluetooth coupe) : pause, comme avant.
  void onBecomingNoisy() {
    _pausedByInterruption = false;
    if (isPlaying()) pause();
  }

  /// Branche sur la session audio d'Android. La session est declaree
  /// « musique » : Android sait que Vinland doit se baisser (et non se
  /// taire) quand le GPS parle.
  Future<List<StreamSubscription<Object?>>> attach() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
    return [
      session.interruptionEventStream.listen(onInterruption),
      session.becomingNoisyEventStream.listen((_) => onBecomingNoisy()),
    ];
  }
}
