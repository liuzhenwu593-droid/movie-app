/// 豆瓣榜单解析单测：fixture 按 2026-12-02 沙箱实测抓到的
/// https://movie.douban.com/chart 真实结构裁剪（两个新片榜条目 +
/// 一周口碑榜片段）；/tv/ 的 fixture 按豆瓣通用封面结构建模，
/// 因 /tv/ 在沙箱被 403 挡死、未经实测。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:movie/douban.dart';

const _chartFixture = '''
<html><body>
<h2>豆瓣新片榜</h2>
<div class="indent">
<table width="100%">
<tr class="item">
  <td width="100" valign="top">
    <a class="nbg" href="https://movie.douban.com/subject/36847425/"  title="可能的爱">
      <img src="https://img3.doubanio.com/view/photo/s_ratio_poster/public/p2935488630.jpg" width="75" alt="可能的爱" />
    </a>
  </td>
  <td valign="top">
    <div class="pl2">
      <a href="https://movie.douban.com/subject/36847425/" >
        可能的爱
        / <span style="font-size:13px;">假如爱有如果(台) / 可能的爱情</span>
      </a>
      <p>2026-09-06(威尼斯电影节) / 2026-11-06(韩国网络) / 韩国 / 李沧东 / 166分钟 / 剧情 / 爱情</p>
      <div class="star clearfix">
        <span class="allstar45"></span>
        <span class="rating_nums">8.6</span>
        <span class="pl">(96320人评价)</span>
      </div>
    </div>
  </td>
</tr>
<tr class="item">
  <td width="100" valign="top">
    <a class="nbg" href="https://movie.douban.com/subject/37215318/"  title="黑球">
      <img src="https://img3.doubanio.com/view/photo/s_ratio_poster/public/p2936994837.jpg" width="75" alt="黑球" />
    </a>
  </td>
  <td valign="top">
    <div class="pl2">
      <a href="https://movie.douban.com/subject/37215318/" >
        黑球
        / <span style="font-size:13px;">禁恋黑名单(港) / The Black Ball</span>
      </a>
      <p>2026-05-21(戛纳电影节) / 2026-09-25(西班牙) / 西班牙 / 剧情</p>
    </div>
  </td>
</tr>
</table>
</div>
<h2>一周口碑榜</h2>
<ul class="content" id="listCont2">
  <li class="clearfix">
    <div class="no">1</div>
    <div class="name">
      <a onclick="moreurl(this, {from:'mv_week'})" href="https://movie.douban.com/subject/37215318/">
        黑球
      </a>
    </div>
  </li>
  <li class="clearfix">
    <div class="no">2</div>
    <div class="name">
      <a onclick="moreurl(this, {from:'mv_week'})" href="https://movie.douban.com/subject/38643086/">
        一切如你所见
      </a>
    </div>
  </li>
</ul>
</body></html>
''';

/// /tv/ 通用封面结构建模（未实测）：nbg 封面链接 + 海报 img +
/// rating_nums；一个重复链接（去重用），一个无 title 属性的链接
///（退回链接内文本）。
const _tvFixture = '''
<html><body>
<div class="cover">
  <a class="nbg" href="https://movie.douban.com/subject/11111111/" title="大山大河">
    <img src="https://img1.doubanio.com/view/photo/s_ratio_poster/public/p1000000001.jpg" alt="大山大河" />
  </a>
  <div class="intro"><span class="rating_nums">9.1</span></div>
</div>
<div class="cover">
  <a href="https://movie.douban.com/subject/22222222/">无名之辈</a>
  <div class="intro"><span class="rating_nums">8.4</span></div>
</div>
<div class="cover">
  <a class="nbg" href="https://movie.douban.com/subject/11111111/" title="大山大河">
    <img src="https://img1.doubanio.com/view/photo/s_ratio_poster/public/p1000000001.jpg" alt="大山大河" />
  </a>
</div>
<div class="cover">
  <a href="https://movie.douban.com/subject/33333333/" title="无评分剧">
    <img src="https://img1.doubanio.com/view/photo/s_ratio_poster/public/p1000000003.jpg" alt="无评分剧" />
  </a>
</div>
</body></html>
''';

