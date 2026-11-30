/// 解析日志：播放地址解析的每次尝试（仅内存，不写盘）。
library;

import 'package:flutter/material.dart';

import '../api.dart';

class ParseLogPage extends StatelessWidget {
  const ParseLogPage({super.key});

  String _time(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  @override
  Widget build(BuildContext context) {
    final entries = ParseLog.entries;
    return Scaffold(
      appBar: AppBar(title: const Text('解析日志')),
      body: entries.isEmpty
          ? const Center(child: Text('还没有解析记录\n播一个 share 中转页的源就会产生'))
          : ListView.separated(
              padding: EdgeInsets.fromLTRB(
                12,
                8,
                12,
                // 显式 padding 会覆盖 ScrollView 自动的 MediaQuery 内边距，
                // 底部要手动补上系统导航栏高度，否则最后一行会被手势条盖住。
                24 + MediaQuery.paddingOf(context).bottom,
              ),
              itemCount: entries.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final e = entries[i];
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  title: Text(
                    e.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                  subtitle: Text(
                    e.result,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                  ),
                  trailing: Text(
                    _time(e.time),
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade500),
                  ),
                );
              },
            ),
    );
  }
}
