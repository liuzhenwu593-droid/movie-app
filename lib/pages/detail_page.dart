/// Detail page, redesigned to the reference recording (2026-11-29):
/// the player sits on top of the page (no AppBar — the player top bar
/// provides back / danmaku / settings), below it tabs 视频 / 评论 / 一起看
/// and the title, actions, source switcher, episode grid and related rows.
///
/// 评论 and 一起看 have no data source: 评论 shows an empty state
/// (the MacCMS APIs carry no comments), 一起看 needs a sync backend and
/// is marked unavailable. Danmaku comes from dandanplay (see danmaku.dart)
/// and appears only when that lookup finds data for the episode.
library;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../api.dart';
import '../download.dart';
import '../player_settings.dart';
import '../store.dart';
import '../widgets.dart';
import '../widgets/player_view.dart';
import 'search_page.dart';

/// Friendly line names for the raw play-from labels the sources send
/// (lzm3u8 / ffm3u8 / bfzym3u8 ...). Unknown labels pass through raw.
String friendlyGroupName(String from, String sourceName) {
  final f = from.toLowerCase();
  if (f.contains('liangzi') || f.contains('lzm3u8')) return '量子';
  if (f.contains('feifan') || f.contains('ffm3u8')) return '非凡';
  if (f.contains('baofeng') || f.contains('bfzym3u8')) return '暴风';
  if (f.contains('wujin') || f.contains('wjm3u8')) return '无尽';
  if (f.contains('zuid')) return '最大';
  if (f.contains('suoni') || f.contains('snm3u8')) return '索尼';
  if (from.startsWith('线路')) return sourceName;
  return from;
}

class DetailPage extends StatefulWidget {
  const DetailPage({
    super.key,
    required this.item,
    required this.api,
    required this.favorites,
    required this.watch,
    required this.settings,
    required this.downloads,
    required this.searchHistory,
    this.initialEpisodeName,
  });

  final VodItem item;
  final VodApi api;
  final FavoritesStore favorites;
  final WatchStore watch;
  final PlayerSettings settings;
  final DownloadManager downloads;
  final SearchHistoryStore searchHistory;

  /// Open directly on this episode (used by the downloads page).
  final String? initialEpisodeName;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  final _playerKey = GlobalKey<PlayerViewState>();

  late VodItem _current;
  List<PlayGroup> _groups = [];
  int _groupIndex = 0;
  bool _loadingDetail = true;
  String? _detailError;
  bool _descExpanded = false;

  /// Same title on other enabled sources (for 换源）.
  List<VodItem> _alternates = [];
  bool _loadingAlternates = false;

  /// 0 = 视频， 1 = 评论， 2 = 一起看.
  int _tab = 0;
  bool _fullscreen = false;
  bool _playerStarted = false;
  int _currentEpisodeIndex = 0;
  Size? _videoSize;
  bool _danmakuAvailable = false;

  List<VodItem> _related = [];
  bool _loadingRelated = false;
  Orientation? _lastOrientation;

  @override
  void initState() {
    super.initState();
    widget.settings.addListener(_onSettingsChanged);
    _current = widget.item;
    _loadDetail();
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.settings.removeListener(_onSettingsChanged);
    super.dispose();
  }

  int _resumeIndex(List<VodEpisode> episodes) {
    if (widget.initialEpisodeName != null) {
      final i = episodes.indexWhere(
        (e) => e.name == widget.initialEpisodeName,
      );
      if (i >= 0) return i;
    }
    final resume = widget.watch.latestForTitle(_current.key);
    if (resume == null) return 0;
    final i = episodes.indexWhere((e) => e.name == resume.episodeName);
    return i < 0 ? 0 : i;
  }

  Future<void> _loadDetail() async {
    setState(() {
      _loadingDetail = true;
      _detailError = null;
    });
    try {
      final source = widget.api.sources.byId(_current.sourceId);
      VodItem detail;
      if (source == null) {
        detail = _current;
      } else {
        detail = await widget.api.detail(source, _current.vodId);
      }
      if (!mounted) return;
      final groups = parsePlayGroups(detail.playFrom, detail.playUrl);
      final wasStarted = _playerStarted;
      setState(() {
        _current = detail;
        _groups = groups;
        _groupIndex = 0;
        _loadingDetail = false;
        if (groups.isNotEmpty) {
          _currentEpisodeIndex = _resumeIndex(groups[0].episodes);
        }
      });
      if (wasStarted && groups.isNotEmpty) {
        await _playerKey.currentState?.loadEpisodes(
          groups[0].episodes,
          groups[0].from,
          initialIndex: _currentEpisodeIndex,
        );
      }
      _loadAlternates();
      _loadRelated();
    } catch (e) {
      if (!mounted) return;
      final groups = parsePlayGroups(_current.playFrom, _current.playUrl);
      setState(() {
        _groups = groups;
        _loadingDetail = false;
        _detailError = '详情加载失败：$e';
        if (groups.isNotEmpty) {
          _currentEpisodeIndex = _resumeIndex(groups[0].episodes);
        }
      });
    }
  }

