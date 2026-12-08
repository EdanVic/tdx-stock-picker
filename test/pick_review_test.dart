import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:stock_picker_app/analysis/pick_review.dart';
import 'package:stock_picker_app/app_state.dart';
import 'package:stock_picker_app/models/models.dart';
import 'package:stock_picker_app/state/scan_controller.dart';
import 'package:stock_picker_app/storage/storage.dart';
import 'package:stock_picker_app/ui/results_page.dart';

StockPick _pick(String code, String name, [String market = 'SH']) => StockPick(
      code: code,
      market: market,
      name: name,
      close: 10,
      signalDesc: '测试信号',
      klineTime: '2026-12-08',
    );

MarketReviewSnapshot _snapshot() {
  final bank = const SectorSnapshot(
    code: 'BK0475',
    name: '银行Ⅱ',
    dayChange: 0.5,
    fiveDayChange: 1.2,
    tenDayChange: 3.4,
    upCount: 30,
    downCount: 12,
  );
  final chip = const SectorSnapshot(
    code: 'BK9999',
    name: '半导体',
    dayChange: -1,
    fiveDayChange: -3,
    tenDayChange: -6,
    upCount: 10,
    downCount: 80,
  );
  return MarketReviewSnapshot(
    fetchedAt: DateTime(2026, 12, 8, 15, 30),
    indices: const [
      MarketIndexSnapshot(
        code: '000001',
        name: '上证指数',
        dayChange: 0.3,
        fiveDayChange: 0.8,
        tenDayChange: 1.1,
      ),
    ],
    sectors: [bank, chip],
    picks: [
      PickMarketSnapshot(
        pick: _pick('600000', '测试银行'),
        industry: '银行Ⅱ',
        dayChange: 0.8,
        fiveDayChange: 2.2,
        tenDayChange: 5.4,
        sector: bank,
      ),
      PickMarketSnapshot(
        pick: _pick('000002', '测试芯片', 'SZ'),
        industry: '半导体',
        dayChange: -1.2,
        fiveDayChange: -4,
        tenDayChange: -8,
        sector: chip,
      ),
    ],
  );
}

ScanResult _result() => ScanResult(
      id: 'review_test',
      strategyId: 'strategy_test',
      strategyName: 'AI 板块分析测试',
      finishedAt: DateTime(2026, 12, 8),
      totalScanned: 2,
      fetchFailed: 0,
      hitCount: 2,
      picks: [
        _pick('600000', '测试银行'),
        _pick('000002', '测试芯片', 'SZ'),
      ],
    );

class _FakeSettingsStore extends SettingsStore {
  @override
  Future<String> loadAiBaseUrl() async => 'https://api.test/v1';

  @override
  Future<String> loadAiApiKey() async => 'sk-test';

  @override
  Future<String> loadAiModel() async => 'model-test';
}

class _FakeLoader extends PickReviewDataLoader {
  @override
  Future<MarketReviewSnapshot> load(
    List<StockPick> picks, {
    void Function(String)? onProgress,
    bool Function()? isCancelled,
  }) async =>
      _snapshot();
}

class _FakeStrategyStore extends StrategyStore {
  @override
  Future<List<Strategy>> loadAll() async => [];
}

class _FakeResultStore extends ResultStore {
  final saved = <ScanResult>[];

  @override
  Future<File> save(ScanResult result) async {
    saved.add(result);
    return File('unused');
  }
}

class _FakeAnalyzer implements PickReviewAnalyzer {
  var calls = 0;

  @override
  Future<PickReviewReport> analyze(
    List<StockPick> picks, {
    void Function(String)? onProgress,
    bool Function()? isCancelled,
  }) async {
    calls++;
    onProgress?.call('模拟 AI 分析中');
    final snapshot = _snapshot();
    return PickReviewReport.parse(
      jsonEncode({
        'marketSummary': '银行相对强，半导体相对弱。',
        'focus': [
          {'code': '600000', 'reason': '个股与银行板块共振走强。'},
        ],
        'remove': [
          {'code': '000002', 'reason': '个股与半导体板块同步走弱。'},
        ],
        'watch': [],
      }),
      snapshot,
    );
  }
}

