/// Source management: enable/disable, add, edit, delete, test, restore
/// defaults. Sources are stored locally; these domains change or die
/// often, so the app never depends on a single hardcoded source.
library;

import 'package:flutter/material.dart';

import '../api.dart';

class SourcesPage extends StatefulWidget {
  const SourcesPage({super.key, required this.api, required this.sources});

  final VodApi api;
  final SourceManager sources;

  @override
  State<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends State<SourcesPage> {
  final Map<String, String> _testResults = {};

  Future<void> _test(VodSource source) async {
    setState(() => _testResults[source.id] = '测试中…');
    try {
      final items = await widget.api.latest(source, page: 1);
      if (!mounted) return;
      setState(() => _testResults[source.id] = '正常，最新一页 ${items.length} 条');
    } catch (e) {
      if (!mounted) return;
      setState(() => _testResults[source.id] = '失败：$e');
    }
  }

  Future<void> _showEdit({VodSource? source}) async {
    final nameController = TextEditingController(text: source?.name ?? '');
    final baseController = TextEditingController(text: source?.base ?? '');
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(source == null ? '添加源' : '编辑源'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              decoration: const InputDecoration(labelText: '名称，如 量子资源'),
            ),
            TextField(
              controller: baseController,
              decoration: const InputDecoration(
                labelText: '接口地址',
                hintText: 'http://xxx/api.php/provide/vod/',
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '地址须为 MacCMS 采集接口（api.php/provide/vod/）。',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (saved != true || !mounted) return;
    final name = nameController.text.trim();
    var base = baseController.text.trim();
    if (name.isEmpty || base.isEmpty) return;
    if (!base.endsWith('/')) base = '$base/';
    if (source == null) {
      await widget.sources.add(name, base);
    } else {
      await widget.sources.update(source, name, base);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('源管理'),
        actions: [
          TextButton(
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('恢复默认源'),
                  content: const Text('将删除自定义源并恢复 6 个内置源，确定吗？'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      child: const Text('恢复'),
                    ),
                  ],
                ),
              );
              if (ok == true) {
                await widget.sources.restoreDefaults();
                if (mounted) setState(() => _testResults.clear());
              }
            },
            child: const Text('恢复默认'),
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: widget.sources,
        builder: (context, _) {
          final sources = widget.sources.sources;
          return ListView.separated(
            padding: EdgeInsets.fromLTRB(
              12,
              12,
              12,
              // 显式 padding 会覆盖 ScrollView 自动的 MediaQuery 内边距，
              // 底部要手动补上系统导航栏高度，否则最后一行会被手势条盖住。
              12 + MediaQuery.paddingOf(context).bottom,
            ),
            itemCount: sources.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) {
              final source = sources[i];
              final result = _testResults[source.id];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(source.name),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(source.base, style: const TextStyle(fontSize: 12)),
                    if (result != null)
                      Text(
                        result,
                        style: TextStyle(
                          fontSize: 12,
                          color: result.startsWith('正常')
                              ? Colors.green.shade700
                              : Colors.redAccent,
                        ),
                      ),
                  ],
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.speed, size: 20),
                      tooltip: '测速',
                      onPressed: () => _test(source),
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit, size: 20),
                      tooltip: '编辑',
                      onPressed: () => _showEdit(source: source),
                    ),
                    if (!source.builtin)
                      IconButton(
                        icon: const Icon(Icons.delete_outline, size: 20),
                        tooltip: '删除',
                        onPressed: () async {
                          await widget.sources.remove(source);
                          if (mounted) setState(() {});
                        },
                      ),
                    Switch(
                      value: source.enabled,
                      onChanged: (v) async {
                        await widget.sources.toggle(source, v);
                      },
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
      floatingActionButton: Padding(
        // Scaffold 不给 FAB 加系统导航栏内边距，底部手动垫高，
        // 否则按钮下半部分会被手势条盖住。
        padding: EdgeInsets.only(
          bottom: MediaQuery.paddingOf(context).bottom,
        ),
        child: FloatingActionButton(
          onPressed: () => _showEdit(),
          tooltip: '添加源',
          child: const Icon(Icons.add),
        ),
      ),
    );
  }
}
