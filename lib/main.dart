/// 影视 — 资源站接口版 v0.2.0。
/// 多源 MacCMS 采集接口聚合：首页 / 片库 / 收藏 / 我的。
library;

import 'package:flutter/material.dart';

import 'api.dart';
import 'download.dart';
import 'pages/favorites_page.dart';
import 'pages/home_page.dart';
import 'pages/library_page.dart';
import 'pages/profile_page.dart';
import 'player_settings.dart';
import 'store.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final sources = await SourceManager.load();
  final api = VodApi(sources);
  final favorites = await FavoritesStore.load();
  final watch = await WatchStore.load();
  final searchHistory = await SearchHistoryStore.load();
  final settings = await PlayerSettings.load();
  final downloads = await DownloadManager.load();
  runApp(
    MovieApp(
      api: api,
      sources: sources,
      favorites: favorites,
      watch: watch,
      searchHistory: searchHistory,
      settings: settings,
      downloads: downloads,
    ),
  );
}

class MovieApp extends StatelessWidget {
  const MovieApp({
    super.key,
    required this.api,
    required this.sources,
    required this.favorites,
    required this.watch,
    required this.searchHistory,
    required this.settings,
    required this.downloads,
  });

  final VodApi api;
  final SourceManager sources;
  final FavoritesStore favorites;
  final WatchStore watch;
  final SearchHistoryStore searchHistory;
  final PlayerSettings settings;
  final DownloadManager downloads;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '影视',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.redAccent,
          brightness: Brightness.light,
        ),
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.white,
          foregroundColor: Colors.black87,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
        scaffoldBackgroundColor: Colors.white,
      ),
      home: _HomeShell(
        api: api,
        sources: sources,
        favorites: favorites,
        watch: watch,
        searchHistory: searchHistory,
        settings: settings,
        downloads: downloads,
      ),
    );
  }
}

class _HomeShell extends StatefulWidget {
  const _HomeShell({
    required this.api,
    required this.sources,
    required this.favorites,
    required this.watch,
    required this.searchHistory,
    required this.settings,
    required this.downloads,
  });

  final VodApi api;
  final SourceManager sources;
  final FavoritesStore favorites;
  final WatchStore watch;
  final SearchHistoryStore searchHistory;
  final PlayerSettings settings;
  final DownloadManager downloads;

  @override
  State<_HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<_HomeShell> {
  int _index = 0;

  void _openFavoritesTab() => setState(() => _index = 2);

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomePage(
        api: widget.api,
        sources: widget.sources,
        favorites: widget.favorites,
        watch: widget.watch,
        searchHistory: widget.searchHistory,
        settings: widget.settings,
        downloads: widget.downloads,
      ),
      LibraryPage(
        api: widget.api,
        sources: widget.sources,
        favorites: widget.favorites,
        watch: widget.watch,
        settings: widget.settings,
        downloads: widget.downloads,
        searchHistory: widget.searchHistory,
      ),
      FavoritesPage(
        api: widget.api,
        favorites: widget.favorites,
        watch: widget.watch,
        settings: widget.settings,
        downloads: widget.downloads,
        searchHistory: widget.searchHistory,
      ),
      ProfilePage(
        api: widget.api,
        sources: widget.sources,
        favorites: widget.favorites,
        watch: widget.watch,
        settings: widget.settings,
        downloads: widget.downloads,
        searchHistory: widget.searchHistory,
        onOpenFavorites: _openFavoritesTab,
      ),
    ];
    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: '主页',
          ),
          NavigationDestination(
            icon: Icon(Icons.movie_outlined),
            selectedIcon: Icon(Icons.movie),
            label: '片库',
          ),
          NavigationDestination(
            icon: Icon(Icons.star_border),
            selectedIcon: Icon(Icons.star),
            label: '收藏',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: '我的',
          ),
        ],
      ),
    );
  }
}
