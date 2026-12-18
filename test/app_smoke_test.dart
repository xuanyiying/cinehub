import 'dart:io';

import 'package:cinehub/app.dart';
import 'package:cinehub/services/source_repository.dart';
import 'package:cinehub/services/storage_service.dart';
import 'package:cinehub/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AppState> buildState({
    Map<String, Object> initialPrefs = const {},
  }) async {
    SharedPreferences.setMockInitialValues(initialPrefs);
    final storage = await StorageService.init();
    final state = AppState(storage, SourceRepository());
    await state.init();
    return state;
  }

  testWidgets('首页加载内置片库并展示分区', (tester) async {
    final state = await buildState();
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: const CineHubApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('CineHub'), findsWidgets);
    expect(find.text('Big Buck Bunny'), findsWidgets);
    expect(find.text('动画短片'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('底部导航可切换且可进入详情页', (tester) async {
    final state = await buildState();
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: const CineHubApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('收藏').last);
    await tester.pumpAndSettle();
    expect(find.text('还没有收藏内容'), findsOneWidget);

    await tester.tap(find.text('我的').last);
    await tester.pumpAndSettle();
    expect(find.text('片源管理'), findsOneWidget);

    await tester.tap(find.text('首页').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Big Buck Bunny').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('立即播放'), findsOneWidget);
    expect(find.text('HLS 流媒体'), findsOneWidget);

    await tester.tap(find.byTooltip('收藏'));
    await tester.pumpAndSettle();
    expect(state.favorites.length, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('「我的」页可进入种子下载管理', (tester) async {
    final state = await buildState(
      initialPrefs: {
        // 避免测试环境中触发真实的 path_provider 平台调用
        'cinehub.torrent_save_dir.v1': Directory.systemTemp.path,
      },
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: const CineHubApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('我的').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('种子下载'));
    await tester.pumpAndSettle();

    expect(find.text('保存目录'), findsOneWidget);
    expect(find.text('还没有种子任务'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('分类页展示分类筛选并加载内容', (tester) async {
    final state = await buildState();
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: const CineHubApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('分类').last);
    await tester.pumpAndSettle();
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('动画短片'), findsWidgets);

    await tester.tap(find.text('汽车生活').first);
    await tester.pumpAndSettle();
    expect(find.text('Volkswagen GTI Review'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
