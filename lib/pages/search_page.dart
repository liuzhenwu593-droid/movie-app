/// Search page — matches the reference app: search field on top,
/// 实时热搜 ranked list (two columns, top 3 in red), search history
/// chips below, merged cross-source results in a grid.
library;

import 'package:flutter/material.dart';

import '../api.dart';
import '../download.dart';
import '../player_settings.dart';
import '../store.dart';
import '../widgets.dart';
import 'detail_page.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    required this.api,
    required this.favorites,
    required this.watch,
    required this.settings,
    required this.downloads,
    required this.searchHistory,
    this.initialQuery,
  });

  final VodApi api;
  final FavoritesStore favorites;
  final WatchStore watch;
  final PlayerSettings settings;
  final DownloadManager downloads;
  final SearchHistoryStore searchHistory;
  final String? initialQuery;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final TextEditingController _controller = TextEditingController();
  List<VodItem> _hot = [];
  List<VodItem> _results = [];
  bool _searching = false;
  bool _searched = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadHot();
    if (widget.initialQuery != null && widget.initialQuery!.isNotEmpty) {
      _controller.text = widget.initialQuery!;
      _doSearch(widget.initialQuery!);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 热搜榜：取各源最新去重后的前 12 个标题（真实数据，无官方热搜接口）。
  Future<void> _loadHot() async {
    try {
      final items = await widget.api.latestMerged(pagesPerSource: 1);
      if (mounted) setState(() => _hot = items.take(12).toList());
    } catch (_) {
      // 热搜是点缀：失败不挡搜索。
    }
  }

  Future<void> _doSearch(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    setState(() {
      _searching = true;
      _searched = true;
      _error = null;
    });
    await widget.searchHistory.add(q);
    try {
      final results = await widget.api.search(q);
      if (!mounted) return;
      setState(() {
        _results = results;
        _searching = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _error = '搜索失败：$e';
      });
    }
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _controller,
          autofocus: widget.initialQuery == null,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: '搜片名、演员…',
            hintStyle: TextStyle(color: Colors.grey.shade500, fontSize: 14),
            filled: true,
            fillColor: Colors.grey.shade100,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 8,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(20),
              borderSide: BorderSide.none,
            ),
            prefixIcon: const Icon(Icons.search, size: 20),
            suffixIcon: _controller.text.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () {
                      _controller.clear();
                      setState(() {
                        _results = [];
                        _searched = false;
                      });
                    },
                  ),
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: _doSearch,
        ),
        actions: [
          TextButton(
            onPressed: () => _doSearch(_controller.text),
            child: const Text('搜索'),
          ),
        ],
      ),
      body: _searched ? _buildResults() : _buildHot(),
    );
  }

  Widget _buildResults() {
    if (_searching) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => _doSearch(_controller.text),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (_results.isEmpty) {
      return const Center(child: Text('没找到，换个关键词试试'));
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
      itemCount: _results.length,
      itemBuilder: (context, i) => VodCard(
        item: _results[i],
        showSource: true,
        onTap: () => _openDetail(_results[i]),
      ),
    );
  }

  Widget _buildHot() {
    return ListView(
      padding: EdgeInsets.fromLTRB(
        12,
        8,
        12,
        // 显式 padding 会覆盖 ScrollView 自动的 MediaQuery 内边距，
        // 底部要手动补上系统导航栏高度，否则最下面会被手势条盖住。
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        Row(
          children: [
            const Text(
              '实时热搜',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const Spacer(),
            if (_hot.isEmpty)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (_hot.isNotEmpty)
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 2,
              crossAxisSpacing: 16,
              childAspectRatio: 6.5,
            ),
            itemCount: _hot.length,
            itemBuilder: (context, i) {
              final item = _hot[i];
              final rank = i + 1;
              return InkWell(
                onTap: () => _doSearch(item.name),
                child: Row(
                  children: [
                    SizedBox(
                      width: 18,
                      child: Text(
                        '$rank',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: rank <= 3 ? Colors.redAccent : Colors.grey,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13.5),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        const SizedBox(height: 20),
        Row(
          children: [
            const Text(
              '搜索历史',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const Spacer(),
            InkWell(
              onTap: () => widget.searchHistory.clear(),
              child: Text(
                '清空',
                style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        AnimatedBuilder(
          animation: widget.searchHistory,
          builder: (context, _) {
            final history = widget.searchHistory.items;
            if (history.isEmpty) {
              return Text(
                '还没有搜索记录',
                style: TextStyle(color: Colors.grey.shade500, fontSize: 13),
              );
            }
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: history
                  .map(
                    (q) => ActionChip(
                      label: Text(q),
                      onPressed: () {
                        _controller.text = q;
                        _doSearch(q);
                      },
                    ),
                  )
                  .toList(),
            );
          },
        ),
      ],
    );
  }
}
