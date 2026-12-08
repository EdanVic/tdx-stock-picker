/// 选股名单 AI 复核：近两周大盘、行业板块与当前标的对照分析。
///
/// 东财列表接口直接提供 5 日（f109）与 10 日（f160）涨跌幅，
/// 避免为数百个行业逐一拉取 K 线。原始行情先在本地压缩成统计摘要，
/// 再交给 OpenAI 兼容模型生成结构化的关注／剔除／观察建议。
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../ai/ai_converter.dart';
import '../models/models.dart';
import '../storage/storage.dart';

class PickReviewException implements Exception {
  final String message;
  PickReviewException(this.message);
  @override
  String toString() => '板块分析数据获取失败：$message';
}

class PickReviewCancelledException implements Exception {
  const PickReviewCancelledException();
}

double? _double(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '');
}

int? _int(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}

double? _rounded(double? value) =>
    value == null ? null : double.parse(value.toStringAsFixed(2));

/// 大盘指数的区间表现。
class MarketIndexSnapshot {
  final String code;
  final String name;
  final double? dayChange;
  final double? fiveDayChange;
  final double? tenDayChange;

  const MarketIndexSnapshot({
    required this.code,
    required this.name,
    this.dayChange,
    this.fiveDayChange,
    this.tenDayChange,
  });

  Map<String, dynamic> toJson() => {
        'code': code,
        'name': name,
        'dayChange': _rounded(dayChange),
        'fiveDayChange': _rounded(fiveDayChange),
        'tenDayChange': _rounded(tenDayChange),
      };
}

/// 行业板块的区间表现与当日涨跌家数。
class SectorSnapshot {
  final String code;
  final String name;
  final double? dayChange;
  final double? fiveDayChange;
  final double? tenDayChange;
  final int? upCount;
  final int? downCount;

  const SectorSnapshot({
    required this.code,
    required this.name,
    this.dayChange,
    this.fiveDayChange,
    this.tenDayChange,
    this.upCount,
    this.downCount,
  });

  Map<String, dynamic> toJson() => {
        'code': code,
        'name': name,
        'dayChange': _rounded(dayChange),
        'fiveDayChange': _rounded(fiveDayChange),
        'tenDayChange': _rounded(tenDayChange),
        'upCountToday': upCount,
        'downCountToday': downCount,
      };
}

/// 当前候选标的及其所属行业的对照数据。
class PickMarketSnapshot {
  final StockPick pick;
  final String industry;
  final double? dayChange;
  final double? fiveDayChange;
  final double? tenDayChange;
  final SectorSnapshot? sector;

  const PickMarketSnapshot({
    required this.pick,
    required this.industry,
    this.dayChange,
    this.fiveDayChange,
    this.tenDayChange,
    this.sector,
  });

  double? get relativeToIndustry10d =>
      tenDayChange == null || sector?.tenDayChange == null
          ? null
          : tenDayChange! - sector!.tenDayChange!;

  Map<String, dynamic> toJson() => {
        'code': pick.code,
        'name': pick.name,
        'signal': pick.signalDesc,
        'signalTime': pick.klineTime,
        'industry': industry,
        'dayChange': _rounded(dayChange),
        'fiveDayChange': _rounded(fiveDayChange),
        'tenDayChange': _rounded(tenDayChange),
        'industryDayChange': _rounded(sector?.dayChange),
        'industryFiveDayChange': _rounded(sector?.fiveDayChange),
        'industryTenDayChange': _rounded(sector?.tenDayChange),
        'relativeToIndustry10d': _rounded(relativeToIndustry10d),
      };
}

/// 一次分析所需的全部本地行情摘要。
class MarketReviewSnapshot {
  final DateTime fetchedAt;
  final List<MarketIndexSnapshot> indices;
  final List<SectorSnapshot> sectors;
  final List<PickMarketSnapshot> picks;
  final List<String> warnings;

