/// MacCMS V10 采集接口客户端（资源站接口版）。
///
/// 端点（均已于 2026-11-29 沙箱实测存活）：
/// GET {base}?ac=videolist&pg=N 最新列表
/// GET {base}?ac=videolist&wd=关键词 搜索
/// GET {base}?ac=videolist&t=子分类 id 按子分类过滤（顶级分类 id 无效）
/// GET {base}?ac=detail&ids=vod_id 详情（含播放地址）
/// GET {base}?ac=list 分类表
/// 无需 key。播放地址格式：组之间用 $$$ 分隔，组内每集 "名称\$地址"，集之间用 # 分隔。
///
/// 已知限制（实测）：
/// - t= 只对叶子分类 id 有效（动作 6 / 喜剧 7 / 国产剧 13 …），顶级 id
/// （电影 1 / 剧集 2 …）返回 0 条。首页分类 tab 因此在客户端按
/// type_id_1 过滤，片库的类型筛选走叶子 id。
/// - 部分源的播放地址是 share 中转页而非直链 m3u8，播放前用
/// [resolvePlayUrl] 尝试从页面里抠出真实 m3u8，抠不到就原样交给播放器。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _browserUa =
'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
'(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

/// 标题/分类里的成人内容关键词：命中即丢弃（本应用只做干净影视）。
const _adultKeywords = [
'成人',
'伦理',
'情色',
'三级',
'性爱',
'自拍',
'主播',
'无码',
'熟女',
'人妻',
'乱伦',
'制服',
'女同',
'萝莉',
'重口',
'人兽',
'福利姬',
'写真',
'巨乳',
'强奸',
];

/// 'av' 只按独立单词匹配（Avatar / Avengers / Travel / Java 这类词里的
/// av 子串不算）；中文关键词仍按子串匹配。
final _avWord = RegExp(r'\bav\b');

bool _looksAdult(String text) {
final t = text.toLowerCase();
if (_adultKeywords.any((k) => t.contains(k.toLowerCase()))) return true;
return _avWord.hasMatch(t);
}

/// 一个资源站。
class VodSource {
VodSource({
required this.id,
required this.name,
required this.base,
this.enabled = true,
this.builtin = true,
});

factory VodSource.fromJson(Map<String, dynamic> json) => VodSource(
id: json['id'] as String,
name: json['name'] as String,
base: json['base'] as String,
enabled: (json['enabled'] as bool?) ?? true,
builtin: (json['builtin'] as bool?) ?? false,
);

final String id;
final String name;

/// 采集接口根地址，以 / 结尾，如
/// http://cj.lziapi.com/api.php/provide/vod/
final String base;
bool enabled;
final bool builtin;

Map<String, dynamic> toJson() => {
'id': id,
'name': name,
'base': base,
'enabled': enabled,
'builtin': builtin,
};

String get host {
try {
return Uri.parse(base).host;
} catch (_) {
return base;
}
}
}

/// 默认源（2026-11-29 全部实测存活，total 为当时片库总量）。
/// 乐播资源 lbapi9.com 同样存活（34 万条）但全站皆为成人分类，已排除。
List<VodSource> defaultSources() => [
VodSource(id: 'lz', name: '量子资源', base: 'http://cj.lziapi.com/api.php/provide/vod/'),
VodSource(id: 'ff', name: '非凡资源', base: 'http://cj.ffzyapi.com/api.php/provide/vod/'),
VodSource(id: 'bf', name: '暴风资源', base: 'https://bfzyapi.com/api.php/provide/vod/'),
VodSource(id: 'wj', name: '无尽资源', base: 'https://api.wujinapi.com/api.php/provide/vod/'),
VodSource(id: 'zd', name: '最大资源', base: 'https://api.zuidapi.com/api.php/provide/vod/'),
VodSource(id: 'sn', name: '索尼资源', base: 'https://suonizy.net/api.php/provide/vod/'),
];

/// 资源站管理：本地持久化（增/删/改/开关），域名常变常死，绝不写死单一源。
class SourceManager extends ChangeNotifier {
SourceManager._(this._prefs) {
final raw = _prefs.getString(_key);
if (raw!= null) {
try {
final data = jsonDecode(raw);
if (data is List) {
_sources = data
.whereType<Map<String, dynamic>>()
.map(VodSource.fromJson)
.toList();
}
} catch (_) {
// Corrupt stored list: fall back to defaults.
}
}
if (_sources.isEmpty) _sources = defaultSources();
}

static const _key = 'vod_sources_v1';

final SharedPreferences _prefs;
List<VodSource> _sources = [];

static Future<SourceManager> load() async {
return SourceManager._(await SharedPreferences.getInstance());
}

/// Empty in-memory instance, used only when the platform prefs store
/// is unavailable so startup can still proceed with defaults.
static Future<SourceManager> empty() async {
// ignore: invalid_use_of_visible_for_testing_member
SharedPreferences.setMockInitialValues(<String, Object>{});
return SourceManager._(await SharedPreferences.getInstance());
}

List<VodSource> get sources => List.unmodifiable(_sources);
List<VodSource> get enabled => _sources.where((s) => s.enabled).toList();

VodSource? byId(String id) {
for (final s in _sources) {
if (s.id == id) return s;
}
return null;
}

Future<void> _persist() async {
await _prefs.setString(
_key,
jsonEncode(_sources.map((s) => s.toJson()).toList()),
);
notifyListeners();
}

Future<void> toggle(VodSource source, bool enabled) async {
source.enabled = enabled;
await _persist();
}

Future<void> add(String name, String base) async {
final id = 'u${DateTime.now().millisecondsSinceEpoch}';
_sources.add(VodSource(id: id, name: name, base: base, builtin: false));
await _persist();
}

Future<void> update(VodSource source, String name, String base) async {
final i = _sources.indexWhere((s) => s.id == source.id);
if (i < 0) return;
_sources[i] = VodSource(
id: source.id,
name: name,
base: base,
enabled: source.enabled,
builtin: source.builtin,
);
await _persist();
}

Future<void> remove(VodSource source) async {
_sources.removeWhere((s) => s.id == source.id);
if (_sources.isEmpty) _sources = defaultSources();
await _persist();
}

Future<void> restoreDefaults() async {
_sources = defaultSources();
await _persist();
}
}