void main() {
  group('近两周板块数据采集', () {
    test('板块翻页、个股区间涨幅与所属行业正确组合', () async {
      var sectorPageCalls = 0;
      final client = MockClient((request) async {
        Future<http.Response> jsonResponse(Object value) async =>
            http.Response.bytes(utf8.encode(jsonEncode(value)), 200);
        if (request.url.path == '/api/qt/clist/get') {
          sectorPageCalls++;
          final page = request.url.queryParameters['pn'];
          final items = page == '1'
              ? List<Map<String, dynamic>>.generate(
                  100,
                  (i) => {
                        'f12': i == 0 ? 'BK0475' : 'BK${1000 + i}',
                        'f14': i == 0 ? '银行Ⅱ' : '行业$i',
                        'f3': 0.5,
                        'f104': 20,
                        'f105': 10,
                        'f109': 1.2,
                        'f160': i == 0 ? -1.0 : 2.0,
                      })
              : [
                  {
                    'f12': 'BK9999',
                    'f14': '半导体',
                    'f3': -1,
                    'f109': -3,
                    'f160': -6,
                  },
                ];
          return jsonResponse({
            'data': {'total': 101, 'diff': items},
          });
        }
        if (request.url.path == '/api/qt/ulist.np/get') {
          final secids = request.url.queryParameters['secids'] ?? '';
          final items = secids.contains('1.000001')
              ? [
                  {
                    'f12': '000001',
                    'f14': '上证指数',
                    'f3': 0.3,
                    'f109': 0.8,
                    'f160': 1.1,
                  },
                ]
              : [
                  {
                    'f12': '600000',
                    'f14': '测试银行',
                    'f3': -0.2,
                    'f109': 0.1,
                    'f160': -3.93,
                  },
                  {
                    'f12': '000002',
                    'f14': '测试芯片',
                    'f3': -1,
                    'f109': -4,
                    'f160': -8,
                  },
                ];
          return jsonResponse({
            'data': {'total': items.length, 'diff': items},
          });
        }
        if (request.url.path == '/api/qt/stock/get') {
          final isBank = request.url.queryParameters['secid'] == '1.600000';
          return jsonResponse({
            'data': {
              'f57': isBank ? '600000' : '000002',
              'f58': isBank ? '测试银行' : '测试芯片',
              'f127': isBank ? '银行Ⅱ' : '',
            },
          });
        }
        throw StateError('未预期请求：${request.url}');
      });
      final loader = PickReviewDataLoader(
        client: client,
        requestInterval: Duration.zero,
        industryConcurrency: 1,
      );
      final snapshot = await loader.load([
        _pick('600000', '测试银行'),
        _pick('000002', '测试芯片', 'SZ'),
      ]);

      expect(sectorPageCalls, 2);
      expect(snapshot.sectors.length, 101);
      expect(snapshot.indices.single.tenDayChange, 1.1);
      expect(snapshot.picks[0].industry, '银行Ⅱ');
      expect(snapshot.picks[0].tenDayChange, -3.93);
      expect(snapshot.picks[0].sector?.tenDayChange, -1.0);
      expect(snapshot.picks[0].relativeToIndustry10d, closeTo(-2.93, 0.0001));
      expect(snapshot.picks[1].industry, '未知');
      expect(snapshot.picks[1].sector, isNull);
    });
  });

  group('AI 分析结果约束', () {
    test('过滤幻觉代码并补齐漏分类标的', () {
      final report = PickReviewReport.parse('''```json
      {"marketSummary":"市场概述","focus":[{"code":"600000","reason":"共振"}],
      "remove":[{"code":"999999","reason":"不存在"}],"watch":[]}
      ```''', _snapshot());

      expect(report.marketSummary, '市场概述');
      expect(
          report.byCategory(PickReviewCategory.focus).single.market.pick.code,
          '600000');
      expect(report.byCategory(PickReviewCategory.remove), isEmpty);
      expect(
          report.byCategory(PickReviewCategory.watch).single.market.pick.code,
          '000002');
      expect(report.items.length, 2);
    });

    test('服务复用 AI 配置并发送本地整理的板块摘要', () async {
      String? capturedBody;
      final aiClient = MockClient((request) async {
        capturedBody = request.body;
        final reply = jsonEncode({
          'marketSummary': '银行强、芯片弱。',
          'focus': [
            {'code': '600000', 'reason': '板块与个股均强。'},
          ],
          'remove': [
            {'code': '000002', 'reason': '板块与个股均弱。'},
          ],
          'watch': [],
        });
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'message': {'content': reply},
              },
            ],
          })),
          200,
        );
      });
      final service = AiPickReviewService(
        settingsStore: _FakeSettingsStore(),
        dataLoader: _FakeLoader(),
        aiClient: aiClient,
      );
      final report = await service.analyze(_result().picks);

      expect(report.byCategory(PickReviewCategory.focus), hasLength(1));
      expect(report.byCategory(PickReviewCategory.remove), hasLength(1));
      final body = jsonDecode(capturedBody!) as Map<String, dynamic>;
      expect(body['model'], 'model-test');
      expect(body['max_tokens'], 4000);
      final messages = body['messages'] as List;
      expect(messages[0]['content'], contains('每个代码必须且只能归入一类'));
      expect(messages[1]['content'], contains('currentPicks'));
      expect(messages[1]['content'], contains('sectorOverview'));
    });
  });

  group('结果页 AI 板块分析', () {
    testWidgets('按钮展示三类建议且不改写当前选股结果', (tester) async {
      final analyzer = _FakeAnalyzer();
      final store = _FakeResultStore();
      final appState = AppState(
        strategyStore: _FakeStrategyStore(),
        scanController: ScanController(),
      );
      await tester.pumpWidget(MaterialApp(
        home: ResultDetailPage(
          result: _result(),
          appState: appState,
          store: store,
          reviewAnalyzer: analyzer,
        ),
      ));

      await tester.tap(find.text('AI 近两周板块对照分析'));
      await tester.pumpAndSettle();

      expect(analyzer.calls, 1);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('AI 近两周板块对照分析'),
        ),
        findsOneWidget,
      );
      expect(find.text('重点关注（1）'), findsOneWidget);
      expect(find.text('可以剔除（1）'), findsOneWidget);
      expect(find.text('个股与银行板块共振走强。'), findsOneWidget);
      expect(find.text('个股与半导体板块同步走弱。'), findsOneWidget);
      await tester.drag(find.byType(ListView).last, const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(find.text('继续观察（0）'), findsOneWidget);
      expect(store.saved, isEmpty, reason: '展示 AI 建议不得触发删除或落盘改写');
    });
  });
}