  const MarketReviewSnapshot({
    required this.fetchedAt,
    required this.indices,
    required this.sectors,
    required this.picks,
    this.warnings = const [],
  });

  Map<String, dynamic> toPromptJson() {
    final ranked = sectors.where((s) => s.tenDayChange != null).toList()
      ..sort((a, b) => b.tenDayChange!.compareTo(a.tenDayChange!));
    final tenDayValues = ranked.map((s) => s.tenDayChange!).toList()..sort();
    double? median;
    if (tenDayValues.isNotEmpty) {
      final mid = tenDayValues.length ~/ 2;
      median = tenDayValues.length.isOdd
          ? tenDayValues[mid]
          : (tenDayValues[mid - 1] + tenDayValues[mid]) / 2;
    }
    return {
      'fetchedAt': fetchedAt.toIso8601String(),
      'definitions': {
        'dayChange': '当日涨跌幅，单位%',
        'fiveDayChange': '近5个交易日涨跌幅，单位%',
        'tenDayChange': '近10个交易日（约两周）涨跌幅，单位%',
        'relativeToIndustry10d': '个股近10日涨跌幅减所属行业近10日涨跌幅，单位百分点',
        'upCountToday/downCountToday': '行业当日上涨／下跌家数，不代表近两周',
      },
      'marketIndices': indices.map((e) => e.toJson()).toList(),
      'sectorOverview': {
        'sectorCount': sectors.length,
        'rising10d': sectors.where((s) => (s.tenDayChange ?? 0) > 0).length,
        'falling10d': sectors.where((s) => (s.tenDayChange ?? 0) < 0).length,
        'medianTenDayChange': _rounded(median),
        'strongest15': ranked.take(15).map((e) => e.toJson()).toList(),
        'weakest15': ranked.reversed.take(15).map((e) => e.toJson()).toList(),
      },
      'currentPicks': picks.map((e) => e.toJson()).toList(),
      'dataWarnings': warnings,
    };
  }
}

