import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vinland/services/audio_interruptions.dart';

void main() {
  late bool playing;
  late List<String> log;
  late AudioInterruptions handler;

  setUp(() {
    playing = true;
    log = [];
    handler = AudioInterruptions(
      isPlaying: () => playing,
      pause: () {
        playing = false;
        log.add('pause');
      },
      resume: () {
        playing = true;
        log.add('play');
      },
      setDuck: (f) => log.add('duck $f'),
    );
  });

  AudioInterruptionEvent begin(AudioInterruptionType t) =>
      AudioInterruptionEvent(true, t);
  AudioInterruptionEvent end(AudioInterruptionType t) =>
      AudioInterruptionEvent(false, t);

  test('le GPS qui parle baisse la musique sans la couper, puis la remonte',
      () {
    handler.onInterruption(begin(AudioInterruptionType.duck));
    expect(log, ['duck 0.25']);
    expect(playing, isTrue);

    handler.onInterruption(end(AudioInterruptionType.duck));
    expect(log, ['duck 0.25', 'duck 1.0']);
  });

  test('un appel met en pause et la musique reprend apres', () {
    handler.onInterruption(begin(AudioInterruptionType.pause));
    expect(log, ['pause']);
    handler.onInterruption(end(AudioInterruptionType.pause));
    expect(log, ['pause', 'play']);
  });

  test('pas de reprise si la musique etait deja en pause', () {
    playing = false;
    handler.onInterruption(begin(AudioInterruptionType.pause));
    handler.onInterruption(end(AudioInterruptionType.pause));
    expect(log, isEmpty);
  });

  test('une autre app de musique qui prend la main : pause sans reprise', () {
    handler.onInterruption(begin(AudioInterruptionType.unknown));
    handler.onInterruption(end(AudioInterruptionType.pause));
    expect(log, ['pause']);
  });

  test('casque debranche : pause', () {
    handler.onBecomingNoisy();
    expect(log, ['pause']);
  });

  test('la musique ne reste jamais baissee apres une interruption', () {
    handler.onInterruption(begin(AudioInterruptionType.duck));
    handler.onInterruption(end(AudioInterruptionType.pause));
    expect(log.last, 'duck 1.0');
    expect(handler.ducked, isFalse);
  });
}
