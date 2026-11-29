/// Detail page: poster + info, episode grid, source switcher.
/// Tapping an episode opens the player with that episode.
library;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../api.dart';
import '../store.dart';
import 'player_page.dart';

class DetailPage extends StatefulWidget {
  const DetailPage({
    super.key,
    required this.item,
    required this.api,
    required this.favorites,
    required this.watch,
  });

  final VodItem item;
  final VodApi api;
  final FavoritesStore favorites;
  final WatchStore watch;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  late VodItem _current;
  List<PlayGroup> _groups = [];
  int _groupIndex = 0;
  bool _loadingDetail = true;
  String? _detailError;
  bool _descExpanded = false;

  /// Same title on other enabled sources (for 换源）.
  List<VodItem> _alternates = [];
  bool _loadingAlternates = false;

  @override
  void initState() {
    super.initState();
    _current = widget.item;
    _loadDetail();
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
      setState(() {
        _current = detail;
        _groups = parsePlayGroups(detail.playFrom, detail.playUrl);
        _loadingDetail = false;
      });
      _loadAlternates();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _groups = parsePlayGroups(_current.playFrom, _current.playUrl);
        _loadingDetail = false;
        _detailError = '详情加载失败：$e';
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

  void _switchSource(VodItem alt) {
    setState(() {
      _current = alt;
      _groups = parsePlayGroups(alt.playFrom, alt.playUrl);
      _groupIndex = 0;
      _alternates = [];
    });
    _loadDetail();
  }

  void _play(VodEpisode episode) {
    final group = _groups[_groupIndex];
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerPage(
          video: _current,
          episodes: group.episodes,
          initialIndex: group.episodes.indexOf(episode),
          groupLabel: group.from,
          favorites: widget.favorites,
          watch: widget.watch,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = _current;
    final isFav = widget.favorites.isFavorite(item.key);
    final resume = widget.watch.latestForTitle(item.key);
    final groups = _groups;
    final episodes = groups.isEmpty
        ? const <VodEpisode>[]
        : groups[_groupIndex.clamp(0, groups.length - 1)].episodes;

    return Scaffold(
      appBar: AppBar(
        title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            icon: Icon(
              isFav ? Icons.star : Icons.star_border,
              color: isFav ? Colors.amber : null,
            ),
            tooltip: isFav ? '取消收藏' : '收藏',
            onPressed: () async {
              await widget.favorites.toggle(item);
              if (mounted) setState(() {});
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 110,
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
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    if (item.metaLine.isNotEmpty)
                      Text(item.metaLine, style: const TextStyle(fontSize: 13)),
                    if (item.remarks.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        item.remarks,
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.redAccent.shade700,
                        ),
                      ),
                    ],
                    if (item.actor.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        '主演：${item.actor}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.grey.shade700,
                        ),
                      ),
                    ],
                    if (item.director.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        '导演：${item.director}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.grey.shade700,
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      '来源：${item.sourceName}',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey.shade600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (item.desc.isNotEmpty) ...[
            const SizedBox(height: 12),
            InkWell(
              onTap: () => setState(() => _descExpanded = !_descExpanded),
              child: Text(
                item.desc,
                maxLines: _descExpanded ? null : 3,
                overflow: _descExpanded ? null : TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: Colors.grey.shade800,
                  height: 1.5,
                ),
              ),
            ),
          ],
          if (resume != null && resume.canResume) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () {
                final ep = episodes.cast<VodEpisode?>().firstWhere(
                  (e) => e?.name == resume.episodeName,
                  orElse: () => episodes.isNotEmpty ? episodes.first : null,
                );
                if (ep != null) _play(ep);
              },
              icon: const Icon(Icons.play_arrow),
              label: Text('继续观看 ${resume.episodeName} ${resume.positionLabel}'),
            ),
          ],
          if (_alternates.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text(
              '换源',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _alternates
                  .map(
                    (alt) => ActionChip(
                      label: Text(alt.sourceName),
                      onPressed: () => _switchSource(alt),
                    ),
                  )
                  .toList(),
            ),
          ],
          const SizedBox(height: 16),
          Row(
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
            ],
          ),
          if (groups.length > 1) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (var i = 0; i < groups.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(groups[i].from),
                        selected: i == _groupIndex,
                        onSelected: (_) => setState(() => _groupIndex = i),
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          if (_detailError != null && episodes.isEmpty)
            Text(_detailError!, style: const TextStyle(color: Colors.redAccent))
          else if (episodes.isEmpty)
            const Text('暂无播放地址，换个源试试')
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 2.2,
              ),
              itemCount: episodes.length,
              itemBuilder: (context, i) {
                final ep = episodes[i];
                final watched = widget.watch.resumeForEpisode(
                  '${item.key}|${ep.name}',
                );
                return FilledButton.tonal(
                  onPressed: () => _play(ep),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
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
                      color: watched != null ? Colors.redAccent : null,
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