  Future<void> _loadAlternates() async {
    if (_loadingAlternates) return;
    _loadingAlternates = true;
    try {
      final list = await widget.api.sameTitleElsewhere(_current);
      if (mounted) setState(() => _alternates = list);
    } catch (_) {
      // 换源是加分项：失败就当没有。
    } finally {
      _loadingAlternates = false;
    }
  }

  Future<void> _loadRelated() async {
    if (_loadingRelated) return;
    _loadingRelated = true;
    try {
      final source = widget.api.sources.byId(_current.sourceId);
      if (source == null) return;
      final seen = <String>{normalizeTitle(_current.name)};
      final out = <VodItem>[];
      for (var page = 1; page <= 2 && out.length < 8; page++) {
        final list = await widget.api.latest(source, page: page);
        for (final item in list) {
          if (item.typeId1 != _current.typeId1) continue;
          final key = normalizeTitle(item.name);
          if (key.isEmpty || !seen.add(key)) continue;
          out.add(item);
        }
      }
      if (mounted) setState(() => _related = out);
    } catch (_) {
      // 相关推荐失败不影响正片。
    } finally {
      _loadingRelated = false;
    }
  }

  void _switchSource(VodItem alt) {
    setState(() {
      _current = alt;
      _groups = parsePlayGroups(alt.playFrom, alt.playUrl);
      _groupIndex = 0;
      _alternates = [];
      _related = [];
      if (_groups.isNotEmpty) {
        _currentEpisodeIndex = _resumeIndex(_groups[0].episodes);
      }
    });
    _loadDetail();
  }

  Future<void> _switchGroup(int index) async {
    if (index == _groupIndex || index >= _groups.length) return;
    setState(() {
      _groupIndex = index;
      _currentEpisodeIndex = 0;
    });
    await _playerKey.currentState?.loadEpisodes(
      _groups[index].episodes,
      _groups[index].from,
      initialIndex: 0,
    );
  }

  Future<void> _playEpisode(int index) async {
    setState(() => _currentEpisodeIndex = index);
    await _playerKey.currentState?.playEpisode(index);
  }