/// 一条影视。
class VodItem {
VodItem({
required this.sourceId,
required this.sourceName,
required this.vodId,
required this.name,
this.pic = '',
this.remarks = '',
this.year = '',
this.area = '',
this.actor = '',
this.director = '',
this.cls = '',
this.typeId = 0,
this.typeId1 = 0,
this.typeName = '',
this.playFrom = '',
this.playUrl = '',
this.desc = '',
});

factory VodItem.fromJson(Map<String, dynamic> json) => VodItem(
sourceId: (json['sourceId'] as String?) ?? '',
sourceName: (json['sourceName'] as String?) ?? '',
vodId: json['vodId'] is num? (json['vodId'] as num).toInt(): 0,
name: (json['name'] as String?) ?? '',
pic: (json['pic'] as String?) ?? '',
remarks: (json['remarks'] as String?) ?? '',
year: (json['year'] as String?) ?? '',
area: (json['area'] as String?) ?? '',
actor: (json['actor'] as String?) ?? '',
director: (json['director'] as String?) ?? '',
cls: (json['cls'] as String?) ?? '',
typeId: json['typeId'] is num? (json['typeId'] as num).toInt(): 0,
typeId1: json['typeId1'] is num? (json['typeId1'] as num).toInt(): 0,
typeName: (json['typeName'] as String?) ?? '',
playFrom: (json['playFrom'] as String?) ?? '',
playUrl: (json['playUrl'] as String?) ?? '',
desc: (json['desc'] as String?) ?? '',
);

/// 从采集接口的 list/detail 项构造。`typeNames` 为该源的分类表
///（id → 名称），用于把叶子 type_id 翻译成中文名。
factory VodItem.fromApi(
VodSource source,
Map<String, dynamic> json, {
Map<int, String> typeNames = const {},
}) {
int asInt(dynamic v) => v is num? v.toInt(): int.tryParse('$v')?? 0;
String str(dynamic v) => v == null ? '' : '$v';
final typeId = asInt(json['type_id']);
return VodItem(
sourceId: source.id,
sourceName: source.name,
vodId: asInt(json['vod_id']),
name: str(json['vod_name']).trim(),
pic: str(json['vod_pic']).trim(),
remarks: str(json['vod_remarks']).trim(),
year: str(json['vod_year']).trim(),
area: str(json['vod_area']).trim(),
actor: str(json['vod_actor']).trim(),
director: str(json['vod_director']).trim(),
cls: str(json['vod_class']).trim(),
typeId: typeId,
typeId1: asInt(json['type_id_1']),
typeName: typeNames[typeId]?? '',
playFrom: str(json['vod_play_from']),
playUrl: str(json['vod_play_url']),
desc: str(json['vod_blurb']).isNotEmpty ? str(json['vod_blurb']) : str(json['vod_content']).trim(),
);
}

final String sourceId;
final String sourceName;
final int vodId;
final String name;
final String pic;
final String remarks;
final String year;
final String area;
final String actor;
final String director;

/// 类型字符串，如 "喜剧,爱情"。
final String cls;

/// 叶子分类 id（如 6=动作片）；父分类 id（1=电影 2=剧集 3=综艺 4=动漫）。
final int typeId;
final int typeId1;
final String typeName;
final String playFrom;
final String playUrl;
final String desc;

/// 收藏/历史里唯一标识同一条片子。
String get key => '$sourceId:$vodId';

/// 海报可能带 // 前缀或相对路径，补全成 https。
String get picUrl {
final p = pic.trim();
if (p.isEmpty) return '';
if (p.startsWith('http://') || p.startsWith('https://')) return p;
if (p.startsWith('//')) return 'https:$p';
return p;
}

/// 年份 + 地区，如 "2026 · 内地"。
String get metaLine {
final parts = [
if (year.isNotEmpty) year,
if (area.isNotEmpty) area,
if (typeName.isNotEmpty) typeName,
];
return parts.join(' · ');
}

Map<String, dynamic> toJson() => {
'sourceId': sourceId,
'sourceName': sourceName,
'vodId': vodId,
'name': name,
'pic': pic,
'remarks': remarks,
'year': year,
'area': area,
'actor': actor,
'director': director,
'cls': cls,
'typeId': typeId,
'typeId1': typeId1,
'typeName': typeName,
'playFrom': playFrom,
'playUrl': playUrl,
'desc': desc,
};
}

/// 一集。
class VodEpisode {
const VodEpisode({required this.name, required this.url});

final String name;
final String url;
}

/// 一个播放线路（vod_play_from 里的一组）。
class PlayGroup {
const PlayGroup({required this.from, required this.episodes});

final String from;
final List<VodEpisode> episodes;
}

