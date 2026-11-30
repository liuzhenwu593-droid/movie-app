/// 下载管理：已下载 / 下载中 / 失败的剧集列表。
/// 点已下载的条目打开详情页，直接播本地文件；长按删除。
library;

import 'package:flutter/material.dart';

import '../api.dart';
import '../download.dart';
import '../player_settings.dart';
import '../store.dart';
import 'detail_page.dart';

class DownloadsPage extends StatelessWidget {
  const DownloadsPage({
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

  void _open(BuildContext context, DownloadItem item) {
    if (item.status != DownloadStatus.done) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DetailPage(
          item: VodItem.fromJson(item.videoJson),
          api: api,
          favorites: favorites,
          watch: watch,
          settings: settings,
          downloads: downloads,
          searchHistory: searchHistory,
          initialEpisodeName: item.episodeName,
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, DownloadItem item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除下载'),
        content: Text('删掉《${item.title}》${item.episodeName}的本地文件？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) await downloads.remove(item);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('下载管理')),
      body: AnimatedBuilder(
        animation: downloads,
        builder: (context, _) {
          final items = downloads.items;
          if (items.isEmpty) {
            return const Center(child: Text('暂无下载\n在详情页点“下载”保存剧集到本机'));
          }
          return ListView.separated(
            padding: EdgeInsets.fromLTRB(
              12,
              8,
              12,
              // 显式 padding 会覆盖 ScrollView 自动的 MediaQuery 内边距，
              // 底部要手动补上系统导航栏高度，否则最后一行会被手势条盖住。
              24 + MediaQuery.paddingOf(context).bottom,
            ),
            itemCount: items.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) {
              final item = items[i];
              final trailing = switch (item.status) {
                DownloadStatus.downloading => SizedBox(
                    width: 56,
                    child: Text(
                      '${(item.progress * 100).round()}%',
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        color: Colors.redAccent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                DownloadStatus.done => Text(
                    item.sizeLabel,
                    style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                  ),
                DownloadStatus.failed => TextButton(
                    onPressed: () => downloads.retry(item),
                    child: const Text('重试'),
                  ),
              };
              return ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: Text(
                  '${item.title} ${item.episodeName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${item.sourceName} · ${item.qualityLabel}',
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                    ),
                    if (item.status == DownloadStatus.downloading)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: LinearProgressIndicator(value: item.progress),
                      ),
                    if (item.status == DownloadStatus.failed &&
                        item.error.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          item.error,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.redAccent,
                          ),
                        ),
                      ),
                  ],
                ),
                trailing: trailing,
                onTap: () => _open(context, item),
                onLongPress: () => _confirmDelete(context, item),
              );
            },
          );
        },
      ),
    );
  }
}