  void _openDetail(VodItem item) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DetailPage(
          item: item,
          api: widget.api,
          favorites: widget.favorites,
          watch: widget.watch,
          settings: widget.settings,
          downloads: widget.downloads,
          searchHistory: widget.searchHistory,
        ),
      ),
    );
  }

  void _onOrientation(Orientation orientation) {
    if (!widget.settings.autoRotate || !_playerStarted) return;
    if (_lastOrientation == orientation) return;
    final was = _lastOrientation;
    _lastOrientation = orientation;
    if (was == null) return;
    if (orientation == Orientation.landscape && !_fullscreen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _playerKey.currentState?.enterFullscreen();
      });
    } else if (orientation == Orientation.portrait && _fullscreen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _playerKey.currentState?.exitFullscreen();
      });
    }
  }

  Widget _buildPlayer() {
    final episodes = _groups.isEmpty
        ? const <VodEpisode>[]
        : _groups[_groupIndex.clamp(0, _groups.length - 1)].episodes;
    if (episodes.isEmpty) {
      return Container(
        color: Colors.black,
        child: const AspectRatio(
          aspectRatio: 16 / 9,
          child: Center(
            child: Text('暂无播放地址，换个源试试', style: TextStyle(color: Colors.white70)),
          ),
        ),
      );
    }
    final player = PlayerView(
      key: _playerKey,
      video: _current,
      episodes: episodes,
      initialIndex: _currentEpisodeIndex,
      groupLabel: _groups[_groupIndex].from,
      favorites: widget.favorites,
      watch: widget.watch,
      settings: widget.settings,
      downloads: widget.downloads,
      onEpisodeChanged: (i) {
        if (mounted) setState(() => _currentEpisodeIndex = i);
      },
      onFullscreenChanged: (full) {
        if (mounted) setState(() => _fullscreen = full);
      },
      onVideoSizeChanged: (size) {
        if (mounted) setState(() => _videoSize = size);
      },
      onDanmakuAvailableChanged: (available) {
        if (mounted) setState(() => _danmakuAvailable = available);
      },
    );
    // First mount: mark started (after the frame, so auto-rotate doesn't
    // fire on the initial build).
    if (!_playerStarted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _playerStarted = true);
      });
    }
    return player;
  }

  String get _qualityLabel {
    final size = _videoSize;
    if (size == null || size.height <= 0) return '';
    final h = size.height.round();
    final w = size.width.round();
    final label = h >= 2160
        ? '4K'
        : h >= 1080
            ? '1080P'
            : h >= 720
                ? '720P'
                : '${h}P';
    return '$label ${w}x$h';
  }

  @override
  Widget build(BuildContext context) {
    if (_fullscreen) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: _buildPlayer(),
      );
    }
    return OrientationBuilder(
      builder: (context, orientation) {
        _onOrientation(orientation);
        return Scaffold(
          body: SafeArea(
            top: false,
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                _buildPlayer(),
                if (_loadingDetail)
                  const LinearProgressIndicator(minHeight: 2),
                _buildTabRow(),
                if (_tab == 0) ..._buildVideoTab() else if (_tab == 1)
                  _buildCommentsTab()
                else
                  _buildWatchTogetherTab(),
                const SizedBox(height: 24),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildTabRow() {
    Widget tabButton(String label, int index) {
      final selected = _tab == index;
      return InkWell(
        onTap: () => setState(() => _tab = index),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 15,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
              color: selected ? Colors.black : Colors.grey.shade600,
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
      ),
      child: Row(
        children: [
          tabButton('视频', 0),
          tabButton('评论', 1),
          tabButton('一起看', 2),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: OutlinedButton(
              onPressed: () {
                if (_danmakuAvailable) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('发弹幕需要登录弹弹 play，暂不支持发送')),
                  );
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('当前剧集无弹幕数据')),
                  );
                }
              },
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              child: const Text('发弹幕', style: TextStyle(fontSize: 12.5)),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildVideoTab() {
    final item = _current;
    final isFav = widget.favorites.isFavorite(item.key);
    final groups = _groups;
    final episodes = groups.isEmpty
        ? const <VodEpisode>[]
        : groups[_groupIndex.clamp(0, groups.length - 1)].episodes;
    final downloadId = episodes.isEmpty
        ? ''
        : '${item.key}|${episodes[_currentEpisodeIndex.clamp(0, episodes.length - 1)].name}';
    final quality = _qualityLabel;

    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 64,
                child: AspectRatio(
                  aspectRatio: 2 / 3,
                  child: CachedNetworkImage(
                    imageUrl: item.picUrl,
                    fit: BoxFit.cover,
                    placeholder: (context, _) =>
                        Container(color: Colors.grey.shade200),
                    errorWidget: (context, _, _) => Container(
                      color: Colors.grey.shade200,
                      child: const Icon(Icons.broken_image_outlined),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (item.metaLine.isNotEmpty) item.metaLine,
                      if (quality.isNotEmpty) quality,
                    ].join(' · '),
                    style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
                  ),
                  if (item.remarks.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      item.remarks,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Colors.redAccent.shade700,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: Colors.grey),
          ],
        ),
      ),
      if (item.desc.isNotEmpty) ...[
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: InkWell(
            onTap: () => setState(() => _descExpanded = !_descExpanded),
            child: Text(
              item.desc,
              maxLines: _descExpanded ? null : 2,
              overflow: _descExpanded ? null : TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: Colors.grey.shade700,
                height: 1.5,
              ),
            ),
          ),
        ),
      ],
      const SizedBox(height: 6),
      _buildActionRow(isFav, downloadId, episodes),
      if (_detailError != null && episodes.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            _detailError!,
            style: const TextStyle(color: Colors.redAccent),
          ),
        ),
      if (groups.length > 1) ...[
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              const Text(
                '播放源',
                style: TextStyle(fontSize: 13, color: Colors.grey),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < groups.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(
                              '${friendlyGroupName(groups[i].from, item.sourceName)} ${groups[i].episodes.length}',
                            ),
                            selected: i == _groupIndex,
                            showCheckmark: false,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) => _switchGroup(i),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: Text(
            '无法播放请切换线路或换源',
            style: TextStyle(fontSize: 11, color: Colors.grey),
          ),
        ),
      ],
      if (_alternates.isNotEmpty) ...[
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              const Text(
                '换源',
                style: TextStyle(fontSize: 13, color: Colors.grey),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _alternates
                        .map(
                          (alt) => Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ActionChip(
                              label: Text(alt.sourceName),
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _switchSource(alt),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 14),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            const Text(
              '选集',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            const Spacer(),
            if (_loadingDetail)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            if (episodes.isNotEmpty)
              InkWell(
                onTap: () =>
                    _playerKey.currentState?.openEpisodeSheet(),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '共${episodes.length}集',
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade600,
                      ),
                    ),
                    Icon(
                      Icons.chevron_right,
                      size: 16,
                      color: Colors.grey.shade600,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      if (episodes.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 12),
          child: Text('暂无播放地址，换个源试试'),
        )
      else
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 5,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 1.6,
            ),
            itemCount: episodes.length,
            itemBuilder: (context, i) {
              final ep = episodes[i];
              final selected = i == _currentEpisodeIndex;
              final watched = widget.watch.resumeForEpisode(
                '${item.key}|${ep.name}',
              );
              return FilledButton.tonal(
                onPressed: () => _playEpisode(i),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  backgroundColor: selected ? Colors.redAccent : null,
                  foregroundColor: selected ? Colors.white : null,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: Text(
                  ep.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: selected
                        ? Colors.white
                        : (watched != null ? Colors.redAccent : null),
                  ),
                ),
              );
            },
          ),
        ),
      if (widget.settings.showRelated && _related.isNotEmpty) ...[
        SectionHeader(
          title: '相关推荐',
          onMore: () => _openDetail(_related.first),
        ),
        PosterRow(items: _related, onTap: _openDetail),
      ],
    ];
  }

  Widget _buildActionRow(
    bool isFav,
    String downloadId,
    List<VodEpisode> episodes,
  ) {
    Widget action(IconData icon, String label, VoidCallback onTap,
        {Color? color}) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 22, color: color ?? Colors.black87),
              const SizedBox(height: 3),
              Text(label, style: const TextStyle(fontSize: 11.5)),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          action(
            isFav ? Icons.star : Icons.star_border,
            '收藏',
            () async {
              await widget.favorites.toggle(_current);
              if (mounted) setState(() {});
            },
            color: isFav ? Colors.amber : null,
          ),
          AnimatedBuilder(
            animation: widget.downloads,
            builder: (context, _) {
              final dl = downloadId.isEmpty
                  ? null
                  : widget.downloads.downloadFor(downloadId);
              final pct = dl == null
                  ? null
                  : (dl.progress * 100).round();
              return action(
                dl?.status == DownloadStatus.done
                    ? Icons.check_circle
                    : Icons.download_outlined,
                dl?.status == DownloadStatus.downloading
                    ? '下载中 $pct%'
                    : dl?.status == DownloadStatus.done
                        ? '已下载'
                        : '下载',
                () {
                  if (episodes.isEmpty) return;
                  if (dl?.status == DownloadStatus.done) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已下载到本机，可离线播放')),
                    );
                    return;
                  }
                  if (dl?.status == DownloadStatus.downloading) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('正在下载中…')),
                    );
                    return;
                  }
                  final ep = episodes[
                      _currentEpisodeIndex.clamp(0, episodes.length - 1)];
                  widget.downloads.start(
                    _current,
                    ep,
                    _groups[_groupIndex].from,
                  );
                },
                color: dl?.status == DownloadStatus.done
                    ? Colors.green
                    : null,
              );
            },
          ),
          action(Icons.fast_forward_outlined, '跳过', () {
            _playerKey.currentState?.skipIntro();
          }),
          action(Icons.share_outlined, '分享', () {
            Share.share(
              '《${_current.name}》${_current.metaLine.isNotEmpty ? '（${_current.metaLine}）' : ''}\n来自影视 App',
            );
          }),
          action(Icons.search, '搜索', () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => SearchPage(
                  api: widget.api,
                  favorites: widget.favorites,
                  watch: widget.watch,
                  settings: widget.settings,
                  downloads: widget.downloads,
                  searchHistory: widget.searchHistory,
                  initialQuery: _current.name,
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildCommentsTab() {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 48, horizontal: 24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.comment_outlined, size: 40, color: Colors.grey),
            SizedBox(height: 12),
            Text('暂无评论', style: TextStyle(color: Colors.grey)),
            SizedBox(height: 4),
            Text(
              '片源不提供评论数据',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWatchTogetherTab() {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 48, horizontal: 24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.group_outlined, size: 40, color: Colors.grey),
            SizedBox(height: 12),
            Text('一起看暂未开放', style: TextStyle(color: Colors.grey)),
            SizedBox(height: 4),
            Text(
              '一起看需要服务端同步房间，暂不支持',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }
}
