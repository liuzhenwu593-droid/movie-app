// Danmaku parsing tests: canned dandanplay responses, no network.
import 'package:flutter_test/flutter_test.dart';
import 'package:movie/danmaku.dart';

void main() {
  test('DanmakuComment.parse reads time/mode/color', () {
    final c = DanmakuComment.parse({
      'cid': 1,
      'p': '12.34,1,16777215,999',
      'm': '好看',
    });
    expect(c, isNotNull);
    expect(c!.timeMs, 12340);
    expect(c.mode, 1);
    expect(c.text, '好看');
    expect(c.color.toARGB32(), 0xFFFFFFFF);
  });

  test('DanmakuComment.parse rejects bad rows', () {
    expect(DanmakuComment.parse({'p': 'x,1,2', 'm': 'a'}), isNull);
    expect(DanmakuComment.parse({'p': '1,1,2', 'm': '  '}), isNull);
    expect(DanmakuComment.parse({'p': '1,1', 'm': 'a'}), isNull);
  });

  test('parseDanmakuResponse sorts by time and caps', () {
    const body =
        '{"count":3,"comments":['
        '{"cid":1,"p":"30.0,1,16711680,1","m":"later"},'
        '{"cid":2,"p":"5.5,1,255,2","m":"earlier"},'
        '{"cid":3,"p":"bad","m":"broken"}]}';
    final list = parseDanmakuResponse(body);
    expect(list.length, 2);
    expect(list[0].text, 'earlier');
    expect(list[1].text, 'later');
    expect(list[1].color.toARGB32(), 0xFFFF0000);
  });

  test('pickDanmakuEpisodeId prefers the matching episode number', () {
    final episodes = [
      {'episodeId': 11, 'episodeTitle': '第1话'},
      {'episodeId': 22, 'episodeTitle': '第2话'},
      {'episodeId': 33, 'episodeTitle': '第3话'},
    ];
    expect(
      pickDanmakuEpisodeId(
        episodes,
        episodeIndex: 0,
        episodeName: '第2集',
      ),
      22,
    );
    // No number in the name: fall back to the same index.
    expect(
      pickDanmakuEpisodeId(
        episodes,
        episodeIndex: 2,
        episodeName: '正片',
      ),
      33,
    );
    // Out of range: first episode.
    expect(
      pickDanmakuEpisodeId(
        episodes,
        episodeIndex: 9,
        episodeName: '正片',
      ),
      11,
    );
    expect(
      pickDanmakuEpisodeId([], episodeIndex: 0, episodeName: '第1集'),
      isNull,
    );
  });
}
