/// 片库 — matches the reference app: filter chip rows
/// (type / year / region) above a 3-column poster grid, infinite scroll.
library;

import 'package:flutter/material.dart';

import '../api.dart';
import '../download.dart';
import '../player_settings.dart';
import '../store.dart';
import '../widgets.dart';
import 'detail_page.dart';

/// Genres offered in the type row (leaf-type names in the MacCMS tables).
const _genres = [
  '动作片',
  '喜剧片',
  '爱情片',
  '科幻片',
  '恐怖片',
  '剧情片',
  '战争片',
  '国产剧',
  '香港剧',
  '韩国剧',
  '欧美剧',
  '短剧',
];

List<String> _yearOptions() {
  final now = DateTime.now().year;
  return ['全部', for (var y = now; y >= 2015; y--) '$y'];
}

const _regions = [
  '全部',
  '大陆',
  '香港',
  '台湾',
  '美国',
  '日本',
  '韩国',
  '英国',
  '法国',
  '德国',
  '泰国',
  '印度',
];

class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.api,
    required this.sources,
    required this.favorites,
    required this.watch,
    required this.settings,
    required this.downloads,
    required this.searchHistory,
    this.initialGenre,
  });

  final VodApi api;
  final SourceManager sources;
  final FavoritesStore favorites;
  final WatchStore watch;
  final PlayerSettings settings;
  final DownloadManager downloads;
  final SearchHistoryStore searchHistory;
  final String? initialGenre;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  String _genre = '动作片';
  String _year = '全部';
  String _region = '全部';
  List<VodItem> _items = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;
  int _page = 1;
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    if (widget.initialGenre != null && _genres.contains(widget.initialGenre)) {
      _genre = widget.initialGenre!;
    }
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400 &&
          !_loadingMore &&
          _hasMore &&
          !_loading) {
        _loadMore();
      }
    });
    _load(reset: true);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  String get _yearFilter => _year == '全部' ? '' : _year;
  String get _regionFilter => _region == '全部' ? '' : _region;

  Future<void> _load({bool reset = false}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
        _page = 1;
        _hasMore = true;
      });
    }
    try {
      final items = await widget.api.library(
        genreName: _genre,
        page: _page,
        year: _yearFilter,
        area: _regionFilter,
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (reset) {
          _items = items;
        } else {
          final seen = _items.map((v) => v.key).toSet();
          for (final item in items) {
            if (seen.add(item.key)) _items.add(item);
          }
        }
        _hasMore = items.length >= 10;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '加载失败：$e';
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    _page++;
    await _load();
    if (mounted) setState(() => _loadingMore = false);
  }

  void _onFilterChanged() => _load(reset: true);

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
      appBar: AppBar(title: const Text('片库')),
      body: Column(
        children: [
          _ChipRow(
            options: _genres,
            selected: _genre,
            onSelected: (g) {
              setState(() => _genre = g);
              _onFilterChanged();
            },
          ),
          _ChipRow(
            options: _yearOptions(),
            selected: _year,
            onSelected: (y) {
              setState(() => _year = y);
              _onFilterChanged();
            },
          ),
          _ChipRow(
            options: _regions,
            selected: _region,
            onSelected: (r) {
              setState(() => _region = r);
              _onFilterChanged();
            },
          ),
          const Divider(height: 1),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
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
              onPressed: () => _load(reset: true),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (_items.isEmpty) {
      return const Center(child: Text('没有符合条件的片子，换个筛选试试'));
    }
    return GridView.builder(
      controller: _scroll,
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
        childAspectRatio: 0.62,
      ),
      itemCount: _items.length + (_hasMore ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == _items.length) {
          return const Center(child: CircularProgressIndicator());
        }
        return VodCard(item: _items[i], onTap: () => _openDetail(_items[i]));
      },
    );
  }
}

class _ChipRow extends StatelessWidget {
  const _ChipRow({
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final List<String> options;
  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        children: options.map((o) {
          final isSelected = o == selected;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: ChoiceChip(
              label: Text(o),
              selected: isSelected,
              onSelected: (_) => onSelected(o),
              labelStyle: TextStyle(
                fontSize: 12.5,
                color: isSelected ? Colors.white : Colors.black87,
              ),
              selectedColor: Colors.redAccent,
              backgroundColor: Colors.grey.shade100,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
            ),
          );
        }).toList(),
      ),
    );
  }
}
