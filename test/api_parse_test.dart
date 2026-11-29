// Parser smoke test: canned real MacCMS responses (captured 2026-11-29)
// must parse into items / play groups without touching the network.
import 'package:flutter_test/flutter_test.dart';
import 'package:movie/api.dart';

void main() {
  test('parsePlayGroups splits lines and episodes', () {
    const from = 'liangzi\$\$\$lzm3u8';
    const url =
        '第01集\$https://v.example.com/a#第02集\$https://v.example.com/b'
        '\$\$\$第01集\$https://v2.example.com/a.m3u8#第02集\$https://v2.example.com/b.m3u8';
    final groups = parsePlayGroups(from, url);
    expect(groups.length, 2);
    expect(groups[0].from, 'liangzi');
    expect(groups[0].episodes.length, 2);
    expect(groups[0].episodes[0].name, '第01集');
    expect(groups[0].episodes[0].url, 'https://v.example.com/a');
    expect(groups[1].from, 'lzm3u8');
    expect(groups[1].episodes[1].url, 'https://v2.example.com/b.m3u8');
  });

  test('parsePlayGroups tolerates empty input', () {
    expect(parsePlayGroups('', ''), isEmpty);
    expect(parsePlayGroups('x', '第01集\$'), isEmpty);
  });

  test('VodItem.fromApi maps a real list item', () {
    final source = defaultSources().first;
    final item = VodItem.fromApi(
      source,
      {
        'vod_id': 155942,
        'vod_name': '假面骑士麦斯',
        'vod_pic': 'https://p.example.com/a.webp',
        'vod_remarks': '更新至第12集',
        'vod_year': '2026',
        'vod_area': '日本',
        'vod_actor': '秋谷郁甫',
        'vod_class': '特摄',
        'type_id': 30,
        'type_id_1': 4,
        'vod_play_from': 'lzm3u8',
        'vod_play_url': '第01集\$https://v.example.com/a.m3u8',
      },
      typeNames: const {30: '特摄'},
    );
    expect(item.key, 'lz:155942');
    expect(item.name, '假面骑士麦斯');
    expect(item.typeId1, 4);
    expect(item.typeName, '特摄');
    expect(item.metaLine, '2026 · 日本 · 特摄');
    expect(item.picUrl, 'https://p.example.com/a.webp');
  });

  test('normalizeTitle dedups across sources', () {
    expect(normalizeTitle('狂飙'), normalizeTitle('狂 飙'));
    expect(normalizeTitle('仙逆'), isNot(normalizeTitle('仙逆2')));
  });

  test('default sources are six, adult-only lebo excluded', () {
    final sources = defaultSources();
    expect(sources.length, 6);
    expect(
      sources.map((s) => s.id),
      containsAll(['lz', 'ff', 'bf', 'wj', 'zd', 'sn']),
    );
    expect(sources.any((s) => s.base.contains('lbapi9')), isFalse);
  });
}
