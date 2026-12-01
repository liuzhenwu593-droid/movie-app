/// Home tab — matches the reference app layout:
/// search bar (rotating placeholder) + 精片单， category tabs,
/// hero banner carousel, 短剧 / 一起看 quick entries,
/// 近期热播 / 最新上映 / 最近更新 horizontal rows.
library;

import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../api.dart';
import '../download.dart';
import '../player_settings.dart';
import '../store.dart';
import '../widgets.dart';
import 'detail_page.dart';
import 'douban_page.dart';
import 'library_page.dart';
import 'search_page.dart';

const _homeTabs = ['主页', '电影', '剧集', '动漫', '综艺', '少儿', '纪录片'];

/// Tab name → keywords matched against top-level type names in a
/// source's class list (e.g. 连续剧/电视剧 both mean 剧集）.
const Map<String, List<String>> _tabKeywords = {
  '电影': ['电影'],
  '剧集': ['连续剧', '电视剧'],
  '动漫': ['动漫'],
  '综艺': ['综艺'],
  '少儿': ['少儿', '儿童'],
  '纪录片': ['纪录'],
  '短剧': ['短剧'],
};

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.api,
    required this.sources,
    required this.favorites,
    required this.watch,
    required this.settings,
    required this.downloads,
    required this.searchHistory,
  });

  final VodApi api;
  final SourceManager sources;
  final FavoritesStore favorites;
  final WatchStore watch;
  final PlayerSettings settings;
  final DownloadManager downloads;
  final SearchHistoryStore searchHistory;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<VodItem> _all = [];
  bool _loading = true;
  String? _error;
  String _tab = '主页';

  /// Top-level type id per tab, resolved from the first enabled source's
  /// class list (falls back to the MacCMS default ids).
  Map<String, int> _parentIds = {};
  int _categoryPage = 2;
  bool _loadingMoreCategory = false;

  final PageController _bannerController = PageController();
  Timer? _bannerTimer;
  int _bannerIndex = 0;
  Timer? _placeholderTimer;
  int _placeholderIndex = 0;

  List<String> get _placeholders {
    if (_all.isEmpty) return const ['搜片名、演员…'];
    return _all.take(6).map((v) => v.name).toList();
  }

  @override
  void initState() {
    super.initState();
    _load();
    _bannerTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || _bannerItems.isEmpty) return;
      final next = (_bannerIndex + 1) % _bannerItems.length;
      _bannerController.animateToPage(
        next,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeInOut,
      );
    });
    _placeholderTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (mounted) setState(() => _placeholderIndex++);
    });
  }

  @override
  void dispose() {
    _bannerTimer?.cancel();
    _placeholderTimer?.cancel();
    _bannerController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await widget.api.latestMerged(pagesPerSource: 2);
      await _resolveParentIds();
      if (!mounted) return;
      if (items.isEmpty && widget.sources.enabled.isNotEmpty) {
        // 全部源都拉失败时 merged 是空列表：别画空白页，
        // 走已有的报错 UI（文案 + 重试按钮），把真实原因露出来。
        // 报错原文照单全放（异常类型 + 信息）：这行字就是定位原因的依据，
        // 报错 UI 的 Text 会自动换行，不截断。
        final detail = widget.api.lastMergedError;
        final total = widget.sources.enabled.length;
        setState(() {
          _all = items;
          _loading = false;
          _categoryPage = 2;
          _error = detail == null
              ? '$total 个源都没拉到数据，请检查网络后重试'
              : '$total 个源都没拉到数据：$detail';
        });
        return;
      }
      setState(() {
        _all = items;
        _loading = false;
        _categoryPage = 2;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '加载失败：$e';
      });
    }
  }

  Future<void> _resolveParentIds() async {
    final enabled = widget.sources.enabled;
    if (enabled.isEmpty) return;
    final types = await widget.api.typesOf(enabled.first);
    final map = <String, int>{};
    for (final entry in _tabKeywords.entries) {
      for (final t in types) {
        if (t.pid == 0 && entry.value.any((k) => t.name.contains(k))) {
          map[entry.key] = t.id;
          break;
        }
      }
    }
    // Fall back to the MacCMS default parent ids for the big four.
    for (final e in homeCategoryParents.entries) {
      map.putIfAbsent(e.key, () => e.value);
    }
    _parentIds = map;
  }

  List<VodItem> get _tabItems {
    if (_tab == '主页') return _all;
    final pid = _parentIds[_tab];
    if (pid == null) return const [];
    return _all.where((v) => v.typeId1 == pid).toList();
  }

  List<VodItem> get _bannerItems => _tabItems.take(5).toList();

  List<VodItem> _ofParent(int pid) =>
      _all.where((v) => v.typeId1 == pid).take(10).toList();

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

  void _openLibrary({String? genre}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LibraryPage(
          api: widget.api,
          sources: widget.sources,
          favorites: widget.favorites,
          watch: widget.watch,
          settings: widget.settings,
          downloads: widget.downloads,
          searchHistory: widget.searchHistory,
          initialGenre: genre,
        ),
      ),
    );
  }

  void _openDouban() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DoubanPage(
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

  void _openSearch({String? query}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SearchPage(
          api: widget.api,
          favorites: widget.favorites,
          watch: widget.watch,
          settings: widget.settings,
          downloads: widget.downloads,
          searchHistory: widget.searchHistory,
          initialQuery: query,
        ),
      ),
    );
  }

  Future<void> _loadMoreCategory() async {
    if (_loadingMoreCategory) return;
    setState(() => _loadingMoreCategory = true);
    try {
      final next = _categoryPage + 1;
      final more = <VodItem>[];
      for (final s in widget.sources.enabled) {
        try {
          more.addAll(await widget.api.latest(s, page: next));
          more.addAll(await widget.api.latest(s, page: next + 1));
        } catch (_) {}
      }
      final seen = _all.map((v) => normalizeTitle(v.name)).toSet();
      for (final item in more) {
        if (seen.add(normalizeTitle(item.name))) _all.add(item);
      }
      if (mounted) {
        setState(() {
          _categoryPage = next + 1;
          _loadingMoreCategory = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingMoreCategory = false);
    }
  }

  Future<void> _openShortDrama() async {
    // 短剧分类存在与否看各源分类表；没有就退回按关键词搜索。
    var hasShort = false;
    for (final s in widget.sources.enabled) {
      final id = await widget.api.typeIdByName(s, '短剧');
      if (id != null) {
        hasShort = true;
        break;
      }
    }
    if (!mounted) return;
    if (hasShort) {
      _openLibrary(genre: '短剧');
    } else {
      _openSearch(query: '短剧');
    }
  }

  @override
  Widget build(BuildContext context) {
    final placeholders = _placeholders;
    final placeholder = placeholders[_placeholderIndex % placeholders.length];
    return RefreshIndicator(
      onRefresh: _load,
      // CustomScrollView 不像 ListView 会自动避开 MediaQuery 遮挡
      // （框架文档原话），搜索栏会被状态栏盖住：这里用 SafeArea
      // 在顶上垫出状态栏高度。只垫顶上，底部交给底栏。
      child: SafeArea(
        top: true,
        bottom: false,
        left: false,
        right: false,
        child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => _openSearch(),
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        height: 38,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.search,
                              size: 18,
                              color: Colors.grey.shade600,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                placeholder,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.grey.shade600,
                                  fontSize: 13.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  InkWell(
                    onTap: () => _openLibrary(),
                    child: const Text(
                      '精片单',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                children: _homeTabs.map((tab) {
                  final selected = _tab == tab;
                  return InkWell(
                    onTap: () => setState(() => _tab = tab),
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        tab,
                        style: TextStyle(
                          fontSize: selected ? 16 : 14.5,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w400,
                          color: selected ? Colors.black : Colors.grey.shade700,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
          if (_loading)
            const SliverFillRemaining(
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            SliverFillRemaining(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(onPressed: _load, child: const Text('重试')),
                  ],
                ),
              ),
            )
          else if (_tab == '主页')
            ..._buildHomeSections()
          else
            ..._buildCategoryGrid(),
        ],
        ),
      ),
    );
  }

  List<Widget> _buildHomeSections() {
    final banner = _bannerItems;
    final hot = _ofParent(2); // 剧集
    final movies = _ofParent(1); // 电影
    final recent = _all.take(10).toList();
    return [
      if (banner.isNotEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: PageView.builder(
                  controller: _bannerController,
                  itemCount: banner.length,
                  onPageChanged: (i) => setState(() => _bannerIndex = i),
                  itemBuilder: (context, i) {
                    final item = banner[i];
                    return InkWell(
                      onTap: () => _openDetail(item),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          CachedNetworkImage(
                            imageUrl: item.picUrl,
                            fit: BoxFit.cover,
                            placeholder: (context, _) =>
                                Container(color: Colors.grey.shade200),
                            errorWidget: (context, _, _) => Container(
                              color: Colors.grey.shade200,
                              child: const Icon(Icons.movie_outlined),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(
                                12,
                                24,
                                12,
                                10,
                              ),
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [Colors.transparent, Colors.black87],
                                ),
                              ),
                              child: Text(
                                item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          if (item.remarks.isNotEmpty)
                            Positioned(
                              right: 10,
                              bottom: 40,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black54,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  item.remarks,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: Row(
            children: [
              _QuickEntry(
                icon: Icons.theater_comedy_outlined,
                label: '短剧',
                onTap: _openShortDrama,
              ),
              const SizedBox(width: 24),
              _QuickEntry(
                icon: Icons.play_circle_outline,
                label: '一起看',
                onTap: () {
                  if (banner.isNotEmpty) _openDetail(banner.first);
                },
              ),
              const SizedBox(width: 24),
              _QuickEntry(
                icon: Icons.leaderboard_outlined,
                label: '豆瓣榜单',
                onTap: _openDouban,
              ),
            ],
          ),
        ),
      ),
      if (hot.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: SectionHeader(
            title: '近期热播',
            onMore: () => _openLibrary(genre: '国产剧'),
          ),
        ),
        SliverToBoxAdapter(
          child: PosterRow(items: hot, onTap: _openDetail),
        ),
      ],
      if (movies.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: SectionHeader(
            title: '最新上映',
            onMore: () => _openLibrary(genre: '动作片'),
          ),
        ),
        SliverToBoxAdapter(
          child: PosterRow(items: movies, onTap: _openDetail),
        ),
      ],
      if (recent.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: SectionHeader(title: '最近更新', onMore: () => _openLibrary()),
        ),
        SliverToBoxAdapter(
          child: PosterRow(items: recent, onTap: _openDetail),
        ),
      ],
      const SliverToBoxAdapter(child: SizedBox(height: 16)),
    ];
  }

  List<Widget> _buildCategoryGrid() {
    final items = _tabItems;
    return [
      if (items.isEmpty)
        const SliverFillRemaining(
          child: Center(child: Text('这个分类暂时没有内容，换个源试试')),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 12,
              crossAxisSpacing: 10,
              childAspectRatio: 0.62,
            ),
            delegate: SliverChildBuilderDelegate((context, i) {
              if (i == items.length) {
                return Center(
                  child: _loadingMoreCategory
                      ? const CircularProgressIndicator()
                      : TextButton(
                          onPressed: _loadMoreCategory,
                          child: const Text('加载更多'),
                        ),
                );
              }
              return VodCard(
                item: items[i],
                onTap: () => _openDetail(items[i]),
              );
            }, childCount: items.length + 1),
          ),
        ),
    ];
  }
}

class _QuickEntry extends StatelessWidget {
  const _QuickEntry({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: Colors.black87),
            const SizedBox(width: 4),
            Text(label, style: const TextStyle(fontSize: 13.5)),
          ],
        ),
      ),
    );
  }
}