/// 低请求量的东财板块数据采集器。
class PickReviewDataLoader {
  static const _hosts = [
    'push2.eastmoney.com',
    '92.push2.eastmoney.com',
    '91.push2.eastmoney.com',
    '90.push2.eastmoney.com',
  ];
  static const _headers = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
            '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36',
    'Referer': 'https://quote.eastmoney.com/',
  };
  static const _indexSecids = [
    '1.000001', // 上证指数
    '0.399001', // 深证成指
    '0.399006', // 创业板指
    '1.000688', // 科创 50
    '0.899050', // 北证 50
  ];

  final http.Client _client;
  final Duration requestInterval;
  final int industryConcurrency;

  PickReviewDataLoader({
    http.Client? client,
    this.requestInterval = const Duration(milliseconds: 120),
    this.industryConcurrency = 2,
  }) : _client = client ?? http.Client();

  Future<Map<String, dynamic>> _getJson(String path,
      [Map<String, String>? query]) async {
    Object? lastError;
    for (var attempt = 0; attempt < 3; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(Duration(seconds: 1 << (attempt - 1)));
      }
      final uri = Uri.https(_hosts[attempt % _hosts.length], path, query);
      try {
        final response = await _client
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 20));
        if (response.statusCode != 200) {
          throw PickReviewException('HTTP ${response.statusCode}');
        }
        final json =
            jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
        if (json['data'] is! Map<String, dynamic>) {
          throw PickReviewException('接口返回为空');
        }
        return json;
      } catch (e) {
        lastError = e;
      }
    }
    throw PickReviewException('重试 3 次仍失败：$lastError');
  }

  Future<List<MarketIndexSnapshot>> _loadIndices() async {
    final items = await _loadUlist(_indexSecids);
    return items
        .map((m) => MarketIndexSnapshot(
              code: (m['f12'] ?? '').toString(),
              name: (m['f14'] ?? '').toString(),
              dayChange: _double(m['f3']),
              fiveDayChange: _double(m['f109']),
              tenDayChange: _double(m['f160']),
            ))
        .toList();
  }

  Future<List<Map<String, dynamic>>> _loadUlist(List<String> secids) async {
    final out = <Map<String, dynamic>>[];
    for (var start = 0; start < secids.length; start += 50) {
      final end = (start + 50).clamp(0, secids.length);
      final json = await _getJson('/api/qt/ulist.np/get', {
        'secids': secids.sublist(start, end).join(','),
        'fltt': '2',
        'invt': '2',
        'fields': 'f12,f14,f3,f109,f160',
      });
      final data = json['data'] as Map<String, dynamic>;
      out.addAll((data['diff'] as List? ?? const [])
          .whereType<Map<String, dynamic>>());
      if (end < secids.length) await Future<void>.delayed(requestInterval);
    }
    return out;
  }

  Future<List<SectorSnapshot>> _loadSectors(
      {bool Function()? isCancelled}) async {
    final out = <SectorSnapshot>[];
    final seen = <String>{};
    var page = 1;
    while (true) {
      if (isCancelled?.call() ?? false) {
        throw const PickReviewCancelledException();
      }
      final json = await _getJson('/api/qt/clist/get', {
        'pn': '$page',
        'pz': '100',
        'po': '1',
        'np': '1',
        'fltt': '2',
        'invt': '2',
        'fid': 'f3',
        'fs': 'm:90+t:2',
        'fields': 'f12,f14,f3,f104,f105,f109,f160',
      });
      final data = json['data'] as Map<String, dynamic>;
      final total = _int(data['total']) ?? 0;
      final diff = data['diff'] as List? ?? const [];
      if (diff.isEmpty) break;
      for (final raw in diff.whereType<Map<String, dynamic>>()) {
        final code = (raw['f12'] ?? '').toString();
        if (code.isEmpty || !seen.add(code)) continue;
        out.add(SectorSnapshot(
          code: code,
          name: (raw['f14'] ?? '').toString(),
          dayChange: _double(raw['f3']),
          fiveDayChange: _double(raw['f109']),
          tenDayChange: _double(raw['f160']),
          upCount: _int(raw['f104']),
          downCount: _int(raw['f105']),
        ));
      }
      if (out.length >= total) break;
      page++;
      await Future<void>.delayed(requestInterval);
    }
    return out;
  }

  Future<String> _loadIndustry(StockPick pick) async {
    final prefix = pick.market == 'SH' ? '1' : '0';
    final json = await _getJson('/api/qt/stock/get', {
      'secid': '$prefix.${pick.code}',
      'fields': 'f57,f58,f127',
    });
    final data = json['data'] as Map<String, dynamic>;
    final industry = (data['f127'] ?? '').toString().trim();
    return industry.isEmpty ? '未知' : industry;
  }

  Future<Map<String, String>> _loadIndustries(
    List<StockPick> picks, {
    void Function(String)? onProgress,
    bool Function()? isCancelled,
    required List<String> warnings,
  }) async {
    final queue = List<StockPick>.from(picks);
    final result = <String, String>{};
    var done = 0;

    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (isCancelled?.call() ?? false) {
          throw const PickReviewCancelledException();
        }
        final pick = queue.removeAt(0);
        try {
          result[pick.code] = await _loadIndustry(pick);
        } catch (_) {
          result[pick.code] = '未知';
          warnings.add('${pick.name}(${pick.code}) 所属行业获取失败，已按未知行业分析');
        }
        done++;
        onProgress?.call('补充标的所属行业：$done/${picks.length}');
        if (queue.isNotEmpty) await Future<void>.delayed(requestInterval);
      }
    }

    final count = industryConcurrency.clamp(1, 4);
    await Future.wait(List.generate(count, (_) => worker()));
    return result;
  }

  Future<MarketReviewSnapshot> load(
    List<StockPick> picks, {
    void Function(String)? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (picks.isEmpty) {
      return MarketReviewSnapshot(
        fetchedAt: DateTime.now(),
        indices: const [],
        sectors: const [],
        picks: const [],
      );
    }
    onProgress?.call('获取近两周大盘指数表现…');
    final indices = await _loadIndices();
    if (isCancelled?.call() ?? false) {
      throw const PickReviewCancelledException();
    }
    onProgress?.call('获取行业板块近两周表现…');
    final sectors = await _loadSectors(isCancelled: isCancelled);
    onProgress?.call('获取当前 ${picks.length} 只标的的区间表现…');
    final stockItems = await _loadUlist(
        picks.map((p) => '${p.market == 'SH' ? '1' : '0'}.${p.code}').toList());
    final stockByCode = {
      for (final item in stockItems) (item['f12'] ?? '').toString(): item,
    };
    final warnings = <String>[];
    final industries = await _loadIndustries(
      picks,
      onProgress: onProgress,
      isCancelled: isCancelled,
      warnings: warnings,
    );
    final sectorByName = {for (final sector in sectors) sector.name: sector};
    final snapshots = picks.map((pick) {
      final item = stockByCode[pick.code];
      if (item == null) {
        warnings.add('${pick.name}(${pick.code}) 区间行情缺失');
      }
      final industry = industries[pick.code] ?? '未知';
      return PickMarketSnapshot(
        pick: pick,
        industry: industry,
        dayChange: _double(item?['f3']),
        fiveDayChange: _double(item?['f109']),
        tenDayChange: _double(item?['f160']),
        sector: sectorByName[industry],
      );
    }).toList();
    if (isCancelled?.call() ?? false) {
      throw const PickReviewCancelledException();
    }
    return MarketReviewSnapshot(
      fetchedAt: DateTime.now(),
      indices: indices,
      sectors: sectors,
      picks: snapshots,
      warnings: warnings,
    );
  }
}