/// 把 "线路A$$$线路B" + "第01集\$url#第02集\$url$$$..." 解析成线路列表。
List<PlayGroup> parsePlayGroups(String playFrom, String playUrl) {
if (playUrl.trim().isEmpty) return const [];
final froms = playFrom.isEmpty? ['默认']: playFrom.split('\$\$\$');
final urlGroups = playUrl.split('\$\$\$');
final groups = <PlayGroup>[];
for (var i = 0; i < urlGroups.length; i++) {
final from = i < froms.length && froms[i].trim().isNotEmpty
? froms[i].trim()
: '线路${i + 1}';
final episodes = <VodEpisode>[];
for (final part in urlGroups[i].split('#')) {
final p = part.trim();
if (p.isEmpty) continue;
final dollar = p.indexOf('\$');
if (dollar < 0) continue;
final name = p.substring(0, dollar).trim();
final url = p.substring(dollar + 1).trim();
if (url.isEmpty) continue;
episodes.add(
VodEpisode(name: name.isEmpty? '第${episodes.length + 1}集': name, url: url),
);
}
if (episodes.isNotEmpty) groups.add(PlayGroup(from: from, episodes: episodes));
}
return groups;
}

/// 标题归一化：去空格/标点/全半角差异，用于跨源去重。
String normalizeTitle(String name) {
return name
.toLowerCase()
.replaceAll(RegExp(r'[\s\-_·•:：,，。.!！?？()（）\[\]《》“”"'"'"']'), '')
.replaceAll('：', '');
}

/// 分类表里的一项。
class VodType {
const VodType({required this.id, required this.pid, required this.name});

final int id;
final int pid;
final String name;
}

/// 首页分类 tab：父分类 id（type_id_1）→ tab 名。运行时按各源分类表
/// 的名称匹配，找不到就用默认映射（MacCMS 默认表通用）。
const Map<String, int> homeCategoryParents = {
'电影': 1,
'剧集': 2,
'综艺': 3,
'动漫': 4,
};

/// 解析日志：记录播放地址解析的每次尝试（播放页“更多设置 → 解析日志”
/// 里查看）。只在内存里，最多保留 50 条，不写盘。
class ParseLogEntry {
const ParseLogEntry({required this.time, required this.label, required this.result});

final DateTime time;
final String label;
final String result;
}

class ParseLog {
static final List<ParseLogEntry> _entries = [];

static List<ParseLogEntry> get entries => List.unmodifiable(_entries);

static void add(String label, String result) {
_entries.insert(
0,
ParseLogEntry(time: DateTime.now(), label: label, result: result),
);
if (_entries.length > 50) _entries.removeRange(50, _entries.length);
}
}

final _m3u8InText = RegExp(r'https?://\S+?\.m3u8');

/// 播放地址解析：直链 m3u8 原样返回；share 中转页则请求页面抠出第一个
/// m3u8；抠不到返回原地址让播放器自己试（可能是 302 跳转）。
Future<String> resolvePlayUrl(String url) async {
if (url.contains('.m3u8')) return url;
try {
final text = await _getText(url, timeoutSeconds: 8);
final m = _m3u8InText.firstMatch(text);
if (m!= null) {
final found = m.group(0)!.replaceAll(r'\/', '/').replaceAll(r'\u0026', '&');
ParseLog.add('解析 $url', found);
return found;
}
ParseLog.add('解析 $url', '页面里没找到 m3u8，原样播放');
} catch (e) {
ParseLog.add('解析 $url', '失败：$e');
}
return url;
}

/// 上游抓取结果（供播放代理用；分片是二进制，不能走 _getText 的 UTF-8 解码）。
class UpstreamResult {
const UpstreamResult(this.statusCode, this.bytes, this.contentType);

final int statusCode;
final List<int> bytes;
final String? contentType;
}

/// 播放代理的上游抓取函数：默认 [_fetchUpstreamBytes]，测试可注入假实现。
typedef ProxyFetcher = Future<UpstreamResult> Function(
String url, {
String? range,
});

/// 经 DoH 连接工厂抓取上游字节：播放列表与分片都走 Dart HttpClient，
/// 不经过系统 DNS（ExoPlayer 直连 m3u8 域名在用户手机上解析失败）。
Future<UpstreamResult> _fetchUpstreamBytes(
String url, {
String? range,
int timeoutSeconds = 15,
}) async {
final client = HttpClient();
client.connectionTimeout = Duration(seconds: timeoutSeconds);
client.connectionFactory = _dohConnectionFactory;
try {
final req = await client.getUrl(Uri.parse(url));
req.headers.set('User-Agent', _browserUa);
if (range != null) req.headers.set(HttpHeaders.rangeHeader, range);
final resp = await req.close().timeout(Duration(seconds: timeoutSeconds));
final bytes = await resp
.fold<List<int>>(<int>[], (prev, el) => prev..addAll(el))
.timeout(Duration(seconds: timeoutSeconds));
if (resp.statusCode != 200 && resp.statusCode != 206) {
throw HttpException('HTTP ${resp.statusCode}');
}
return UpstreamResult(
resp.statusCode,
bytes,
resp.headers.contentType?.value,
);
} finally {
client.close();
}
}

/// HLS 播放列表重写结果：重写后的文本 + 列表里引用的全部上游 URL
/// （分片 / 密钥 / 嵌套列表），代理只放行这些 URL。
typedef RewrittenPlaylist = ({String text, List<Uri> upstream});

