import 'dart:io';

import 'package:cinehub/screens/downloads_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('下载管理页展示空状态、校验添加输入并可修改保存目录', (tester) async {
    // 使用同步 IO，避免在 widget 测试的 fake async 环境中阻塞
    final tempDir = Directory.systemTemp.createTempSync('cinehub_dl_test_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });
    SharedPreferences.setMockInitialValues({
      // 预置保存目录，避免测试环境中触发真实的 path_provider 平台调用
      'cinehub.torrent_save_dir.v1': Directory.systemTemp.path,
      'cinehub.hls_save_dir.v1': Directory.systemTemp.path,
    });

    await tester.pumpWidget(const MaterialApp(home: DownloadsScreen()));
    await tester.pumpAndSettle();

    expect(find.text('下载管理'), findsOneWidget);
    expect(find.text('种子保存目录'), findsOneWidget);
    expect(find.text('视频保存目录'), findsOneWidget);
    expect(find.text('还没有种子任务'), findsOneWidget);
    expect(find.text('还没有视频任务'), findsOneWidget);

    // 添加弹窗校验非法输入
    await tester.tap(find.byTooltip('添加下载'));
    await tester.pumpAndSettle();
    expect(find.text('添加下载任务'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'not-a-torrent');
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    expect(find.textContaining('仅支持 magnet'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('添加下载任务'), findsNothing);

    // 修改种子保存目录并持久化
    await tester.tap(find.text('更改').first);
    await tester.pumpAndSettle();
    expect(find.text('种子保存目录'), findsWidgets);
    final target = '${tempDir.path}/sub';
    await tester.enterText(find.byType(TextField).last, target);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(Directory(target).existsSync(), isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('cinehub.torrent_save_dir.v1'), target);

    // 等待 SnackBar 自动关闭，避免遗留定时器
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}
