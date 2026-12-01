/// 豆瓣榜单（发现页）：只取榜单元数据（片名/年份/评分/海报），不提供片源。
/// 点条目 → 按片名在现有 MacCMS 源里搜索，走正常搜索/播放流程。
/// 豆瓣永远不提供视频流。
///
/// 数据路线（2026-12-02 沙箱实测）：
/// - 官方 frodo API 要 apikey（code 131），拿不到；网站 JSON 接口
///   /j/search_subjects、/j/new_search_subjects、/j/chart/top_list
///   均已登录墙（error code: 008）。
/// - 唯一可用的路线是抓榜单网页 HTML：https://movie.douban.com/chart，
///   一次请求含两个榜：豆瓣新片榜（tr.item，带海报/年份/评分）与
///   一周口碑榜（ul#listCont2，只有片名，用新片榜按 subject id 补齐）。
/// - /tv/、/nowplaying、m.douban.com 各端点在沙箱均 403（豆瓣封数据中心
///   IP，限流后连 /chart 也 403）；用户手机（运营商 IP）大概率能打开，
///   但沙箱无法完整验证——手机实测为准。
/// - 电视剧用防御式通用解析（见 [parseTvPage]）：只认全站通用的
///   subject 链接 + 附近海报/评分，不依赖 /tv/ 的具体 class 名。
/// - 解析全部防御式：缺字段只跳过该字段（不丢整条），页面格式变了
///   或解析出 0 条时抛错，由页面层显示原文 + 重试；绝不崩溃、不造假数据。
library;

import 'api.dart';

const _chartUrl = 'https://movie.douban.com/chart';
const _tvUrl = 'https://movie.douban.com/tv/';

/// 一条豆瓣榜单条目。
class DoubanItem {
  const DoubanItem({
    required this.subjectId,
    required this.title,
    this.year = '',
    this.rating = '',
    this.pic = '',
  });

  /// 豆瓣条目 id，如 "36847425"。
  final String subjectId;
  final String title;

  /// 上映年份，如 "2026"；拿不到为空。
  final String year;

  /// 豆瓣评分，如 "8.6"；未评分或没取到为空。
  final String rating;

  /// 海报绝对地址；拿不到为空（卡片显示占位图标）。
  final String pic;

  /// 转成卡片复用的 VodItem：只借 VodCard 的样式（年份角标 + 备注徽章），
  /// 不走详情页——点卡片直接按片名搜索。
  VodItem toVodItem() => VodItem(
    sourceId: 'douban',
    sourceName: '豆瓣',
    vodId: 0,
    name: title,
    pic: pic,
    year: year,
    remarks: rating.isNotEmpty ? '豆瓣 $rating' : '',
  );
}

/// 纯函数（可单测）：解析 /chart 里的“豆瓣新片榜”。
/// 真实结构（2026-12-02 抓到的页面）：每个条目是一个
/// `<tr class="item">`，内含 nbg 海报链接、pl2 标题链接、
/// `<p>` 信息行（首个 4 位年份即上映年）、rating_nums 评分。
/// 缺评分的条目 rating 为空，不丢弃。
List<DoubanItem> parseNewMovies(String html) {
  final items = <DoubanItem>[];
  final seen = <String>{};
  final idRe = RegExp(r'/subject/(\d+)/');
  final picRe = RegExp(r'<img[^>]+src="([^"]+)"');
  final titleRe = RegExp(r'<div class="pl2">\s*<a[^>]*>\s*([^<]+)');
  final yearRe = RegExp(r'\b(19|20)\d{2}\b');
  final ratingRe = RegExp(r'class="rating_nums">\s*([\d.]+)\s*<');
  for (final block in html.split('<tr class="item">').skip(1)) {
    final end = block.indexOf('</tr>');
    final row = end >= 0 ? block.substring(0, end) : block;
    final idMatch = idRe.firstMatch(row);
    if (idMatch == null) continue;
    final id = idMatch.group(1)!;
    if (!seen.add(id)) continue;
    var title = '';
    final titleMatch = titleRe.firstMatch(row);
    if (titleMatch != null) {
      title = titleMatch.group(1)!.split('/').first.trim();
    }
    if (title.isEmpty) continue;
    final picMatch = picRe.firstMatch(row);
    final yearMatch = yearRe.firstMatch(row);
    final ratingMatch = ratingRe.firstMatch(row);
    items.add(
      DoubanItem(
        subjectId: id,
        title: title,
        year: yearMatch?.group(0) ?? '',
        rating: ratingMatch?.group(1)?.trim() ?? '',
        pic: picMatch?.group(1)?.trim() ?? '',
      ),
    );
  }
  return items;
}

/// 纯函数（可单测）：解析 /chart 里的“一周口碑榜”。
/// 真实结构：`<ul class="content" id="listCont2">` 里每条只有
/// subject 链接 + 片名，无海报/评分；用 [enrich]（新片榜按 id 建的表）
/// 补齐海报/年份/评分，补不上的只留片名，不造数据。
List<DoubanItem> parseWeeklyMovies(
  String html,
  Map<String, DoubanItem> enrich,
) {
  final start = html.indexOf('id="listCont2"');
  if (start < 0) return const [];
  final end = html.indexOf('</ul>', start);
  final section = end >= 0 ? html.substring(start, end) : html.substring(start);
  final items = <DoubanItem>[];
  final seen = <String>{};
  final linkRe = RegExp(
    r'<a[^>]+href="https://movie\.douban\.com/subject/(\d+)/"[^>]*>\s*([^<]+?)\s*</a>',
  );
  for (final m in linkRe.allMatches(section)) {
    final id = m.group(1)!;
    if (!seen.add(id)) continue;
    final title = m.group(2)!.trim();
    if (title.isEmpty) continue;
    final extra = enrich[id];
    items.add(
      DoubanItem(
        subjectId: id,
        title: title,
        year: extra?.year ?? '',
        rating: extra?.rating ?? '',
        pic: extra?.pic ?? '',
      ),
    );
  }
  return items;
}

