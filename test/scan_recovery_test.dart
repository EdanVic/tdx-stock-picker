import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_picker_app/app_state.dart';
import 'package:stock_picker_app/models/models.dart';
import 'package:stock_picker_app/quote/quote_provider.dart';
import 'package:stock_picker_app/state/scan_controller.dart';
import 'package:stock_picker_app/storage/storage.dart';
import 'package:stock_picker_app/ui/results_page.dart';
import 'package:stock_picker_app/ui/scan_page.dart';

class _FakeSettingsStore extends SettingsStore {
  @override
  Future<int> loadConcurrency() async => 1;

  @override
  Future<String> loadDataSource() async => SettingsStore.kAuto;
}

class _FakeResultStore extends ResultStore {
  final saved = <ScanResult>[];

  @override
  Future<File> save(ScanResult r) async {
    saved.add(r);
    return File('unused');
  }
}

class _FakeStrategyStore extends StrategyStore {
  final List<Strategy> items;
  _FakeStrategyStore(this.items);

  @override
  Future<List<Strategy>> loadAll() async => items;
}

class _FakeQuoteProvider implements QuoteProvider {
  bool fail = true;
  final requested = <String>[];
  final stocks = List<StockInfo>.generate(
    12,
    (i) => StockInfo(
      code: '${600000 + i}',
      market: 'SH',
      name: '测试${i + 1}',
    ),
  );

  @override
  String get name => '测试数据源';

  @override
  Future<List<StockInfo>> fetchStockList(Set<String> boards) async => stocks;

  @override
  Future<List<Kline>> fetchKline(
      StockInfo stock, String period, int count) async {
    requested.add(stock.code);
    if (fail) throw QuoteException('模拟网络中断');
    return <Kline>[Kline('2026-12-08', 1, 1, 1, 1, 100)];
  }
}

Strategy _strategy() => Strategy(
      id: 'pause_test',
      name: '暂停恢复测试',
      formula: 'xg = close > 0',
      scope: StrategyScope(
        markets: {'SH_MAIN'},
        excludeST: false,
        excludeSuspended: false,
        excludeDelisting: false,
      ),
      kline: KlineSetting(period: 'day', count: 5),
    );

ScanController _controller(
        _FakeQuoteProvider provider, _FakeResultStore results) =>
    ScanController(
      resultStore: results,
      settingsStore: _FakeSettingsStore(),
      providerFactory: (_) => provider,
      quoteMaxRetry: 0,
      requestInterval: Duration.zero,
    );

Future<void> _waitUntil(bool Function() condition) async {
  for (var i = 0; i < 200; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('等待任务状态超时');
}

ScanResult _result() => ScanResult(
      id: 'result_test',
      strategyId: 'strategy_test',
      strategyName: '结果测试',
      finishedAt: DateTime(2026, 12, 8),
      totalScanned: 1,
      fetchFailed: 0,
      hitCount: 1,
      picks: [
        StockPick(
          code: '600000',
          market: 'SH',
          name: '测试银行',
          close: 10,
          signalDesc: '最后一根触发',
          klineTime: '2026-12-08',
        ),
      ],
    );

AppState _appState(ScanController controller, List<Strategy> strategies) =>
    AppState(
      strategyStore: _FakeStrategyStore(strategies),
      scanController: controller,
    );

void main() {
  group('连续取数失败后的暂停与恢复', () {
    test('连续 10 只最终失败时暂停，继续后只处理剩余队列', () async {
      final provider = _FakeQuoteProvider();
      final results = _FakeResultStore();
      final controller = _controller(provider, results);

      final running = controller.run(_strategy());
      await _waitUntil(() => controller.isNetworkPaused);

      expect(controller.progress.status, ScanStatus.paused);
      expect(controller.progress.done, 10);
      expect(controller.progress.failed, 10);
      expect(provider.requested.length, 10, reason: '暂停后不能继续领取剩余两只标的');
      expect(controller.isRunning, isTrue, reason: '暂停仍属于未结束任务');

      provider.fail = false; // 模拟用户已在系统层手动切换网络
      controller.resumeAfterNetworkChange();
      final result = await running;

      expect(result, isNotNull);
      expect(result!.totalScanned, 12);
      expect(result.fetchFailed, 10, reason: '暂停前的失败统计应保留');
      expect(result.hitCount, 2, reason: '剩余两只成功后应命中');
      expect(provider.requested.length, 12);
      expect(controller.progress.status, ScanStatus.done);
      expect(results.saved.single.hitCount, 2);
    });

    test('暂停状态可以取消，不会等待网络恢复而卡死', () async {
      final provider = _FakeQuoteProvider();
      final controller = _controller(provider, _FakeResultStore());

      final running = controller.run(_strategy());
      await _waitUntil(() => controller.isNetworkPaused);
      controller.cancel();
      final result = await running;

      expect(result, isNull);
      expect(controller.progress.status, ScanStatus.cancelled);
      expect(controller.isRunning, isFalse);
    });

    testWidgets('暂停弹窗提供继续选股按钮，并从剩余标的续跑', (tester) async {
      final provider = _FakeQuoteProvider();
      final controller = _controller(provider, _FakeResultStore());
      final strategy = _strategy();
      final appState = _appState(controller, [strategy])
        ..strategies = [strategy];

      await tester.pumpWidget(MaterialApp(home: ScanPage(appState: appState)));
      await tester.pump();
      await tester.tap(find.text('开始选股'));
      await tester.pump();

      for (var i = 0; i < 30 && !controller.isNetworkPaused; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
      await tester.pump();
      expect(find.text('连续取数失败，已暂停'), findsOneWidget);
      expect(find.text('继续选股'), findsOneWidget);
      expect(find.textContaining('已完成的取数与进度会保留'), findsOneWidget);

      provider.fail = false;
      await tester.tap(find.widgetWithText(FilledButton, '继续选股'));
      await tester.pump();
      for (var i = 0;
          i < 30 && controller.progress.status != ScanStatus.done;
          i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(controller.progress.status, ScanStatus.done);
      expect(controller.lastResult!.hitCount, 2);
      expect(find.text('选股完成：命中 2 只'), findsOneWidget);
    });
  });

  group('单标的删除撤销提醒', () {
    testWidgets('删除提醒 4 秒后自动消失，不持续遮挡文字', (tester) async {
      final provider = _FakeQuoteProvider();
      final controller = _controller(provider, _FakeResultStore());
      final results = _FakeResultStore();
      final appState = _appState(controller, const []);

      await tester.pumpWidget(MaterialApp(
        home: ResultDetailPage(
          result: _result(),
          appState: appState,
          store: results,
        ),
      ));
      await tester.tap(find.byTooltip('从结果中删除'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('已删除 测试银行 (600000)'), findsOneWidget);
      expect(find.text('撤销'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('撤销'), findsOneWidget, reason: '4 秒内仍可撤销');
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('撤销'), findsNothing, reason: '超过显示时长后必须自动消失');
      expect(results.saved.last.hitCount, 0);
    });

    testWidgets('点击撤销立即收起提醒并恢复标的', (tester) async {
      final provider = _FakeQuoteProvider();
      final controller = _controller(provider, _FakeResultStore());
      final results = _FakeResultStore();
      final appState = _appState(controller, const []);

      await tester.pumpWidget(MaterialApp(
        home: ResultDetailPage(
          result: _result(),
          appState: appState,
          store: results,
        ),
      ));
      await tester.tap(find.byTooltip('从结果中删除'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('撤销'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('撤销'), findsNothing);
      expect(find.text('测试银行 (600000)'), findsOneWidget);
      expect(results.saved.last.hitCount, 1);
    });
  });
}