void main() {
  group('parseNewMovies', () {
    test('解析标题/年份/评分/海报/subject id', () {
      final items = parseNewMovies(_chartFixture);
      expect(items.length, 2);
      expect(items[0].subjectId, '36847425');
      expect(items[0].title, '可能的爱');
      expect(items[0].year, '2026');
      expect(items[0].rating, '8.6');
      expect(
        items[0].pic,
        'https://img3.doubanio.com/view/photo/s_ratio_poster/public/p2935488630.jpg',
      );
      expect(items[1].title, '黑球');
    });

    test('缺评分的条目不丢弃，rating 为空', () {
      final items = parseNewMovies(_chartFixture);
      expect(items[1].rating, '');
    });

    test('垃圾 HTML 不崩溃，返回空列表', () {
      expect(parseNewMovies('<html>404 not found</html>'), isEmpty);
      expect(parseNewMovies(''), isEmpty);
    });
  });

  group('parseWeeklyMovies', () {
    test('口碑榜只取片名，用新片榜补齐海报/年份/评分', () {
      final fresh = parseNewMovies(_chartFixture);
      final enrich = {for (final i in fresh) i.subjectId: i};
      final items = parseWeeklyMovies(_chartFixture, enrich);
      expect(items.length, 2);
      expect(items[0].title, '黑球');
      expect(items[0].rating, '');
      expect(
        items[0].pic,
        'https://img3.doubanio.com/view/photo/s_ratio_poster/public/p2936994837.jpg',
      );
      // 不在新片榜里的只留片名，不造数据。
      expect(items[1].title, '一切如你所见');
      expect(items[1].pic, '');
      expect(items[1].rating, '');
    });

    test('没有 listCont2 返回空列表', () {
      expect(parseWeeklyMovies('<html></html>', const {}), isEmpty);
    });
  });

  group('parseTvPage', () {
    test('通用解析：去重、取海报与评分、无 title 属性退回内文本', () {
      final items = parseTvPage(_tvFixture);
      expect(items.length, 3);
      expect(items[0].title, '大山大河');
      expect(items[0].rating, '9.1');
      expect(items[0].pic, contains('p1000000001.jpg'));
      expect(items[1].title, '无名之辈');
      expect(items[1].rating, '8.4');
      expect(items[2].title, '无评分剧');
      expect(items[2].rating, '');
    });

    test('垃圾 HTML 不崩溃，返回空列表', () {
      expect(parseTvPage('error code: 008'), isEmpty);
    });
  });

  group('DoubanClient', () {
    test('新片榜与口碑榜共用一次 /chart 请求', () async {
      var fetches = 0;
      final client = DoubanClient(
        fetch: (url) async {
          fetches++;
          expect(url, contains('movie.douban.com/chart'));
          return _chartFixture;
        },
      );
      final fresh = await client.newMovies();
      final weekly = await client.weeklyMovies();
      expect(fresh.length, 2);
      expect(weekly.length, 2);
      expect(fetches, 1);
    });

    test('解析出 0 条时抛错（页面层显示原文 + 重试）', () async {
      final client = DoubanClient(fetch: (_) async => '<html></html>');
      expect(client.newMovies(), throwsException);
      expect(client.weeklyMovies(), throwsException);
    });

    test('热门电视剧按评分降序，无评分排最后', () async {
      final client = DoubanClient(fetch: (_) async => _tvFixture);
      final hot = await client.tvHot();
      expect(hot.map((i) => i.title), ['大山大河', '无名之辈', '无评分剧']);
    });
  });

  test('toVodItem：评分进备注徽章，年份保留', () {
    final vod = const DoubanItem(
      subjectId: '36847425',
      title: '可能的爱',
      year: '2026',
      rating: '8.6',
      pic: 'https://example.com/p.jpg',
    ).toVodItem();
    expect(vod.name, '可能的爱');
    expect(vod.year, '2026');
    expect(vod.remarks, '豆瓣 8.6');
    expect(vod.picUrl, 'https://example.com/p.jpg');
  });
}
