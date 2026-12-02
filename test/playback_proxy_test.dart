// Playback proxy unit tests: playlist rewriting (pure) + loopback server
// behavior with a fake upstream fetcher (no real network).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:movie/api.dart';

const _master = '''#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:10
#EXT-X-MEDIA-SEQUENCE:0
#EXT-X-KEY:METHOD=AES-128,URI="key.key",IV=0x1234
#EXTINF:10.0,
seg0.ts
#EXTINF:10.0,
https://cdn.example.com/v/seg1.ts?token=abc
#EXT-X-ENDLIST
''';

const _variant = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
low/prog.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1280x720
high/prog.m3u8
''';

void main() {
  group('rewriteHlsPlaylist', () {
    test('rewrites relative and absolute segment URIs', () {
      final r = rewriteHlsPlaylist(
        _master,
        Uri.parse('https://v.example.com/play/index.m3u8'),
        (u) => '/s?u=${Uri.encodeQueryComponent(u.toString())}',
      );
      expect(r.text, contains('/s?u=https%3A%2F%2Fv.example.com%2Fplay%2Fseg0.ts'));
      expect(r.text, contains('/s?u=https%3A%2F%2Fcdn.example.com%2Fv%2Fseg1.ts%3Ftoken%3Dabc'));
      expect(
        r.upstream.map((u) => u.toString()),
        [
          'https://v.example.com/play/key.key',
          'https://v.example.com/play/seg0.ts',
          'https://cdn.example.com/v/seg1.ts?token=abc',
        ],
      );
    });

    test('rewrites key/map URIs, leaves other # lines alone', () {
      const text = '''#EXTM3U
