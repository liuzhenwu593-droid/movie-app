/// 我的 tab — matches the reference app's profile layout, local-only:
/// no login, no points, no ads. Shows watch time, watch history entry,
/// and a menu grid (source management, favorites, history, cache, about).
library;

import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../api.dart';
import '../download.dart';
import '../player_settings.dart';
import '../store.dart';
import 'downloads_page.dart';
import 'sources_page.dart';

class ProfilePage extends StatelessWidget {
  const ProfilePage({
    super.key,
    required this.api,
    required this.sources,
    required this.favorites,
    required this.watch,
    required this.settings,
    required this.downloads,
    required this.searchHistory,
    required this.onOpenFavorites,
  });

  final VodApi api;
  final SourceManager sources;
  final FavoritesStore favorites;
  final WatchStore watch;
  final PlayerSettings settings;
  final DownloadManager downloads;
  final SearchHistoryStore searchHistory;
  final VoidCallback onOpenFavorites;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.fromLTRB(
        12,
        // 显式 padding 会覆盖 ListView 自动的 MediaQuery 内边距，
        // 顶部要手动补上状态栏高度，否则第一行会被状态栏盖住。
        16 + MediaQuery.paddingOf(context).top,
        12,
        // 显式 padding 会覆盖 ScrollView 自动的 MediaQuery 内边距，
        // 底部手动补上系统导航栏高度（在 tab 里为 0，不影响现有布局）。
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        Row(
          children: [
            const CircleAvatar(radius: 28, child: Icon(Icons.person, size: 32)),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '本地用户',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                  SizedBox(height: 2),
                  Text(
                    '无需登录，收藏和记录只存本机',
                    style: TextStyle(fontSize: 12.5, color: Colors.grey),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        AnimatedBuilder(
          animation: watch,
          builder: (context, _) {
            final minutes = watch.totalWatchMinutes;
            final progress = (minutes / 600).clamp(0.0, 1.0);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text('累计观影时长', style: TextStyle(fontSize: 14)),
                    const Spacer(),
                    Text(
                      '$minutes 分钟',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: progress,
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(3),
                  backgroundColor: Colors.grey.shade200,
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    Colors.redAccent,
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 8),
        Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: const Icon(Icons.history),
            title: const Text('观看记录'),
            trailing: const Icon(Icons.chevron_right),
            onTap: onOpenFavorites,
          ),
        ),
        const SizedBox(height: 16),
        GridView.count(
          crossAxisCount: 4,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 1.05,
          children: [
            _MenuItem(
              icon: Icons.dns_outlined,
              label: '源管理',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => SourcesPage(api: api, sources: sources),
                ),
              ),
            ),
            _MenuItem(
              icon: Icons.star_border,
              label: '我的收藏',
              onTap: onOpenFavorites,
            ),
            _MenuItem(
              icon: Icons.history,
              label: '观看历史',
              onTap: onOpenFavorites,
            ),
            _MenuItem(
              icon: Icons.download_outlined,
              label: '下载管理',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => DownloadsPage(
                    api: api,
                    favorites: favorites,
                    watch: watch,
                    settings: settings,
                    downloads: downloads,
                    searchHistory: searchHistory,
                  ),
                ),
              ),
            ),
            _MenuItem(
              icon: Icons.delete_outline,
              label: '清理缓存',
              onTap: () async {
                await DefaultCacheManager().emptyCache();
                if (context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('图片缓存已清理')));
                }
              },
            ),
            _MenuItem(
              icon: Icons.feedback_outlined,
              label: '反馈问题',
              onTap: () {
                showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('反馈问题'),
                    content: const Text('本地测试版，暂未开放反馈通道。遇到问题请直接告诉作者。'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('知道了'),
                      ),
                    ],
                  ),
                );
              },
            ),
            _MenuItem(
              icon: Icons.info_outline,
              label: '关于我们',
              onTap: () {
                showAboutDialog(
                  context: context,
                  applicationName: '影视',
                  applicationVersion: '0.2.0 正式版',
                  children: const [
                    Text('影视聚合：多资源站接口聚合搜索、在线看剧。'),
                    SizedBox(height: 8),
                    Text('片源来自第三方资源站接口，内容版权归原作者所有；播放地址可能失效，换个源试试。'),
                  ],
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 16),
        Center(
          child: Text(
            '影视 0.2.0',
            style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
          ),
        ),
      ],
    );
  }
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({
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
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 24, color: Colors.black87),
          const SizedBox(height: 6),
          Text(label, style: const TextStyle(fontSize: 12.5)),
        ],
      ),
    );
  }
}
