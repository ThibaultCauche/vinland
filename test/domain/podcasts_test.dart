import 'package:flutter_test/flutter_test.dart';
import 'package:vinland/domain/podcasts.dart';
import 'package:vinland/services/podcast_service.dart';

const feed = '''<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
<channel>
  <title>Le Tunnel</title>
  <itunes:author>Radio Nova</itunes:author>
  <itunes:image href="https://img.example/tunnel.jpg"/>
  <description><![CDATA[<p>Une heure de musique <b>sans pause</b>.</p>]]></description>
  <item>
    <title>Le Tunnel #12</title>
    <guid>tunnel-12</guid>
    <pubDate>Mon, 14 Dec 2026 10:00:00 +0100</pubDate>
    <itunes:duration>01:02:03</itunes:duration>
    <enclosure url="https://cdn.example/t12.mp3" type="audio/mpeg" length="1"/>
  </item>
  <item>
    <title>Le Tunnel #13</title>
    <guid>tunnel-13</guid>
    <pubDate>Mon, 21 Dec 2026 10:00:00 GMT</pubDate>
    <itunes:duration>3600</itunes:duration>
    <enclosure url="https://cdn.example/t13.mp3" type="audio/mpeg" length="1"/>
  </item>
  <item>
    <title>Bande-annonce video</title>
    <enclosure url="https://cdn.example/v.mp4" type="video/mp4" length="1"/>
  </item>
</channel>
</rss>''';

void main() {
  test('lit un flux de podcast, le plus recent d abord', () {
    final (show, episodes) =
        parsePodcastFeed(feed, 'https://feeds.example/tunnel');

    expect(show.title, 'Le Tunnel');
    expect(show.author, 'Radio Nova');
    expect(show.artworkUrl, 'https://img.example/tunnel.jpg');
    expect(show.description, 'Une heure de musique sans pause.');
    expect(episodes.map((e) => e.title), ['Le Tunnel #13', 'Le Tunnel #12']);
    expect(episodes.last.duration,
        const Duration(hours: 1, minutes: 2, seconds: 3));
    expect(episodes.last.published, DateTime.utc(2026, 12, 14, 9));
    expect(episodes.first.audioUrl, 'https://cdn.example/t13.mp3');
  });

  test('un texte qui n est pas un flux est refuse', () {
    expect(() => parsePodcastFeed('<html></html>', 'x'), throwsFormatException);
  });

  test('un episode devient un titre lisible par le lecteur', () {
    final (show, episodes) = parsePodcastFeed(feed, 'https://feeds.example/t');
    final e = episodes.first;

    final streamed = e.toTrack(show);
    expect(streamed.filePath, 'https://cdn.example/t13.mp3');
    expect(streamed.artist, 'Le Tunnel');
    expect(streamed.coverPath, 'https://img.example/tunnel.jpg');
    expect(isPodcastTrackId(streamed.id), isTrue);

    expect(e.toTrack(show, localPath: '/data/a.mp3').filePath, '/data/a.mp3');
  });

  test('reprise : ni au tout debut, ni a la toute fin', () {
    const hour = Duration(hours: 1);
    expect(resumePosition(const Duration(seconds: 10), hour), isNull);
    expect(resumePosition(const Duration(minutes: 20), hour),
        const Duration(minutes: 20));
    expect(
        resumePosition(const Duration(minutes: 59, seconds: 30), hour), isNull);
    expect(isEpisodeFinished(const Duration(minutes: 59, seconds: 30), hour),
        isTrue);
  });

  test('durees iTunes', () {
    expect(parseItunesDuration('45:00'), const Duration(minutes: 45));
    expect(parseItunesDuration('abc'), isNull);
  });

  test('resultats de l annuaire Apple Podcasts', () {
    final shows = parseItunesSearch('''{"results":[
      {"collectionName":"La dernière","artistName":"Radio Nova",
       "feedUrl":"https://feeds.example/derniere","artworkUrl600":"https://img/d.jpg"},
      {"collectionName":"Sans flux"}
    ]}''');

    expect(shows.single.title, 'La dernière');
    expect(shows.single.feedUrl, 'https://feeds.example/derniere');
  });

  test('isFeedAddress distingue une adresse RSS d\'un nom', () {
    expect(isFeedAddress('https://example.com/feed.xml'), isTrue);
    expect(isFeedAddress(' http://radio.fr/rss '), isTrue);
    expect(isFeedAddress('La dernière'), isFalse);
    expect(isFeedAddress('Le Tunnel'), isFalse);
    expect(isFeedAddress('https://'), isFalse);
  });
}