final _playlistUriAttr = RegExp(r'URI="([^"]+)"');

/// 把 HLS 播放列表里的分片/密钥/嵌套列表地址改写为经本地代理的地址。
/// - 不以 # 开头的非空行是媒体 URI：按 base 解析后改写。
/// - # 行里的 URI="..."（EXT-X-KEY / EXT-X-MAP / EXT-X-MEDIA）同样改写。
/// - 其他 # 行原样保留；data: URI 不动。
RewrittenPlaylist rewriteHlsPlaylist(
String text,
Uri base,
String Function(Uri absolute) toProxy,
) {
final upstream = <Uri>[];
String rewriteUri(String raw) {
final trimmed = raw.trim();
if (trimmed.isEmpty || trimmed.startsWith('data:')) return raw;
final absolute = base.resolve(trimmed);
upstream.add(absolute);
return toProxy(absolute);
}

final out = <String>[];
for (final line in text.split('\n')) {
if (line.startsWith('#')) {
out.add(line.replaceAllMapped(_playlistUriAttr, (m) {
final raw = m.group(1)!;
if (raw.startsWith('data:')) return m.group(0)!;
return 'URI="${rewriteUri(raw)}"';
}));
} else if (line.trim().isEmpty) {
out.add(line);
} else {
out.add(rewriteUri(line));
}
}
return (text: out.join('\n'), upstream: upstream);
}

bool _looksLikePlaylistText(String text) =>
text.trimLeft().startsWith('#EXTM3U');

bool _looksLikePlaylistBytes(List<int> bytes) {
var i = 0;
// 跳过 UTF-8 BOM。
if (bytes.length >= 3 &&
bytes[0] == 0xEF &&
bytes[1] == 0xBB &&
bytes[2] == 0xBF) {
i = 3;
}
const marker = '#EXTM3U';
if (bytes.length - i < marker.length) return false;
for (var j = 0; j < marker.length; j++) {
if (bytes[i + j] != marker.codeUnitAt(j)) return false;
}
return true;
}

/// 播放器本地回环代理：ExoPlayer 走系统 DNS，资源站 m3u8/分片域名在用户
/// 手机上解析失败；代理把播放流量经 Dart HttpClient（DoH）拉取，再以
/// http://127.0.0.1 喂给播放器，播放器全程不查 DNS。
///
/// 只放行当前剧集播放列表里出现过的上游 URL（分片/密钥/嵌套列表），其他
/// 路径一律 404；只绑 loopback。播放器 dispose 时必须 stop()。
class PlaybackProxy {
PlaybackProxy({ProxyFetcher fetcher = _fetchUpstreamBytes})
: _fetcher = fetcher;

final ProxyFetcher _fetcher;
HttpServer? _server;
final Set<String> _allowed = {};
String? _playlistText;

bool get isRunning => _server != null;

/// 抓取上游播放列表、重写其中地址为本地代理地址、启动回环服务，
/// 返回喂给播放器的本地播放列表地址。
Future<String> start(String upstreamPlaylistUrl) async {
await stop();
final result = await _fetcher(upstreamPlaylistUrl);
final text = utf8.decode(result.bytes);
if (!_looksLikePlaylistText(text)) {
throw Exception('播放地址不是 m3u8：$upstreamPlaylistUrl');
}
final base = Uri.parse(upstreamPlaylistUrl);
final rewritten = rewriteHlsPlaylist(text, base, _proxyUrl);
_allowed
..clear()
..addAll(rewritten.upstream.map((u) => u.toString()));
_playlistText = rewritten.text;
_server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
_server!.listen(_handle, onError: (_) {});
return 'http://127.0.0.1:${_server!.port}/playlist.m3u8';
}

Future<void> stop() async {
final server = _server;
_server = null;
_playlistText = null;
_allowed.clear();
await server?.close(force: true);
}

String _proxyUrl(Uri upstream) =>
'/s?u=${Uri.encodeQueryComponent(upstream.toString())}';

Future<void> _handle(HttpRequest req) async {
try {
final path = req.uri.path;
if (path == '/playlist.m3u8') {
final text = _playlistText;
if (text == null) {
req.response
..statusCode = HttpStatus.notFound
..close();
return;
}
req.response
..headers.contentType =
ContentType('application', 'vnd.apple.mpegurl')
..write(text);
await req.response.close();
return;
}
if (path == '/s') {
final upstream = req.uri.queryParameters['u'];
if (upstream == null || !_allowed.contains(upstream)) {
req.response
..statusCode = HttpStatus.notFound
..close();
return;
}
final range = req.headers.value(HttpHeaders.rangeHeader);
final result = await _fetcher(upstream, range: range);
if (_looksLikePlaylistBytes(result.bytes)) {
// 嵌套播放列表：同样重写后返回，并把新分片加入放行名单。
final text = utf8.decode(result.bytes);
final rewritten = rewriteHlsPlaylist(
text,
Uri.parse(upstream),
_proxyUrl,
);
_allowed.addAll(rewritten.upstream.map((u) => u.toString()));
req.response
..headers.contentType =
ContentType('application', 'vnd.apple.mpegurl')
..write(rewritten.text);
await req.response.close();
return;
}
final resp = req.response;
resp.statusCode = result.statusCode;
if (result.contentType != null) {
resp.headers.set(HttpHeaders.contentTypeHeader, result.contentType!);
}
resp.headers.set(HttpHeaders.contentLengthHeader, result.bytes.length);
resp.add(result.bytes);
await resp.close();
return;
}
req.response
..statusCode = HttpStatus.notFound
..close();
} catch (_) {
try {
req.response
..statusCode = HttpStatus.badGateway
..close();
} catch (_) {}
}
}
}

