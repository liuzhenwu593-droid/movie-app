/// 收藏 tab: 收藏 / 历史 two segments.
library;

import 'package:flutter/material.dart';

import '../api.dart';
import '../download.dart';
import '../player_settings.dart';
import '../store.dart';
import '../widgets.dart';
import 'detail_page.dart';

class FavoritesPage extends StatefulWidget {
  const FavoritesPage({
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
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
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
        title: const Text('收藏'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: '收藏'),
            Tab(text: '历史'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [_buildFavorites(), _buildHistory()],
      ),
    );
  }

  Widget _buildFavorites() {
    return AnimatedBuilder(
      animation: widget.favorites,
      builder: (context, _) {
        final items = widget.favorites.items;
        if (items.isEmpty) {
          return const Center(child: Text('还没有收藏，看到喜欢的点右上角星标'));
        }
        return GridView.builder(
          padding: EdgeInsets.fromLTRB(
            12,
            12,
            12,
            // 显式 padding 会覆盖 ScrollView 自动的 MediaQuery 内边距，
            // 底部手动补上系统导航栏高度（在 tab 里为 0，不影响现有布局）。
            12 + MediaQuery.paddingOf(context).bottom,
          ),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            mainAxisSpacing: 12,
            crossAxisSpacing: 10,
            childAspectRatio: 0.58,
          ),
          itemCount: items.length,
          itemBuilder: (context, i) => VodCard(
            item: items[i],
            showSource: true,
            onTap: () => _openDetail(items[i]),
          ),
        );
      },
    );
  }

  Widget _buildHistory() {
    return AnimatedBuilder(
      animation: widget.watch,
      builder: (context, _) {
        final entries = widget.watch.entries;
        if (entries.isEmpty) {
          return const Center(child: Text('还没有观看记录'));
        }
        return ListView.separated(
          padding: EdgeInsets.fromLTRB(
            12,
            12,
            12,
            // 显式 padding 会覆盖 ScrollView 自动的 MediaQuery 内边距，
            // 底部手动补上系统导航栏高度（在 tab 里为 0，不影响现有布局）。
            12 + MediaQuery.paddingOf(context).bottom,
          ),
          itemCount: entries.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, i) {
            final e = entries[i];
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  width: 48,
                  height: 72,
                  child: e.video.picUrl.isEmpty
                      ? Container(
                          color: Colors.grey.shade200,
                          child: const Icon(Icons.movie_outlined),
                        )
                      : Image.network(
                          e.video.picUrl,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Container(
                            color: Colors.grey.shade200,
                            child: const Icon(Icons.broken_image_outlined),
                          ),
                        ),
                ),
              ),
              title: Text(
                e.video.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${e.episodeName}${e.canResume ? ' · 看到 ${e.positionLabel}' : ' · 已看完'}',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                  if (e.durationSec > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: LinearProgressIndicator(
                        value: e.progress,
                        minHeight: 3,
                        backgroundColor: Colors.grey.shade300,
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          Colors.redAccent,
                        ),
                      ),
                    ),
                ],
              ),
              onTap: () => _openDetail(e.video),
            );
          },
        );
      },
    );
  }
}
