import 'dart:io';

import 'package:cinehub/app.dart';
import 'package:cinehub/services/dytt_client.dart';
import 'package:cinehub/services/source_repository.dart';
import 'package:cinehub/services/storage_service.dart';
import 'package:cinehub/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 使用 MockClient 回放小片网真实页面 fixture，离线跑通首页 / 分类 / 详情主流程。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<http.Response> fixture(http.Request request) async {
    final url = request.url.toString();
    final file = url.contains('/i/') || url.endsWith('134233.html')
        ? 'test/fixtures/xiaopian_detail.html'
        : 'test/fixtures/xiaopian_list.html';
    return http.Response.bytes(
      File(file).readAsBytesSync(),
      200,
      headers: {'content-type': 'text/html'},
    );
  }

  Future<AppState> buildState({
    Map<String, Object> initialPrefs = const {},
  }) async {
    SharedPreferences.setMockInitialValues(initialPrefs);
    final storage = await StorageService.init();
    final state = AppState(
      storage,
      SourceRepository(dytt: DyttClient(client: MockClient(fixture))),
    );
    await state.init();
    return state;
  }

  Future<void> pumpApp(WidgetTester tester, AppState state) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: const CineHubApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tearDown(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  testWidgets('首页加载站点内容并展示分区', (tester) async {
    final state = await buildState();
    await pumpApp(tester, state);

    expect(find.text('CineHub'), findsWidgets);
    expect(find.textContaining('阴风诡影'), findsWidgets);

    await tearDown(tester);
  });

  testWidgets('底部导航可切换且可进入详情页', (tester) async {
    final state = await buildState();
    await pumpApp(tester, state);

    await tester.tap(find.text('收藏').last);
    await tester.pumpAndSettle();
    expect(find.text('还没有收藏内容'), findsOneWidget);

    await tester.tap(find.text('我的').last);
    await tester.pumpAndSettle();
    expect(find.text('片源管理'), findsOneWidget);

    await tester.tap(find.text('首页').last);
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('阴风诡影').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('立即播放'), findsOneWidget);

    await tester.tap(find.byTooltip('收藏'));
    await tester.pumpAndSettle();
    expect(state.favorites.length, 1);

    await tearDown(tester);
  });

  testWidgets('「我的」页可进入下载管理', (tester) async {
    final state = await buildState(
      initialPrefs: {
        // 避免测试环境中触发真实的 path_provider 平台调用
        'cinehub.torrent_save_dir.v1': Directory.systemTemp.path,
        'cinehub.hls_save_dir.v1': Directory.systemTemp.path,
      },
    );
    await pumpApp(tester, state);

    await tester.tap(find.text('我的').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载管理'));
    await tester.pumpAndSettle();

    expect(find.text('种子保存目录'), findsOneWidget);
    expect(find.text('还没有种子任务'), findsOneWidget);

    await tearDown(tester);
  });

  testWidgets('分类页展示分类筛选并加载内容', (tester) async {
    final state = await buildState();
    await pumpApp(tester, state);

    await tester.tap(find.text('分类').last);
    await tester.pumpAndSettle();
    expect(find.text('全部'), findsOneWidget);

    await tester.tap(find.text('欧美电影').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('阴风诡影'), findsWidgets);

    await tearDown(tester);
  });
}