/// 纯函数（可单测）：解析 https://movie.douban.com/tv/（电视剧页）。
///
/// 注意：/tv/ 在沙箱被豆瓣 403 挡死，无法实测其真实结构——以下解析
/// 只依赖豆瓣全站通用的元素（subject 链接、附近的海报 img、附近的
/// rating_nums），不依赖 /tv/ 的具体 class 名，属“尽力而为”：
/// 在用户手机上若页面结构不同，可能解析出 0 条，页面层会显示
/// “榜单为空”原文 + 重试，绝不崩溃、不造假数据。
/// 每个 subject 只取首次出现，按页面顺序返回；海报与评分取链接
/// 之后、下一个不同 subject 链接之前的窗口（封面链接与标题链接
/// 常为同一 subject 的两次出现，窗口要越过同 id 链接）；年份
/// 在 /tv/ 封面区不可靠，统一留空。
List<DoubanItem> parseTvPage(String html) {
  final linkRe = RegExp(
    r'<a[^>]+href="https://movie\.douban\.com/subject/(\d+)/"[^>]*>',
  );
  final picRe = RegExp(r'<img[^>]+src="(https?://[^"]+)"');
  final ratingRe = RegExp(r'class="rating_nums">\s*([\d.]+)\s*<');
  final titleAttrRe = RegExp(r'title="([^"]+)"');
  final matches = linkRe.allMatches(html).toList();
  final items = <DoubanItem>[];
  final seen = <String>{};
  for (var i = 0; i < matches.length; i++) {
    final m = matches[i];
    final id = m.group(1)!;
    if (!seen.add(id)) continue;
    // 标题：优先取链接的 title 属性，否则取链接内文本。
    var title = titleAttrRe.firstMatch(m.group(0)!)?.group(1)?.trim() ?? '';
    if (title.isEmpty) {
      final textEnd = html.indexOf('<', m.end);
      if (textEnd > m.end) {
        title = html.substring(m.end, textEnd).trim();
      }
    }
    if (title.isEmpty) continue;
    // 窗口：链接结束 → 下一个不同 subject 链接开始（或文末）。
    var winEnd = html.length;
    for (var j = i + 1; j < matches.length; j++) {
      if (matches[j].group(1) != id) {
        winEnd = matches[j].start;
        break;
      }
    }
    final window = html.substring(m.end, winEnd);
    final pic = picRe.firstMatch(window)?.group(1)?.trim() ?? '';
    final rating = ratingRe.firstMatch(window)?.group(1)?.trim() ?? '';
    items.add(
      DoubanItem(subjectId: id, title: title, rating: rating, pic: pic),
    );
  }
  return items;
}

/// 豆瓣榜单客户端：抓取走 [fetchUrlText]（与 MacCMS 接口同一 HttpClient，
/// 自带 DoH 兜底 + 浏览器 UA + 15s 超时）。/chart 与 /tv/ 的 HTML
/// 在实例内缓存一次，同一页面的两个榜共用一次请求。
class DoubanClient {
  DoubanClient({Future<String> Function(String url)? fetch})
    : _fetch = fetch ?? fetchUrlText;

  final Future<String> Function(String url) _fetch;

  String? _chartHtml;
  String? _tvHtml;

  Future<String> _getChartHtml() async {
    _chartHtml ??= await _fetch(_chartUrl);
    return _chartHtml!;
  }

  Future<String> _getTvHtml() async {
    _tvHtml ??= await _fetch(_tvUrl);
    return _tvHtml!;
  }

  /// 最新电影：豆瓣新片榜。
  Future<List<DoubanItem>> newMovies() async {
    final items = parseNewMovies(await _getChartHtml());
    if (items.isEmpty) {
      throw Exception('豆瓣新片榜为空（页面可能改版或被限流），请重试');
    }
    return items;
  }

  /// 热门电影：一周口碑榜（用新片榜补海报/年份/评分）。
  Future<List<DoubanItem>> weeklyMovies() async {
    final html = await _getChartHtml();
    final fresh = parseNewMovies(html);
    final enrich = {for (final i in fresh) i.subjectId: i};
    final items = parseWeeklyMovies(html, enrich);
    if (items.isEmpty) {
      throw Exception('豆瓣一周口碑榜为空（页面可能改版或被限流），请重试');
    }
    return items;
  }

  /// 最新电视剧：/tv/ 页面顺序（页首为当前热门/新剧）。
  Future<List<DoubanItem>> tvLatest() async {
    final items = parseTvPage(await _getTvHtml());
    if (items.isEmpty) {
      throw Exception('豆瓣电视剧页为空（页面可能改版或被限流），请重试');
    }
    return items;
  }

  /// 热门电视剧：同 /tv/ 内容，按豆瓣评分降序（评分为观看热度的近似口径，
  /// 无评分的排最后）。
  Future<List<DoubanItem>> tvHot() async {
    final items = await tvLatest();
    final rated = items.where((i) => i.rating.isNotEmpty).toList()
      ..sort(
        (a, b) =>
            (double.tryParse(b.rating) ?? 0).compareTo(
              double.tryParse(a.rating) ?? 0,
            ),
      );
    final unrated = items.where((i) => i.rating.isEmpty).toList();
    return [...rated, ...unrated];
  }
}