#EXT-X-KEY:METHOD=AES-128,URI="https://k.example.com/k.bin"
#EXT-X-MAP:URI="init.mp4"
#EXT-X-TARGETDURATION:6
seg.ts
''';
      final r = rewriteHlsPlaylist(
        text,
        Uri.parse('https://v.example.com/a/b.m3u8'),
        (u) => '/p/${Uri.encodeQueryComponent(u.toString())}',
      );
      expect(r.text, contains('URI="/p/https%3A%2F%2Fk.example.com%2Fk.bin"'));
      expect(r.text, contains('URI="/p/https%3A%2F%2Fv.example.com%2Fa%2Finit.mp4"'));
      expect(r.text, contains('#EXT-X-TARGETDURATION:6'));
      expect(r.text, contains('/p/https%3A%2F%2Fv.example.com%2Fa%2Fseg.ts'));
    });

    test('rewrites master playlist variant URIs', () {
      final r = rewriteHlsPlaylist(
        _variant,
        Uri.parse('https://v.example.com/play/master.m3u8'),
        (u) => '/s?u=${Uri.encodeQueryComponent(u.toString())}',
      );
      expect(r.text, contains('/s?u=https%3A%2F%2Fv.example.com%2Fplay%2Flow%2Fprog.m3u8'));
      expect(r.text, contains('/s?u=https%3A%2F%2Fv.example.com%2Fplay%2Fhigh%2Fprog.m3u8'));
      expect(r.upstream, hasLength(2));
    });

    test('leaves data: URIs and empty lines alone', () {
      const text = '#EXTM3U\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI="data:text/plain;base64,AAAA"\n\nseg.ts\n';
      final r = rewriteHlsPlaylist(
        text,
        Uri.parse('https://v.example.com/a.m3u8'),
        (u) => '/s?u=${Uri.encodeQueryComponent(u.toString())}',
      );
      expect(r.text, contains('URI="data:text/plain;base64,AAAA"'));
      expect(r.upstream, hasLength(1));
    });
  });

  group('PlaybackProxy server', () {
    late HttpClient client;

    setUp(() {
      client = HttpClient();
    });

    tearDown(() {
      client.close();
    });

    Future<String> getText(String url) async {
      final req = await client.getUrl(Uri.parse(url));
      final resp = await req.close();
      return utf8.decode(await resp.fold<List<int>>(
        <int>[],
        (prev, el) => prev..addAll(el),
      ));
    }

    Future<int> getStatus(String url) async {
      final req = await client.getUrl(Uri.parse(url));
      final resp = await req.close();
      await resp.drain<void>();
      return resp.statusCode;
    }

    test('serves rewritten playlist and segments, rejects others', () async {
      final segBytes = List<int>.generate(16, (i) => i);
      Future<UpstreamResult> fetcher(String url, {String? range}) async {
        if (url == 'https://v.example.com/play/index.m3u8') {
          return UpstreamResult(200, utf8.encode(_master), null);
        }
        return UpstreamResult(200, segBytes, 'video/MP2T');
      }

      final proxy = PlaybackProxy(fetcher: fetcher);
      final local = await proxy.start('https://v.example.com/play/index.m3u8');
      expect(local, startsWith('http://127.0.0.1:'));
      expect(local, endsWith('/playlist.m3u8'));

      final playlist = await getText(local);
      expect(playlist, contains('/s?u='));
      expect(playlist, contains('#EXT-X-ENDLIST'));

      // Segment from the playlist's allow-list is served.
      final segUrl = RegExp(r'/s\?u=[^\s"]+')
          .firstMatch(playlist)!
          .group(0)!;
      final segResp = await client.getUrl(Uri.parse('http://127.0.0.1:${Uri.parse(local).port}$segUrl'));
      final segGot = await (await segResp.close())
          .fold<List<int>>(<int>[], (prev, el) => prev..addAll(el));
      expect(segGot, segBytes);

      // Unknown path and unlisted upstream URL are rejected.
      expect(await getStatus('${Uri.parse(local).scheme}://${Uri.parse(local).authority}/nope'), 404);
      expect(
        await getStatus(
          '${Uri.parse(local).scheme}://${Uri.parse(local).authority}/s?u=${Uri.encodeQueryComponent('https://evil.example.com/x.ts')}',
        ),
        404,
      );
      await proxy.stop();
      expect(proxy.isRunning, isFalse);
    });

    test('rewrites nested playlists on demand', () async {
      Future<UpstreamResult> fetcher(String url, {String? range}) async {
        if (url == 'https://v.example.com/play/master.m3u8') {
          return UpstreamResult(200, utf8.encode(_variant), null);
        }
        if (url == 'https://v.example.com/play/low/prog.m3u8') {
          return UpstreamResult(
            200,
            utf8.encode('#EXTM3U\n#EXTINF:6.0,\nlow0.ts\n'),
            null,
          );
        }
        return UpstreamResult(200, [1, 2, 3], 'video/MP2T');
      }

      final proxy = PlaybackProxy(fetcher: fetcher);
      final local = await proxy.start('https://v.example.com/play/master.m3u8');
      final port = Uri.parse(local).port;
      final master = await getText(local);
      final variantUrl = RegExp(r'/s\?u=[^\s"]+').firstMatch(master)!.group(0)!;
      final nested = await getText('http://127.0.0.1:$port$variantUrl');
      // Nested playlist was rewritten: its segment goes through the proxy.
      expect(nested, contains('/s?u=https%3A%2F%2Fv.example.com%2Fplay%2Flow%2Flow0.ts'));
      // And the nested segment is now allowed.
      expect(
        await getStatus(
          'http://127.0.0.1:$port/s?u=${Uri.encodeQueryComponent('https://v.example.com/play/low/low0.ts')}',
        ),
        200,
      );
      await proxy.stop();
    });

    test('start throws when upstream is not a playlist', () async {
      Future<UpstreamResult> fetcher(String url, {String? range}) async =>
          UpstreamResult(200, utf8.encode('<html>share page</html>'), null);
      final proxy = PlaybackProxy(fetcher: fetcher);
      await expectLater(
        proxy.start('https://v.example.com/share/abc'),
        throwsA(isA<Exception>()),
      );
      expect(proxy.isRunning, isFalse);
    });
  });
}