enum PickReviewCategory { focus, remove, watch }

class PickReviewItem {
  final PickMarketSnapshot market;
  final PickReviewCategory category;
  final String reason;

  const PickReviewItem({
    required this.market,
    required this.category,
    required this.reason,
  });
}

class PickReviewReport {
  final String marketSummary;
  final List<PickReviewItem> items;
  final MarketReviewSnapshot snapshot;
  final String rawReply;

  const PickReviewReport({
    required this.marketSummary,
    required this.items,
    required this.snapshot,
    required this.rawReply,
  });

  List<PickReviewItem> byCategory(PickReviewCategory category) =>
      items.where((item) => item.category == category).toList();

  /// 只接受当前名单内的代码，并补齐模型漏掉的标的，防止幻觉代码进入结果。
  static PickReviewReport parse(String reply, MarketReviewSnapshot snapshot) {
    final start = reply.indexOf('{');
    final end = reply.lastIndexOf('}');
    if (start < 0 || end <= start) {
      throw AiConvertException('AI 未返回可识别的 JSON 分析结果，请重试');
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(reply.substring(start, end + 1));
    } catch (_) {
      throw AiConvertException('AI 分析结果格式不完整，请重试');
    }
    if (decoded is! Map<String, dynamic>) {
      throw AiConvertException('AI 分析结果格式不正确，请重试');
    }
    final byCode = {for (final pick in snapshot.picks) pick.pick.code: pick};
    final used = <String>{};
    final items = <PickReviewItem>[];

    void addCategory(dynamic raw, PickReviewCategory category) {
      if (raw is! List) return;
      for (final entry in raw) {
        if (entry is! Map<String, dynamic>) continue;
        final code = (entry['code'] ?? '').toString();
        final market = byCode[code];
        if (market == null || !used.add(code)) continue;
        final reason = (entry['reason'] ?? '').toString().trim();
        items.add(PickReviewItem(
          market: market,
          category: category,
          reason: reason.isEmpty ? 'AI 未给出具体理由。' : reason,
        ));
      }
    }

    addCategory(decoded['focus'], PickReviewCategory.focus);
    addCategory(decoded['remove'], PickReviewCategory.remove);
    addCategory(decoded['watch'], PickReviewCategory.watch);
    for (final market in snapshot.picks) {
      if (used.add(market.pick.code)) {
        items.add(PickReviewItem(
          market: market,
          category: PickReviewCategory.watch,
          reason: 'AI 未单独归类，暂列继续观察。',
        ));
      }
    }
    final summary = (decoded['marketSummary'] ?? '').toString().trim();
    return PickReviewReport(
      marketSummary: summary.isEmpty ? 'AI 未提供市场概述。' : summary,
      items: items,
      snapshot: snapshot,
      rawReply: reply,
    );
  }
}

