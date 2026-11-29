// HLS playlist parsing tests: canned playlists, no network.
import 'package:flutter_test/flutter_test.dart';
import 'package:movie/download.dart';

void main() {
  test('parseMediaUris keeps only media lines', () {
    const playlist = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:6
#EXTINF:6.0,
seg0.ts
#EXTINF:6.0,
https://cdn.example.com/seg1.ts?token=abc
#EXT-X-ENDLIST
''';
    final uris = parseMediaUris(playlist);
    expect(uris, ['seg0.ts', 'https://cdn.example.com/seg1.ts?token=abc']);
  });

  test('pickVariantUri takes the highest bandwidth', () {
    const master = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
low.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=1280x720
mid.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
high.m3u8
''';
    expect(pickVariantUri(master), 'high.m3u8');
    expect(pickVariantUri('#EXTM3U\n#EXTINF:6,\nseg0.ts\n'), isNull);
  });

  test('parseKeyUri extracts the AES key URI', () {
    const playlist = '''
#EXTM3U
#EXT-X-KEY:METHOD=AES-128,URI="https://key.example.com/k.bin",IV=0x00000000000000000000000000000001
#EXTINF:6.0,
seg0.ts
''';
    expect(parseKeyUri(playlist), 'https://key.example.com/k.bin');
    expect(parseKeyUri('#EXTM3U\n#EXTINF:6,\nseg0.ts\n'), isNull);
  });

  test('rewritePlaylistLocal rewrites segments and key URI', () {
    const playlist = '''
#EXTM3U
#EXT-X-KEY:METHOD=AES-128,URI="https://key.example.com/k.bin"
#EXTINF:6.0,
seg0.ts
#EXTINF:6.0,
https://cdn.example.com/seg1.ts
#EXT-X-ENDLIST
''';
    final out = rewritePlaylistLocal(playlist, {
      'https://key.example.com/k.bin': 'key.bin',
      'seg0.ts': 'seg00000.ts',
      'https://cdn.example.com/seg1.ts': 'seg00001.ts',
    });
    expect(out, contains('URI="key.bin"'));
    expect(out, contains('seg00000.ts'));
    expect(out, contains('seg00001.ts'));
    expect(out, isNot(contains('cdn.example.com')));
  });

  test('sanitizeDirName strips unsafe characters', () {
    final name = sanitizeDirName('lz_123_第01集/正片?');
    expect(name.contains('/'), isFalse);
    expect(name.contains('?'), isFalse);
    expect(name, contains('第01集'));
  });
}
