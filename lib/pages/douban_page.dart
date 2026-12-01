/// 豆瓣榜单页：最新电影 / 热门电影 / 最新电视剧 / 热门电视剧。
/// 榜单只做发现：点条目按片名在现有 MacCMS 源里搜索，走正常搜索/播放流程。
/// 每个榜独立加载，失败显示原文 + 重试（与首页空态同一模式）。
library;

import 'package:flutter/material.dart';

import '../api.dart';
import '../douban.dart';
import '../download.dart';
import '../player_settings.dart';
import '../store.dart';
import '../widgets.dart';
import 'search_page.dart';

class DoubanPage extends StatelessWidget {
  const DoubanPage({
    super.key,
    required this.api,
    required this.favorites,
    required this.watch,
    required this.settings,
    required this.downloads,
    required this.searchHistory,
  });

  final VodApi api;
  final FavoritesStore favorites;
  final WatchStore watch;
  final PlayerSettings settings;
  final DownloadManager downloads;
  final SearchHistoryStore searchHistory;

  @override
  Widget build(BuildContext context) {
    final client = DoubanClient();
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('豆瓣榜单'),
          bottom: const TabBar(
            tabs: [
              Tab(text: '最新电影'),
              Tab(text: '热门电影'),
              Tab(text: '最新电视剧'),
              Tab(text: '热门电视剧'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _DoubanList(
              load: client.newMovies,
              onTap: (title) => _openSearch(context, title),
            ),
            _DoubanList(
              load: client.weeklyMovies,
              onTap: (title) => _openSearch(context, title),
            ),
            _DoubanList(
              load: client.tvLatest,
              onTap: (title) => _openSearch(context, title),
            ),
            _DoubanList(
              load: client.tvHot,
              onTap: (title) => _openSearch(context, title),
            ),
          ],
        ),
      ),
    );
  }

  void _openSearch(BuildContext context, String title) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SearchPage(
          api: api,
          favorites: favorites,
          watch: watch,
          settings: settings,
          downloads: downloads,
          searchHistory: searchHistory,
          initialQuery: title,
        ),
      ),
    );
  }
}

/// 一个榜单列表：加载中转圈；失败显示原文 + 重试；成功画 3 列海报卡。
class _DoubanList extends StatefulWidget {
  const _DoubanList({required this.load, required this.onTap});

  final Future<List<DoubanItem>> Function() load;
  final void Function(String title) onTap;

  @override
  State<_DoubanList> createState() => _DoubanListState();
}

class _DoubanListState extends State<_DoubanList> {
  List<DoubanItem>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _items = null;
      _error = null;
    });
    try {
      final items = await widget.load();
      if (!mounted) return;
      setState(() => _items = items);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: _load, child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    final items = _items;
    if (items == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(
        12,
        12,
        12,
        // 显式 padding 会覆盖 ScrollView 自动的 MediaQuery 内边距，
        // 底部要手动补上系统导航栏高度，否则最后一行会被手势条盖住。
        12 + MediaQuery.paddingOf(context).bottom,
      ),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 12,
        crossAxisSpacing: 10,
        childAspectRatio: 0.58,
      ),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final item = items[i];
        return VodCard(
          item: item.toVodItem(),
          onTap: () => widget.onTap(item.title),
        );
      },
    );
  }
}