String buildReviewSystemPrompt() => '''
你是 A 股选股候选名单的复核助手。只依据用户提供的大盘、行业板块和个股价格区间数据进行分析，不虚构新闻、财务、政策或资金流向。
近两周指近 10 个交易日。重点比较：大盘环境、行业 5/10 日方向、个股 5/10 日方向、个股相对行业强弱。
分类规则：
1. focus（重点关注）：行业较强或正在修复，且个股相对强、走势与行业共振；必须说明数据依据。
2. remove（可以剔除）：行业偏弱且个股同步走弱，或个股明显跑输所属行业；这里只表示可从当前候选名单降低优先级，不是卖出指令。
3. watch（继续观察）：数据互相矛盾、行业未知、数据不足或信号不明确。
当前名单中的每个代码必须且只能归入一类，不得新增代码。每条 reason 用 1～2 句中文说明行业与个股的 5/10 日及相对表现，不作收益保证。
只输出合法 JSON 对象，不要 Markdown、代码围栏或额外文字，结构如下：
{
  "marketSummary": "80～160字的市场与行业概述",
  "focus": [{"code":"股票代码","reason":"理由"}],
  "remove": [{"code":"股票代码","reason":"理由"}],
  "watch": [{"code":"股票代码","reason":"理由"}]
}
''';

String buildReviewUserPrompt(MarketReviewSnapshot snapshot) =>
    '以下是当前名单及近两周行情摘要。全行业已汇总为涨跌统计、领涨／领跌各 15 个板块；'
    '每只候选标的均附所属行业数据。请逐只分类：\n'
    '${jsonEncode(snapshot.toPromptJson())}';

abstract class PickReviewAnalyzer {
  Future<PickReviewReport> analyze(
    List<StockPick> picks, {
    void Function(String)? onProgress,
    bool Function()? isCancelled,
  });
}

class AiPickReviewService implements PickReviewAnalyzer {
  final SettingsStore settingsStore;
  final PickReviewDataLoader dataLoader;
  final http.Client? aiClient;

  AiPickReviewService({
    SettingsStore? settingsStore,
    PickReviewDataLoader? dataLoader,
    this.aiClient,
  })  : settingsStore = settingsStore ?? SettingsStore(),
        dataLoader = dataLoader ?? PickReviewDataLoader();

  @override
  Future<PickReviewReport> analyze(
    List<StockPick> picks, {
    void Function(String)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final snapshot = await dataLoader.load(
      picks,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
    if (isCancelled?.call() ?? false) {
      throw const PickReviewCancelledException();
    }
    onProgress?.call('AI 正在对照大盘、板块与当前标的…');
    final baseUrl = await settingsStore.loadAiBaseUrl();
    final apiKey = await settingsStore.loadAiApiKey();
    final model = await settingsStore.loadAiModel();
    final converter = AiConverter(
      baseUrl: baseUrl,
      apiKey: apiKey,
      model: model,
      client: aiClient,
    );
    final reply = await converter.complete(
      system: buildReviewSystemPrompt(),
      user: buildReviewUserPrompt(snapshot),
      maxTokens: 4000,
    );
    if (isCancelled?.call() ?? false) {
      throw const PickReviewCancelledException();
    }
    return PickReviewReport.parse(reply, snapshot);
  }
}