/// DoH 兜底：用户手机上系统 DNS 解析不到资源站域名时（挂 VPN 与不挂都失败，
/// MoonTVPlus 能刷说明不是源的问题），改走 DNS-over-HTTPS 解析再按 IP 直连。
/// DoH 解析结果只做内存缓存（5 分钟）。安全底线：TLS 校验绝不放宽——
/// SecureSocket.secure 用原始域名做 SNI 与证书校验，DoH 答案错了会在证书
/// 校验处直接失败，不会接受错的证书。
///
/// 0.2.9 关键修正：DoH 提供方域名本身（cloudflare-dns.com / dns.google）
/// 在用户手机上也解析失败，DoH-by-hostname 已死。DoH 查询改走 IP 直连：
/// 按 IP 拨号、SNI 用提供方域名，全程不经过系统 DNS。
/// 上游顺序：Cloudflare（JSON）→ Google（JSON，接口在 /resolve）→
/// 阿里云（dns.alidns.com，二进制 wireformat，见 RFC 8484）。
class _DohUpstream {
const _DohUpstream({
required this.ip,
required this.host,
required this.json,
});

/// 拨号目标 IP（直连用，不查 DNS）。
final String ip;

/// 提供方域名：URL 主机名 + TLS SNI + 证书校验名。
final String host;

/// true: dns-json 接口；false: 二进制 wireformat（?dns=base64url）。
final bool json;

String queryUrl(String name) {
if (json) {
final path = host == 'dns.google' ? '/resolve' : '/dns-query';
return 'https://$host$path?name=${Uri.encodeQueryComponent(name)}&type=A';
}
final packet = buildDnsQueryPacket(name);
final b64 = base64Url.encode(packet).replaceAll('=', '');
return 'https://$host/dns-query?dns=$b64';
}
}

const _dohUpstreams = <_DohUpstream>[
_DohUpstream(ip: '1.1.1.1', host: 'cloudflare-dns.com', json: true),
_DohUpstream(ip: '8.8.8.8', host: 'dns.google', json: true),
_DohUpstream(ip: '223.5.5.5', host: 'dns.alidns.com', json: false),
];

/// DoH 提供方域名 → 直连 IP。
final Map<String, String> _dohIpByHost = {
for (final p in _dohUpstreams) p.host: p.ip,
};

class _DohCacheEntry {
_DohCacheEntry(this.ip, this.expires);
final String ip;
final DateTime expires;
}

final Map<String, _DohCacheEntry> _dohCache = {};

/// 纯函数（可单测）：从 dns-json 回答里抽出全部 A 记录 IP。
List<String> dohARecords(Map<String, dynamic> json) {
final answers = (json['Answer'] as List?) ?? const [];
final ips = <String>[];
for (final a in answers.whereType<Map<String, dynamic>>()) {
if (a['type'] == 1 && a['data'] is String) ips.add(a['data'] as String);
}
return ips;
}

/// 纯函数（可单测）：从 dns-json 回答里抽出 CNAME 目标（无 A 记录时跟进查询）。
String? dohCnameTarget(Map<String, dynamic> json) {
final answers = (json['Answer'] as List?) ?? const [];
for (final a in answers.whereType<Map<String, dynamic>>()) {
if (a['type'] == 5 && a['data'] is String) {
final target = (a['data'] as String).trim();
if (target.isEmpty) return null;
return target.endsWith('.') ? target.substring(0, target.length - 1) : target;
}
}
return null;
}

/// 纯函数（可单测）：构造一个标准 DNS A 记录查询报文（RD 置位）。
/// 头 12 字节：ID 0x1234、flags 0x0100、QDCOUNT 1、其余 0；
/// 随后 QNAME 按 label 切分、QTYPE 1（A）、QCLASS 1（IN）。
List<int> buildDnsQueryPacket(String host) {
final bytes = <int>[];
void u16(int v) {
bytes.add((v >> 8) & 0xFF);
bytes.add(v & 0xFF);
}

u16(0x1234);
u16(0x0100);
u16(1);
u16(0);
u16(0);
u16(0);
for (final label in host.split('.')) {
final encoded = utf8.encode(label);
bytes.add(encoded.length);
bytes.addAll(encoded);
}
bytes.add(0);
u16(1); // QTYPE A
u16(1); // QCLASS IN
return bytes;
}

/// 二进制 DNS 回答的解析结果：A 记录 IP 列表 + CNAME 目标（若有）。
class DnsResponse {
const DnsResponse({this.ips = const [], this.cname});

final List<String> ips;
final String? cname;
}

int _dnsU16(List<int> bytes, int offset) =>
(bytes[offset] << 8) | bytes[offset + 1];

