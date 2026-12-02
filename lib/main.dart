/// 影视 — 资源站接口版 v0.2.12。
/// 多源 MacCMS 采集接口聚合：首页 / 片库 / 收藏 / 我的。
///
/// 启动诊断：runApp() 立刻显示启动日志屏，六个本地存储在首帧之后
/// 逐个加载，每步成功/失败都写在屏幕上；任何一步失败都用空数据
/// 继续，绝不让一次存储失败卡成白屏。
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

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // 构建期出错也不再白屏：把真实错误画出来。
  ErrorWidget.builder = (FlutterErrorDetails details) {
    return Material(
      color: Colors.red,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SingleChildScrollView(
          child: Text(
            '页面出错：\n${details.exceptionAsString()}',
            style: const TextStyle(
              color: Colors.white,
              fontFamily: 'monospace',
              fontSize: 13,
            ),
          ),
        ),
      ),
    );
  };
  runApp(const MovieApp());
}

class MovieApp extends StatefulWidget {
  const MovieApp({super.key});

  @override
  State<MovieApp> createState() => _MovieAppState();
}

class _MovieAppState extends State<MovieApp> {
  final List<String> _lines = <String>['binding ok'];
  final ScrollController _logScroll = ScrollController();

  SourceManager? _sources;
  VodApi? _api;
  FavoritesStore? _favorites;
  WatchStore? _watch;
  SearchHistoryStore? _searchHistory;
  PlayerSettings? _settings;
  DownloadManager? _downloads;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    // 首帧先画出来，存储加载在首帧之后跑，日志实时写在屏幕上。
    WidgetsBinding.instance.addPostFrameCallback((_) => _boot());
  }

  @override
  void dispose() {
    _logScroll.dispose();
    super.dispose();
  }

  void _log(String line) {
    if (!mounted) return;
    setState(() => _lines.add(line));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_logScroll.hasClients) {
        _logScroll.jumpTo(_logScroll.position.maxScrollExtent);
      }
    });
  }

  /// 加载一步：成功记 ok；失败记错误，改走内存存储再试一次；
  /// 再失败就用空数据继续，绝不让一步失败卡住启动。
  Future<T> _step<T>(
    String name,
    Future<T> Function() load,
    Future<T> Function() empty,
  ) async {
    try {
      final value = await load();
      _log('$name ok');
      return value;
    } catch (e) {
      _log('$name 失败：$e');
      try {
        final value = await empty();
        _log('$name ok（内存模式）');
        return value;
      } catch (e2) {
        _log('$name 仍失败：$e2');
        rethrow;
      }
    }
  }

  Future<void> _boot() async {
    try {
      final sources = await _step(
        'sources',
        SourceManager.load,
        SourceManager.empty,
      );
      final api = VodApi(sources);
      final favorites = await _step(
        'favorites',
        FavoritesStore.load,
        FavoritesStore.empty,
      );
      final watch = await _step('watch', WatchStore.load, WatchStore.empty);
      final searchHistory = await _step(
        'searchHistory',
        SearchHistoryStore.load,
        SearchHistoryStore.empty,
      );
      final settings = await _step(
        'settings',
        PlayerSettings.load,
        PlayerSettings.empty,
      );
      final downloads = await _step(
        'downloads',
        DownloadManager.load,
        DownloadManager.empty,
      );
      if (!mounted) return;
      _log('进入首页');
      setState(() {
        _sources = sources;
        _api = api;
        _favorites = favorites;
        _watch = watch;
        _searchHistory = searchHistory;
        _settings = settings;
        _downloads = downloads;
      });
      // 让“进入首页”这一行先画一帧，再切首页；健康启动时这只是一帧，
      // 看不出来；如果首页首帧失败，日志会停在“进入首页”。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _ready = true);
      });
    } catch (e) {
      _log('启动失败：$e');
    }
  }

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
      home: _ready
          ? _HomeShell(
              api: _api!,
              sources: _sources!,
              favorites: _favorites!,
              watch: _watch!,
              searchHistory: _searchHistory!,
              settings: _settings!,
              downloads: _downloads!,
            )
          : _BootSplash(lines: _lines, scroll: _logScroll),
    );
  }
}

/// 启动日志屏：白底、大字“启动中…”，下面是等宽小字滚动日志。
class _BootSplash extends StatelessWidget {
  const _BootSplash({required this.lines, required this.scroll});

  final List<String> lines;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 48, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '启动中…',
                style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.bold,
                  color: Colors.black87,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                '影视',
                style: TextStyle(fontSize: 16, color: Colors.grey),
              ),
              const SizedBox(height: 24),
              Expanded(
                child: ListView.builder(
                  controller: scroll,
                  itemCount: lines.length,
                  itemBuilder: (context, i) => Text(
                    lines[i],
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                      color: Colors.black87,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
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
