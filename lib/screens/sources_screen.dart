import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/source_config.dart';
import '../services/source_exception.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/empty_state.dart';

class SourcesScreen extends StatelessWidget {
  const SourcesScreen({super.key});

  Future<void> _showSourceDialog(
    BuildContext context, {
    SourceConfig? existing,
  }) async {
    final app = context.read<AppState>();
    final isEdit = existing != null;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final urlCtrl = TextEditingController(text: existing?.apiBase ?? '');
    final noteCtrl = TextEditingController(text: existing?.note ?? '');

    String? testResult;
    bool testing = false;
    String? nameError;
    String? urlError;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> runTest() async {
              final url = urlCtrl.text.trim();
              if (!url.startsWith('http://') && !url.startsWith('https://')) {
                setDialogState(() {
                  testResult = '请先填写以 http:// 或 https:// 开头的接口地址';
                });
                return;
              }
              setDialogState(() {
                testing = true;
                testResult = null;
              });
              try {
                final name = nameCtrl.text.trim().isEmpty
                    ? '测试源'
                    : nameCtrl.text.trim();
                final msg = await app.testSource(
                  SourceConfig(
                    id: existing?.id ?? 'draft',
                    name: name,
                    type: SourceType.cms,
                    apiBase: url,
                  ),
                );
                if (!ctx.mounted) return;
                setDialogState(() {
                  testing = false;
                  testResult = msg;
                });
              } on SourceException catch (e) {
                if (!ctx.mounted) return;
                setDialogState(() {
                  testing = false;
                  testResult = '连接失败：${e.message}';
                });
              } catch (e) {
                if (!ctx.mounted) return;
                setDialogState(() {
                  testing = false;
                  testResult = '连接失败：$e';
                });
              }
            }

            Future<void> save() async {
              final name = nameCtrl.text.trim();
              final url = urlCtrl.text.trim();
              final note = noteCtrl.text.trim();
              setDialogState(() {
                nameError = name.isEmpty ? '请输入片源名称' : null;
                urlError = !url.startsWith('http://') &&
                        !url.startsWith('https://')
                    ? '请输入以 http:// 或 https:// 开头的接口地址'
                    : null;
              });
              if (nameError != null || urlError != null) return;

              if (isEdit) {
                await app.updateSource(
                  existing.copyWith(
                    name: name,
                    apiBase: url,
                    note: note.isEmpty ? null : note,
                  ),
                );
              } else {
                await app.addSource(
                  SourceConfig(
                    id: 'src-${DateTime.now().microsecondsSinceEpoch}',
                    name: name,
                    type: SourceType.cms,
                    apiBase: url,
                    note: note.isEmpty ? null : note,
                  ),
                );
              }
              if (!ctx.mounted) return;
              Navigator.of(ctx).pop(true);
            }

            return AlertDialog(
              backgroundColor: AppColors.surface,
              title: Text(
                isEdit ? '编辑片源' : '添加片源',
                style: const TextStyle(fontSize: 18),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: InputDecoration(
                        labelText: '片源名称',
                        hintText: '例如：我的视频源',
                        errorText: nameError,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: urlCtrl,
                      keyboardType: TextInputType.url,
                      decoration: InputDecoration(
                        labelText: '接口地址',
                        hintText: 'https://example.com 或\nhttps://example.com/api.php/provide/vod/',
                        hintMaxLines: 2,
                        errorText: urlError,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: noteCtrl,
                      decoration: const InputDecoration(
                        labelText: '备注（可选）',
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      '填写站点根地址时，将自动补全 /api.php/provide/vod/ 路径。',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.4,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: testing ? null : runTest,
                          icon: testing
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.wifi_tethering, size: 18),
                          label: Text(testing ? '测试中…' : '测试连接'),
                        ),
                      ],
                    ),
                    if (testResult != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        testResult!,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.4,
                          color: testResult!.startsWith('连接成功')
                              ? const Color(0xFF6BE6A8)
                              : const Color(0xFFFF8A80),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: save,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: const Color(0xFF1B1300),
                  ),
                  child: const Text('保存'),
                ),
              ],
            );
          },
        );
      },
    );
    nameCtrl.dispose();
    urlCtrl.dispose();
    noteCtrl.dispose();
    if (saved == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isEdit ? '片源已更新' : '片源已添加'),
          duration: const Duration(seconds: 1),
        ),
      );
    }
  }

  Future<void> _testExisting(BuildContext context, SourceConfig source) async {
    final app = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text('正在测试「${source.name}」…'),
        duration: const Duration(seconds: 1),
      ),
    );
    try {
      final msg = await app.testSource(source);
      messenger.showSnackBar(
        SnackBar(
          content: Text('${source.name}：$msg'),
          duration: const Duration(seconds: 2),
        ),
      );
    } on SourceException catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('${source.name} 连接失败：${e.message}'),
          duration: const Duration(seconds: 3),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('${source.name} 连接失败：$e'),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  Future<void> _confirmDelete(BuildContext context, SourceConfig source) async {
    final app = context.read<AppState>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('删除片源', style: TextStyle(fontSize: 17)),
        content: Text('确定要删除「${source.name}」吗？删除后其内容将不再显示。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFCF4A46),
              foregroundColor: Colors.white,
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await app.removeSource(source.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final sources = app.sources;

    return Scaffold(
      appBar: AppBar(
        title: const Text('片源管理'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(
              child: TextButton.icon(
                onPressed: () => _showSourceDialog(context),
                style: TextButton.styleFrom(foregroundColor: AppColors.accent),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('添加片源'),
              ),
            ),
          ),
        ],
      ),
      body: sources.isEmpty
          ? EmptyState(
              icon: Icons.dns_outlined,
              title: '还没有片源',
              subtitle: '添加兼容苹果CMS V10 JSON 接口的片源，或恢复内置开放片库',
              action: FilledButton(
                onPressed: () => _showSourceDialog(context),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: const Color(0xFF1B1300),
                ),
                child: const Text('添加片源'),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 18,
                        color: AppColors.textSecondary,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '支持任意兼容苹果CMS V10 的 JSON 接口（/api.php/provide/vod/）。'
                          '添加后可参与首页浏览、分类筛选与聚合搜索。请仅添加你有权访问和使用的资源。',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                ...sources.map(
                  (source) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: AppColors.surfaceHigh,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              source.isDemo
                                  ? Icons.movie_filter_outlined
                                  : Icons.rss_feed,
                              color: AppColors.accent,
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        source.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          color: source.enabled
                                              ? Colors.white
                                              : Colors.white54,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.surfaceHigh,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        source.typeLabel,
                                        style: const TextStyle(
                                          fontSize: 10,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  source.isDemo
                                      ? '开放版权演示影片（Blender 开放电影与示例短片）'
                                      : source.apiBase,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                if (source.note != null &&
                                    source.note!.isNotEmpty &&
                                    !source.isDemo) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    source.note!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: Colors.white38,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Switch(
                            value: source.enabled,
                            onChanged: (value) {
                              app.updateSource(source.copyWith(enabled: value));
                            },
                          ),
                          PopupMenuButton<String>(
                            icon: const Icon(
                              Icons.more_vert,
                              color: AppColors.textSecondary,
                              size: 20,
                            ),
                            onSelected: (value) {
                              if (value == 'test') {
                                _testExisting(context, source);
                              } else if (value == 'edit') {
                                _showSourceDialog(context, existing: source);
                              } else if (value == 'delete') {
                                _confirmDelete(context, source);
                              }
                            },
                            itemBuilder: (ctx) => [
                              const PopupMenuItem(
                                value: 'test',
                                child: Text('测试连接'),
                              ),
                              if (!source.isDemo)
                                const PopupMenuItem(
                                  value: 'edit',
                                  child: Text('编辑'),
                                ),
                              const PopupMenuItem(
                                value: 'delete',
                                child: Text('删除'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