/// 纯函数（可单测）：读 DNS 报文里的域名，处理 0xC0xx 压缩指针。
/// 返回（域名，不含结尾点；该域名在报文里实际占用的下一个字节偏移）。
/// 指针跳转最多跟 10 次防循环。
(String, int) _readDnsName(List<int> bytes, int offset) {
final labels = <String>[];
var pos = offset;
var next = -1;
var jumps = 0;
while (true) {
if (pos >= bytes.length) {
throw const FormatException('DNS 域名越界');
}
final len = bytes[pos];
if (len == 0) {
pos++;
break;
}
if ((len & 0xC0) == 0xC0) {
if (pos + 1 >= bytes.length) {
throw const FormatException('DNS 指针越界');
}
if (++jumps > 10) throw const FormatException('DNS 指针循环');
if (next < 0) next = pos + 2;
pos = ((len & 0x3F) << 8) | bytes[pos + 1];
continue;
}
final end = pos + 1 + len;
if (end > bytes.length) {
throw const FormatException('DNS label 越界');
}
labels.add(utf8.decode(bytes.sublist(pos + 1, end)));
pos = end;
}
return (labels.join('.'), next >= 0 ? next : pos);
}

/// 纯函数（可单测）：解析二进制 DNS 回答报文，抽出 A 记录 IP 与 CNAME
/// 目标。只读 answer 区（ANCOUNT 条），忽略 additional 区（如 OPT 记录）；
/// RCODE 非 0 抛错。
DnsResponse parseDnsResponse(List<int> bytes) {
if (bytes.length < 12) throw const FormatException('DNS 报文过短');
final rcode = bytes[3] & 0x0F;
if (rcode != 0) throw Exception('DNS RCODE $rcode');
final qdcount = _dnsU16(bytes, 4);
final ancount = _dnsU16(bytes, 6);
var offset = 12;
for (var i = 0; i < qdcount; i++) {
final (_, next) = _readDnsName(bytes, offset);
offset = next + 4; // QTYPE + QCLASS
}
final ips = <String>[];
String? cname;
for (var i = 0; i < ancount; i++) {
final (_, next) = _readDnsName(bytes, offset);
offset = next;
if (offset + 10 > bytes.length) break;
final type = _dnsU16(bytes, offset);
final rdlen = _dnsU16(bytes, offset + 8);
offset += 10;
if (offset + rdlen > bytes.length) break;
if (type == 1 && rdlen == 4) {
ips.add(bytes.sublist(offset, offset + 4).join('.'));
} else if (type == 5 && cname == null) {
final (name, _) = _readDnsName(bytes, offset);
if (name.isNotEmpty) cname = name;
}
offset += rdlen;
}
return DnsResponse(ips: ips, cname: cname);
}

/// DoH 客户端专用连接工厂：按提供方 IP 直连，不走系统 DNS（DoH 域名本身
/// 在用户手机上解析失败），TLS 用提供方域名做 SNI 与证书校验。
/// 绝不走 _dohConnectionFactory——那会递归进 DoH 解析。
Future<ConnectionTask<Socket>> _dohIpConnectionFactory(
Uri url,
String? proxyHost,
int? proxyPort,
) async {
final ip = _dohIpByHost[url.host];
Future<Socket> connect() async {
if (ip == null) {
// 未知的 DoH 域名：走正常连接（不应发生）。
if (url.isScheme('https')) {
return SecureSocket.connect(url.host, url.port);
}
return Socket.connect(url.host, url.port);
}
final raw = await Socket.connect(ip, url.port);
if (url.isScheme('https')) {
return SecureSocket.secure(raw, host: url.host);
}
return raw;
}

return ConnectionTask.fromSocket(connect(), () {});
}

Future<String> _dohQuery(_DohUpstream upstream, String host, {int depth = 0}) async {
final client = HttpClient();
client.connectionTimeout = const Duration(seconds: 5);
client.connectionFactory = _dohIpConnectionFactory;
try {
final uri = Uri.parse(upstream.queryUrl(host));
final req = await client.getUrl(uri);
if (upstream.json) req.headers.set('Accept', 'application/dns-json');
final resp = await req.close().timeout(const Duration(seconds: 5));
if (resp.statusCode != 200) throw HttpException('DoH HTTP ${resp.statusCode}');
if (upstream.json) {
final body = await resp.transform(utf8.decoder).join();
final data = jsonDecode(body);
if (data is! Map<String, dynamic>) throw const FormatException('DoH 非 JSON');
if (data['Status'] != 0) throw Exception("DoH Status ${data['Status']}");
final ips = dohARecords(data);
if (ips.isNotEmpty) return ips.first;
final cname = dohCnameTarget(data);
if (cname != null && depth < 3) return await _dohQuery(upstream, cname, depth: depth + 1);
throw Exception('DoH 无 A 记录：$host');
}
final chunks = await resp.toList();
final bytes = chunks.expand((c) => c).toList();
final result = parseDnsResponse(bytes);
if (result.ips.isNotEmpty) return result.ips.first;
if (result.cname != null && depth < 3) {
return await _dohQuery(upstream, result.cname!, depth: depth + 1);
}
throw Exception('DoH 无 A 记录：$host');
} finally {
client.close();
}
}

Future<String> _resolveViaDoh(String host) async {
final now = DateTime.now();
final cached = _dohCache[host];
if (cached != null && now.isBefore(cached.expires)) return cached.ip;
Object? lastError;
for (final upstream in _dohUpstreams) {
try {
final ip = await _dohQuery(upstream, host);
_dohCache[host] = _DohCacheEntry(ip, now.add(const Duration(minutes: 5)));
return ip;
} catch (e) {
lastError = e;
}
}
throw Exception('DoH: cloudflare/google/alidns 均失败（$host）：$lastError');
}

bool _isDnsFailure(SocketException e) {
if (e.osError?.errorCode == 7) return true;
return e.message.contains('Failed host lookup');
}

/// HttpClient 自定义连接工厂：先走正常连接（系统 DNS）；只有 DNS 解析失败时
/// 才改走 DoH 解析后按 IP 直连。https 时 SecureSocket.secure 用原始域名做
/// SNI 与证书校验（绝不放宽校验）；http 直接连 IP。
/// 注意：HttpClient 不会再对工厂返回的 socket 做 TLS 升级，https 必须由
/// 工厂自己返回已加密的 socket（默认工厂走 SecureSocket.startConnect）。
/// 报错分阶段加前缀供诊断：DoH 解析失败带 `DoH:`，按 IP 直连失败带 `直连:`。
Future<ConnectionTask<Socket>> _dohConnectionFactory(
Uri url,
String? proxyHost,
int? proxyPort,
) async {
if (proxyHost != null) {
return ConnectionTask.fromSocket(
Socket.connect(proxyHost, proxyPort ?? 80),
() {},
);
}
final isSecure = url.isScheme('https');
Future<Socket> connect() async {
try {
if (isSecure) {
return await SecureSocket.connect(url.host, url.port);
}
return await Socket.connect(url.host, url.port);
} on SocketException catch (e) {
if (!_isDnsFailure(e)) rethrow;
final ip = await _resolveViaDoh(url.host);
try {
final raw = await Socket.connect(ip, url.port);
if (isSecure) {
return await SecureSocket.secure(raw, host: url.host);
}
return raw;
} on SocketException catch (e) {
throw Exception('直连: $e');
}
}
}
return ConnectionTask.fromSocket(connect(), () {});
}

Future<String> _getText(String url, {int timeoutSeconds = 15}) async {
final client = HttpClient();
client.connectionTimeout = Duration(seconds: timeoutSeconds);
client.connectionFactory = _dohConnectionFactory;
try {
final req = await client.getUrl(Uri.parse(url));
req.headers.set('User-Agent', _browserUa);
final resp = await req.close().timeout(Duration(seconds: timeoutSeconds));
final body = await resp.transform(utf8.decoder).join();
if (resp.statusCode!= 200) {
throw HttpException('HTTP ${resp.statusCode}');
}
return body;
} finally {
client.close();
}
}

/// 通用页面抓取：走与 _getText 相同的 HttpClient（DoH 连接工厂 +
/// 浏览器 UA + 15s 超时），供豆瓣榜单这类非 MacCMS 页面使用。
Future<String> fetchUrlText(String url, {int timeoutSeconds = 15}) =>
    _getText(url, timeoutSeconds: timeoutSeconds);

/// 采集接口客户端。
class VodApi {
VodApi(this.sources);

final SourceManager sources;

/// 最近一次首页合并拉取记下的失败：失败的源数量 + 第一个报错
/// （含源名与异常类型/信息）。latestMerged 仍把单源失败吞成空列表，
/// 只记下来供首页空态展示，不改变拉取逻辑。
int lastMergedFailedSources = 0;
String? lastMergedError;

/// 各源分类表缓存：sourceId → 叶子 id → 名称。
final Map<String, Map<int, String>> _typeNames = {};

/// 各源分类表缓存：sourceId → 全部类型。
final Map<String, List<VodType>> _types = {};

/// 备用接口域名：主域名在用户手机上 DNS 解析失败时换备用域名重试
/// （同一源，不同主机，均已实测存活）。暴风暂无已知备用域名。
static const Map<String, List<String>> _fallbackBases = {
'lz': ['https://cj.lzcaiji.com/api.php/provide/vod/'],
'ff': ['https://api.ffzyapi.com/api.php/provide/vod/'],
'zd': ['https://zuidazy.me/api.php/provide/vod/'],
'wj': ['https://api.wujinapi.me/api.php/provide/vod/'],
'sn': ['https://suoniapi.com/api.php/provide/vod/'],
};

Future<Map<String, dynamic>> _getJson(VodSource source, String query) async {
// 主域名失败（DNS 解析失败、超时、HTTP 错、接口报错）就换备用域名重试，
// 全部失败才抛最后一次的异常。用户自加的源没有备用域名，只试自身。
final candidates = <String>[
source.base,
...(_fallbackBases[source.id] ?? const <String>[]),
];
Object? lastError;
for (final base in candidates) {
try {
final text = await _getText(
'$base?$query',
timeoutSeconds: 15,
);
final data = jsonDecode(text);
if (data is! Map<String, dynamic>) throw const FormatException('非 JSON');
if (data['code'] != 1) throw Exception("${data['msg'] ?? '接口错误'}");
return data;
} catch (e) {
lastError = e;
}
}
throw lastError!;
}

/// 取某源分类表（带缓存）。
Future<List<VodType>> typesOf(VodSource source) async {
final cached = _types[source.id];
if (cached!= null) return cached;
try {
final data = await _getJson(source, 'ac=list');
final list = ((data['class'] as List?) ?? const [])
.whereType<Map<String, dynamic>>()
.map(
(c) => VodType(
id: c['type_id'] is num
? (c['type_id'] as num).toInt()
: int.tryParse('${c['type_id']}')?? 0,
pid: c['type_pid'] is num
? (c['type_pid'] as num).toInt()
: int.tryParse('${c['type_pid']}')?? 0,
name: (c['type_name'] as String?) ?? '',
),
)
.where((t) => t.id > 0 && t.name.isNotEmpty)
.toList();
_types[source.id] = list;
_typeNames[source.id] = {for (final t in list) t.id: t.name};
return list;
} catch (_) {
return const [];
}
}

Map<int, String> typeNamesOf(String sourceId) =>
_typeNames[sourceId]?? const {};

/// 按名称在某源分类表里找叶子分类 id（片库类型筛选）。
Future<int?> typeIdByName(VodSource source, String name) async {
final types = await typesOf(source);
for (final t in types) {
if (t.name == name) return t.id;
}
return null;
}

List<VodItem> _parseList(VodSource source, Map<String, dynamic> data) {
final names = typeNamesOf(source.id);
final items = <VodItem>[];
for (final raw in ((data['list'] as List?) ?? const [])) {
if (raw is! Map<String, dynamic>) continue;
final item = VodItem.fromApi(source, raw, typeNames: names);
if (item.name.isEmpty || item.vodId == 0) continue;
if (_looksAdult('${item.cls} ${item.typeName} ${item.name}')) continue;
items.add(item);
}
return items;
}

/// 最新列表（单源单页）。
Future<List<VodItem>> latest(VodSource source, {int page = 1}) async {
await typesOf(source);
final data = await _getJson(source, 'ac=videolist&pg=$page');
return _parseList(source, data);
}

/// 跨源最新（去重，保留首次出现），用于首页。
Future<List<VodItem>> latestMerged({int pagesPerSource = 2}) async {
final enabled = sources.enabled;
if (enabled.isEmpty) return const [];
lastMergedFailedSources = 0;
lastMergedError = null;
final failedSources = <String>{};
final futures = <Future<List<VodItem>>>[];
for (final s in enabled) {
for (var p = 1; p <= pagesPerSource; p++) {
futures.add(latest(s, page: p).catchError((e) {
failedSources.add(s.id);
lastMergedError ??= '${s.name}：$e';
return <VodItem>[];
}));
}
}
final results = await Future.wait(futures);
lastMergedFailedSources = failedSources.length;
final seen = <String>{};
final merged = <VodItem>[];
for (final list in results) {
for (final item in list) {
final key = normalizeTitle(item.name);
if (key.isEmpty ||!seen.add(key)) continue;
merged.add(item);
}
}
return merged;
}

/// 跨源搜索（去重，保留首次出现）。
Future<List<VodItem>> search(String keyword, {int page = 1}) async {
final q = keyword.trim();
if (q.isEmpty) return const [];
final enabled = sources.enabled;
if (enabled.isEmpty) return const [];
final enc = Uri.encodeQueryComponent(q);
final futures = enabled
.map(
(s) async {
await typesOf(s);
final data = await _getJson(
s,
'ac=videolist&wd=$enc&pg=$page',
);
return _parseList(s, data);
},
)
.map((f) => f.catchError((_) => <VodItem>[]));
final results = await Future.wait(futures);
final seen = <String>{};
final merged = <VodItem>[];
for (final list in results) {
for (final item in list) {
final key = normalizeTitle(item.name);
if (key.isEmpty ||!seen.add(key)) continue;
merged.add(item);
}
}
return merged;
}

/// 片库：按叶子分类名在各源分别取 t=分类 id 再合并；年份/地区在客户端过滤。
Future<List<VodItem>> library({
required String genreName,
int page = 1,
String year = '',
String area = '',
}) async {
final enabled = sources.enabled;
if (enabled.isEmpty) return const [];
final futures = <Future<List<VodItem>>>[];
for (final s in enabled) {
futures.add(
() async {
final typeId = await typeIdByName(s, genreName);
if (typeId == null) return <VodItem>[];
final data = await _getJson(s, 'ac=videolist&t=$typeId&pg=$page');
return _parseList(s, data);
}().catchError((_) => <VodItem>[]),
);
}
final results = await Future.wait(futures);
final seen = <String>{};
final merged = <VodItem>[];
for (final list in results) {
for (final item in list) {
if (year.isNotEmpty && item.year!= year) continue;
if (area.isNotEmpty &&!item.area.contains(area)) continue;
final key = normalizeTitle(item.name);
if (key.isEmpty ||!seen.add(key)) continue;
merged.add(item);
}
}
return merged;
}

/// 详情（单源）。
Future<VodItem> detail(VodSource source, int vodId) async {
await typesOf(source);
final data = await _getJson(source, 'ac=detail&ids=$vodId');
final list = ((data['list'] as List?) ?? const []);
if (list.isEmpty || list.first is! Map<String, dynamic>) {
throw Exception('详情为空');
}
return VodItem.fromApi(
source,
list.first as Map<String, dynamic>,
typeNames: typeNamesOf(source.id),
);
}

/// 同名片子在其他启用源里的详情（用于详情页换源）。
Future<List<VodItem>> sameTitleElsewhere(VodItem item) async {
final others = sources.enabled
.where((s) => s.id!= item.sourceId)
.toList();
if (others.isEmpty) return const [];
final enc = Uri.encodeQueryComponent(item.name);
final futures = others.map((s) async {
try {
final data = await _getJson(s, 'ac=videolist&wd=$enc&pg=1');
final list = _parseList(s, data);
for (final cand in list) {
if (normalizeTitle(cand.name) == normalizeTitle(item.name)) {
return await detail(s, cand.vodId);
}
}
} catch (_) {
// 某个源失败不影响其他源。
}
return null;
});
final results = await Future.wait(futures);
return results.whereType<VodItem>().toList();
}
}
