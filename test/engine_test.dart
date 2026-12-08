/// 公式引擎基准测试：函数语义与解析求值。
/// 数值用例为手工推导值，语义对齐 MyTT / 通达信定义。
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:stock_picker_app/engine/formula.dart';
import 'package:stock_picker_app/engine/functions.dart';

const eps = 1e-9;

void expectClose(double actual, double expected, [String? msg]) {
  if (expected.isNaN) {
    expect(actual.isNaN, isTrue, reason: msg);
  } else {
    expect(actual, closeTo(expected, 1e-6), reason: msg);
  }
}

void main() {
  group('基础函数（对齐 MyTT 语义）', () {
    // C = [1,2,3,4,5]
    final c = <double>[1.0, 2, 3, 4, 5];

    test('MA 窗口未满为 NaN', () {
      final ma = MA(c, 3);
      expectClose(ma[0], double.nan);
      expectClose(ma[1], double.nan);
      expectClose(ma[2], 2.0);
      expectClose(ma[4], 4.0);
    });

    test('EMA span=N adjust=False：alpha=2/(N+1)', () {
      // N=3 → alpha=0.5：e0=1, e1=1.5, e2=2.25, e3=3.125, e4=4.0625
      final e = EMA(c, 3);
      expectClose(e[0], 1.0);
      expectClose(e[1], 1.5);
      expectClose(e[2], 2.25);
      expectClose(e[3], 3.125);
      expectClose(e[4], 4.0625);
    });

    test('SMA(X,3,1) 通达信递推：alpha=1/3', () {
      // y0=1, y1=(2+2*1)/3=4/3, y2=(3+2*4/3)/3=17/9, y3=(4+2*17/9)/3=70/27
      final s = SMA(c, 3, 1);
      expectClose(s[0], 1.0);
      expectClose(s[1], 4 / 3);
      expectClose(s[2], 17 / 9);
      expectClose(s[3], 70 / 27);
    });

    test('REF 右移 N 位头部补 NaN', () {
      final r = REF(c, 2);
      expectClose(r[0], double.nan);
      expectClose(r[1], double.nan);
      expectClose(r[2], 1.0);
      expectClose(r[4], 3.0);
    });

    test('LLV / HHV / SUM', () {
      expectClose(LLV(c, 3)[1], double.nan);
      expectClose(LLV(c, 3)[2], 1.0);
      expectClose(LLV(c, 3)[4], 3.0);
      expectClose(HHV(c, 3)[4], 5.0);
      expectClose(SUM(c, 3)[2], 6.0);
      expectClose(SUM(c, 3)[4], 12.0);
    });

    test('COUNT 统计非零天数', () {
      final cond = <double>[0.0, 1, 0, 1, 1];
      final cnt = COUNT(cond, 3);
      expectClose(cnt[2], 1.0);
      expectClose(cnt[4], 2.0);
    });

    test('BARSLAST：上一次成立到当前的周期数', () {
      final cond = <double>[0.0, 1, 0, 0, 1, 0, 0, 0];
      final b = BARSLAST(cond);
      expectClose(b[0], double.nan, '从未成立为 NaN');
      expectClose(b[1], 0.0, '当根为 0');
      expectClose(b[2], 1.0);
      expectClose(b[3], 2.0);
      expectClose(b[4], 0.0, '再次成立重置');
      expectClose(b[7], 3.0);
    });

    test('CROSS：A 上穿 B（严格定义）', () {
      final a = <double>[1.0, 2, 1, 2, 2];
      final b = <double>[2.0, 1, 1, 1, 2];
      final x = CROSS(a, b);
      expect(x[0], 0, reason: 'i=0 无上根可比');
      expect(x[1], 1, reason: 'i=1: 2>1 且前一根 1<=2');
      expect(x[2], 0, reason: 'i=2: 1>1 不成立');
      expect(x[3], 1, reason: 'i=3: 2>1 且前一根 1<=1');
      expect(x[4], 0, reason: 'i=4: 2>2 不成立');
    });
  });

  group('MACD / KDJ', () {
    test('MACD 数值', () {
      final close = List<double>.generate(60, (i) => 10 + (i % 7) * 0.5);
      final m = MACD(close);
      expect(m.dif.length, 60);
      expect(m.dea.length, 60);
      expect(m.macd.length, 60);
      // DIF = EMA12 - EMA26，前若干根 EMA26 有效后才有值
      expect(m.dif[0], closeTo(0.0, eps));
      // MACD = 2*(DIF-DEA)
      expectClose(m.macd[30], 2 * (m.dif[30] - m.dea[30]));
    });

    test('KDJ 边界：HHV==LLV 时 RSV 为 NaN', () {
      final flat = List<double>.filled(20, 5.0);
      final kdj = KDJ(flat, flat, flat);
      expect(kdj.k[8].isNaN || kdj.k[8] == 0, isTrue);
    });
  });

  group('公式解析与求值（计划书 7.3 基准公式）', () {
    KlineData makeKline(List<double> closes) {
      final n = closes.length;
      return KlineData(
        List<double>.filled(n, 0),
        List<double>.from(closes),
        List<double>.filled(n, 0),
        closes,
        List<double>.filled(n, 100),
        List<String>.generate(
            n, (i) => '2026-01-${(i + 1).toString().padLeft(2, '0')}'),
      );
    }

    test('① MACD 金叉', () {
      // 构造：前期下跌后反转 → 最后一天 DIF 上穿 DEA
      final closes = <double>[
        20,
        19.5,
        19,
        18.5,
        18,
        17.5,
        17,
        16.8,
        16.5,
        16.2,
        16.0,
        16.1,
        16.3,
        16.6,
        17.0,
        17.5,
        18.0,
        18.6,
        19.2,
        19.8,
        20.4,
        21.0,
        21.6,
        22.2,
        22.8,
        23.4,
        24.0,
        24.6,
        25.2,
        25.8,
      ];
      final f = CompiledFormula.compile(
          'DIF:=EMA(CLOSE,12)-EMA(CLOSE,26);\nDEA:=EMA(DIF,9);\nXG:CROSS(DIF,DEA);');
      // 判定放宽到最近 15 根：长期下跌后的反转初期应出现金叉
      final desc =
          f.evalSignal(makeKline(closes), mode: 'RECENT_N', recentN: 15);
      expect(desc, isNotNull, reason: '反转初期应出现 MACD 金叉');
    });

    test('② KDJ 超卖区金叉公式语法正确且可求值', () {
      final closes = List<double>.generate(60, (i) => 10 + (i % 9) - 4);
      final f = CompiledFormula.compile(
          'RSV:=(CLOSE-LLV(LOW,9))/(HHV(HIGH,9)-LLV(LOW,9))*100;\n'
          'K:=SMA(RSV,3,1);\nD:=SMA(K,3,1);\nJ:=3*K-2*D;\nXG:CROSS(K,D) AND D<20;');
      final out = f.eval(makeKline(closes));
      expect(out.containsKey('XG'), isTrue);
      expect(out['XG']!.length, 60);
    });

    test('③ 缩量回踩 20 日线', () {
      // 收盘价紧贴 20 日线波动、成交量指数萎缩 → 命中
      final closes = List<double>.generate(
          40, (i) => 10 + 0.01 * (i % 5) - 0.005 * (i % 3));
      final k = makeKline(closes);
      // 指数递减的成交量满足 VOL < MA(VOL,5)*0.8
      for (var i = 0; i < k.vol.length; i++) {
        k.vol[i] = 1000 * pow(0.85, i).toDouble();
      }
      final f = CompiledFormula.compile(
          'XG:ABS(CLOSE/MA(CLOSE,20)-1)<0.02 AND VOL<MA(VOL,5)*0.8;');
      final desc = f.evalSignal(k);
      expect(desc, isNotNull);
    });

    test('语法错误检测', () {
      expect(() => CompiledFormula.compile('XG CROSS(CLOSE,1);'),
          throwsA(isA<FormulaException>()));
      expect(() => CompiledFormula.compile('XG:UNKNOWN_FN(CLOSE,1);'),
          throwsA(isA<FormulaException>()));
      expect(() => CompiledFormula.compile('xg = ma(close, n)'),
          throwsA(isA<FormulaException>()),
          reason: 'n 必须是整数常量');
      expect(() => CompiledFormula.compile('xg = no_such_fn(close, 1)'),
          throwsA(isA<FormulaException>()),
          reason: '不支持的函数');
      expect(() => CompiledFormula.compile('xg = undefined_var + 1'),
          throwsA(isA<FormulaException>()),
          reason: '未定义变量');
    });

    test('Python 风格语法（小写、= 赋值、and/or、==）', () {
      final closes = <double>[
        20,
        19.5,
        19,
        18.5,
        18,
        17.5,
        17,
        16.8,
        16.5,
        16.2,
        16.0,
        16.1,
        16.3,
        16.6,
        17.0,
        17.5,
        18.0,
        18.6,
        19.2,
        19.8,
        20.4,
        21.0,
        21.6,
        22.2,
        22.8,
        23.4,
        24.0,
        24.6,
        25.2,
        25.8,
      ];
      final f =
          CompiledFormula.compile('dif = ema(close, 12) - ema(close, 26)\n'
              'dea = ema(dif, 9)\n'
              'xg = cross(dif, dea)');
      final desc =
          f.evalSignal(makeKline(closes), mode: 'RECENT_N', recentN: 15);
      expect(desc, isNotNull, reason: '反转初期应出现 MACD 金叉');
    });

    test('Python 与通达信写法混用', () {
      final f = CompiledFormula.compile(
          'DIF:=ema(close,12)-EMA(CLOSE,26);\nDEA:=EMA(DIF,9);\nXG:CROSS(DIF,DEA) AND VOL<MA(VOL,5)*0.8;');
      final k = makeKline(List<double>.generate(40, (i) => 10 + (i % 7) * 0.3));
      for (var i = 0; i < k.vol.length; i++) {
        k.vol[i] = 1000 * pow(0.85, i).toDouble();
      }
      final out = f.eval(k);
      expect(out.containsKey('XG'), isTrue);
    });

    test('变量名含数字（zhan5 类命名）', () {
      // 回归：标识符后续字符须含数字，不能把一个名字切成"标识符+数字"两段
      final f = CompiledFormula.compile(
          'zhan5 = count(close > 0, 5)\nxg = zhan5 >= 5');
      final k = makeKline(List<double>.generate(10, (i) => i + 1.0));
      expect(f.eval(k).containsKey('XG'), isTrue);
    });

    test('表达式内 = 作等于比较（通达信习惯写法）', () {
      final f = CompiledFormula.compile('xg = ref(close, 1) = ref(close, 2)');
      final k = makeKline(const <double>[1.0, 2, 2, 3]);
      final out = f.eval(k);
      expect(out['XG']![2], 0.0, reason: '第3根=2、第1根=1，不等');
      expect(out['XG']![3], 1.0,
          reason: '第4根=3 与第2根=2… ref(close,2) 取第2根=2，第3根 close=2，相等');
    });

    test('最近 N 根信号判定', () {
      final f = CompiledFormula.compile('XG:CLOSE>REF(CLOSE,1);');
      final closes = <double>[1.0, 2, 3, 4, 5, 4, 4, 4, 4, 4];
      // 只有中间有上涨，LAST_BAR 不命中，RECENT_N(5) 也不命中，
      // RECENT_N(8) 应命中（第 1-4 根内）
      final k = makeKline(closes);
      expect(f.evalSignal(k), isNull);
      expect(f.evalSignal(k, mode: 'RECENT_N', recentN: 8), isNotNull);
      expect(f.evalSignal(k, mode: 'RECENT_N', recentN: 5), isNull);
    });
  });

  group('进阶递归、区间与统计函数', () {
    test('DMA 动态递推：A 为序列，首根作为初值', () {
      final x = <double>[10.0, 20, 30, 40];
      final a = <double>[0.1, 0.2, 0.5, 1.0];
      final y = DMA(x, a);
      expectClose(y[0], 10.0);
      expectClose(y[1], 12.0); // 0.2*20 + 0.8*10
      expectClose(y[2], 21.0); // 0.5*30 + 0.5*12
      expectClose(y[3], 40.0); // alpha=1，完全采用当前值
      final constant = DMA(x, List<double>.filled(4, 0.2));
      final sma = SMA(x, 5, 1);
      for (var i = 0; i < x.length; i++) {
        expectClose(constant[i], sma[i], 'DMA(X,0.2) 等价 SMA(X,5,1)');
      }
    });

    test('WMA 线性加权：最新一根权重最大', () {
      final y = WMA(const <double>[1.0, 2, 3, 4, 5], 3);
      expectClose(y[1], double.nan);
      expectClose(y[2], 14 / 6);
      expectClose(y[4], 26 / 6);
    });

    test('VALUEWHEN 条件跟随并递归保持上次取值', () {
      final cond = <double>[0.0, 1, 0, 1, 0];
      final x = <double>[10.0, 11, 12, 13, 14];
      final y = VALUEWHEN(cond, x);
      expectClose(y[0], double.nan);
      expectClose(y[1], 11.0);
      expectClose(y[2], 11.0);
      expectClose(y[3], 13.0);
      expectClose(y[4], 13.0);
    });

    test('BARSSINCE 只以第一次成立为起点', () {
      final y = BARSSINCE(const <double>[0.0, 0, 1, 0, 1, 0]);
      expectClose(y[0], double.nan);
      expectClose(y[1], double.nan);
      expectClose(y[2], 0.0);
      expectClose(y[3], 1.0);
      expectClose(y[4], 2.0, '后续成立不重置第一次成立的起点');
      expectClose(y[5], 3.0);
    });

    test('BARSLASTCOUNT 连续成立计数', () {
      final y = BARSLASTCOUNT(const <double>[0.0, 1, 1, 0, 1, 1, 1]);
      expect(y, <double>[0, 1, 2, 0, 1, 2, 3]);
    });

    test('HHVBARS / LLVBARS 返回窗口极值距离', () {
      final x = <double>[1.0, 3, 2, 4, 3];
      final hh = HHVBARS(x, 3);
      final ll = LLVBARS(x, 3);
      expectClose(hh[1], double.nan);
      expectClose(hh[2], 1.0);
      expectClose(hh[3], 0.0);
      expectClose(hh[4], 1.0);
      expectClose(ll[2], 2.0);
      expectClose(ll[4], 2.0);
    });

    test('SUMBARS 返回累计达到目标所需的最小根数（含当前）', () {
      final x = <double>[2.0, 3, 4, 5];
      final y = SUMBARS(x, List<double>.filled(4, 4));
      expectClose(y[0], double.nan);
      expectClose(y[1], 2.0);
      expectClose(y[2], 1.0);
      expectClose(y[3], 1.0);
    });

    test('EVERY / EXIST 窗口语义', () {
      expect(
          EVERY(const <double>[1.0, 1, 0, 1, 1], 2), <double>[0, 1, 0, 0, 1]);
      expect(
          EXIST(const <double>[0.0, 0, 1, 0, 0], 3), <double>[0, 0, 1, 1, 1]);
    });

    test('LAST 前 A 根到前 B 根持续成立', () {
      final cond = <double>[1.0, 1, 0, 1, 1, 1, 1];
      final y = LAST(cond, 3, 1);
      expectClose(y[5], 0.0, '前 3 到前 1 根包含 cond[2]=0');
      expectClose(y[6], 1.0, 'cond[3..5] 全部成立');
      expectClose(LAST(cond, 0, 0)[2], 0.0, 'A=0 表示从首根开始');
    });

    test('LONGCROSS 要求此前连续 N 根位于下方', () {
      final a = <double>[0.0, 0, 0, 2, 1, 3];
      final b = List<double>.filled(6, 1.0);
      final y = LONGCROSS(a, b, 2);
      expectClose(y[3], 1.0);
      expectClose(y[5], 0.0, '此前两根并非都严格低于 B');
    });

    test('BETWEEN 支持边界与上下限反序', () {
      final y = BETWEEN(
        const <double>[5.0, 11, 7, double.nan],
        List<double>.filled(4, 10),
        List<double>.filled(4, 3),
      );
      expectClose(y[0], 1.0);
      expectClose(y[1], 0.0);
      expectClose(y[2], 1.0);
      expectClose(y[3], double.nan);
    });

    test('STD / STDP / AVEDEV 统计口径', () {
      final x = <double>[1.0, 2, 3, 4];
      expectClose(STD(x, 3)[2], 1.0, '样本标准差分母 N-1');
      expectClose(STDP(x, 3)[2], sqrt(2 / 3), '总体标准差分母 N');
      expectClose(AVEDEV(x, 3)[2], 2 / 3);
      expect(() => STD(x, 1), throwsA(isA<ArgumentError>()));
    });

    test('SLOPE / FORCAST 最小二乘线性回归', () {
      final x = <double>[1.0, 2, 3, 4, 6];
      expectClose(SLOPE(x, 3)[2], 1.0);
      expectClose(SLOPE(x, 3)[4], 1.5);
      expectClose(FORCAST(x, 3)[2], 3.0);
      expectClose(FORCAST(x, 3)[4], 35 / 6);
    });

    test('SQRT / POW 数学运算及无效值', () {
      final root = SQRT(const <double>[4.0, -1, 9]);
      expectClose(root[0], 2.0);
      expectClose(root[1], double.nan);
      expectClose(root[2], 3.0);
      final power = POW(const <double>[2.0, 3], const <double>[3.0, 2]);
      expectClose(power[0], 8.0);
      expectClose(power[1], 9.0);
    });

    test('20 个新增函数全部完成公式注册、求值且非未来函数', () {
      const expressions = <String, String>{
        'DMA': 'dma(close, 0.2)',
        'WMA': 'wma(close, 3)',
        'VALUEWHEN': 'valuewhen(close > open, close)',
        'BARSSINCE': 'barssince(close > open)',
        'BARSLASTCOUNT': 'barslastcount(close > open)',
        'HHVBARS': 'hhvbars(close, 3)',
        'LLVBARS': 'llvbars(close, 3)',
        'SUMBARS': 'sumbars(close, 10)',
        'EVERY': 'every(close > open, 3)',
        'EXIST': 'exist(close > open, 3)',
        'LAST': 'last(close > open, 3, 1)',
        'LONGCROSS': 'longcross(close, ma(close, 3), 2)',
        'BETWEEN': 'between(close, low, high)',
        'STD': 'std(close, 3)',
        'STDP': 'stdp(close, 3)',
        'AVEDEV': 'avedev(close, 3)',
        'SLOPE': 'slope(close, 3)',
        'FORCAST': 'forcast(close, 3)',
        'SQRT': 'sqrt(close)',
        'POW': 'pow(close, 2)',
      };
      final closes = <double>[10.0, 11, 10.5, 12, 13, 12.5, 14, 15];
      final k = KlineData(
        closes.map((v) => v - 0.5).toList(),
        closes.map((v) => v + 1).toList(),
        closes.map((v) => v - 1).toList(),
        closes,
        List<double>.filled(closes.length, 1000),
        List<String>.generate(closes.length, (i) => '$i'),
      );
      for (final entry in expressions.entries) {
        final formula = CompiledFormula.compile('xg = ${entry.value}');
        expect(formula.hasFutureFunctions, isFalse, reason: entry.key);
        expect(formula.eval(k)['XG']!.length, closes.length, reason: entry.key);
      }
      expect(() => CompiledFormula.compile('xg = dma(close, 1.2)').eval(k),
          throwsA(isA<FormulaException>()));
      expect(() => CompiledFormula.compile('xg = std(close, 1)').eval(k),
          throwsA(isA<FormulaException>()));
      expect(
          () =>
              CompiledFormula.compile('xg = last(close > open, 1, 2)').eval(k),
          throwsA(isA<FormulaException>()));
    });

    test('语法文档 DMA / VALUEWHEN 组合示例可编译求值', () {
      final formula = CompiledFormula.compile(
          'entry_price = valuewhen(cross(ma(close, 5), ma(close, 10)), close)\n'
          'dma_line = dma(close, 0.2)\n'
          'xg = cross(close, dma_line) and close > entry_price * 0.98');
      final closes = List<double>.generate(
          40, (i) => 10 + (i % 9) * 0.4 + (i > 20 ? 2.0 : 0.0));
      final k = KlineData(
        closes.map((v) => v - 0.3).toList(),
        closes.map((v) => v + 0.5).toList(),
        closes.map((v) => v - 0.5).toList(),
        closes,
        List<double>.filled(closes.length, 1000),
        List<String>.generate(closes.length, (i) => '$i'),
      );
      expect(formula.hasFutureFunctions, isFalse);
      expect(formula.eval(k)['XG']!.length, closes.length);
    });
  });

  group('未来函数族（语义对齐通达信官方说明）', () {
    // 手工推导基准序列：拐点为 谷@0=100 → 峰@2=120 → 谷@4=96 → 峰@6=115 → 谷@8=95
    final x = <double>[100.0, 110, 120, 108, 96, 105, 115, 103, 95, 108];

    test('ZIG 阶梯输出', () {
      expectClose(ZIG(x, 10)[0], 100.0);
      expectClose(ZIG(x, 10)[1], 100.0);
      expectClose(ZIG(x, 10)[2], 120.0, '峰@2');
      expectClose(ZIG(x, 10)[4], 96.0, '谷@4');
      expectClose(ZIG(x, 10)[6], 115.0, '峰@6');
      expectClose(ZIG(x, 10)[9], 95.0, '谷@8 延续到尾');
    });

    test('ZIGA 绝对量转向', () {
      final a = <double>[10.0, 11, 12, 10.4, 9];
      final z = ZIGA(a, 1.5);
      expectClose(z[0], 10.0);
      expectClose(z[2], 12.0, '峰@2');
      expectClose(z[4], 12.0);
    });

    test('PEAK / PEAKBARS', () {
      expectClose(PEAK(x, 10, 1)[5], double.nan, '确认前为 NaN');
      expectClose(PEAK(x, 10, 1)[6], 115.0);
      expectClose(PEAK(x, 10, 1)[9], 115.0);
      expectClose(PEAK(x, 10, 2)[2], 120.0, '前 2 个波峰');
      expectClose(PEAK(x, 10, 3)[9], double.nan, '只有 2 个波峰');
      expectClose(PEAKBARS(x, 10, 1)[9], 3.0, '9-6');
      expectClose(PEAKBARS(x, 10, 2)[9], 7.0, '9-2');
    });

    test('TROUGH / TROUGHBARS', () {
      expectClose(TROUGH(x, 10, 1)[8], 95.0);
      expectClose(TROUGH(x, 10, 1)[9], 95.0);
      expectClose(TROUGH(x, 10, 2)[4], 96.0);
      expectClose(TROUGHBARS(x, 10, 1)[9], 1.0, '9-8');
      expectClose(TROUGHBARS(x, 10, 2)[9], 5.0, '9-4');
    });

    test('BACKSET 向前赋值', () {
      final cond = <double>[0.0, 0, 1, 0, 0];
      expect(BACKSET(cond, 2), <double>[0, 1, 1, 0, 0]);
      expect(BACKSET(cond, 3), <double>[1, 1, 1, 0, 0]);
    });

    test('FILTER 信号去抖（非未来函数）', () {
      final cond = <double>[1.0, 0, 1, 1, 0, 1];
      expect(FILTER(cond, 1), <double>[1, 0, 1, 0, 0, 1]);
    });

    test('REF 负偏移引用未来', () {
      final c = <double>[1.0, 2, 3, 4, 5];
      final r = REF(c, -1);
      expectClose(r[0], 2.0);
      expectClose(r[3], 5.0);
      expectClose(r[4], double.nan, '尾部补 NaN');
    });

    test('公式级 ZIG 拐点判定（波峰处阶梯跳升）', () {
      final f =
          CompiledFormula.compile('z = zig(close, 10)\nxg = z > ref(z, 1)');
      final k = KlineData(
          List<double>.filled(10, 0),
          List<double>.from(x),
          List<double>.from(x),
          List<double>.from(x),
          List<double>.filled(10, 100),
          List<String>.generate(10, (i) => '$i'));
      final out = f.eval(k)['XG']!;
      expect(out[2], 1, reason: '峰@2 处阶梯跳升');
      expect(out[6], 1, reason: '峰@6 处阶梯跳升');
      expect(out[9], 0);
      expect(f.hasFutureFunctions, isTrue);
    });

    test('hasFutureFunctions 检测', () {
      expect(
          CompiledFormula.compile('xg = close > ma(close, 5)')
              .hasFutureFunctions,
          isFalse);
      expect(
          CompiledFormula.compile('xg = zig(close, 5) > 0').hasFutureFunctions,
          isTrue);
      expect(
          CompiledFormula.compile('xg = peak(close, 5, 1) > 100')
              .hasFutureFunctions,
          isTrue);
      expect(
          CompiledFormula.compile(
                  'a = ma(close, 5)\nb = ma(close, 10)\nxg = backset(cross(a, b), 3) > 0')
              .hasFutureFunctions,
          isTrue);
      expect(
          CompiledFormula.compile('xg = refx(close, 1) > close')
              .hasFutureFunctions,
          isTrue);
      expect(
          CompiledFormula.compile('xg = ref(close, -1) > close')
              .hasFutureFunctions,
          isTrue,
          reason: '负偏移引用未来');
      expect(
          CompiledFormula.compile('xg = ref(close, 1) > 0').hasFutureFunctions,
          isFalse);
      expect(
          CompiledFormula.compile('xg = filter(close > open, 5)')
              .hasFutureFunctions,
          isFalse,
          reason: 'filter 不是未来函数');
    });

    test('函数速用示例公式可编译可求值', () {
      final f = CompiledFormula.compile('z = zig(close, 8)\n'
          'tg = trough(close, 8, 1)\n'
          'xg = close < tg * 1.03 and close > ref(close, 1)');
      final k = KlineData(
          List<double>.filled(30, 0),
          List<double>.generate(30, (i) => 20 + (i % 10)),
          List<double>.generate(30, (i) => 20 + (i % 10)),
          List<double>.generate(30, (i) => 20 + (i % 10)),
          List<double>.filled(30, 100),
          List<String>.generate(30, (i) => '$i'));
      final out = f.eval(k);
      expect(out.containsKey('XG'), isTrue);
      expect(out['XG']!.length, 30);
    });
  });

  group('真实用户公式回归', () {
    // SG 支撑线回踩策略（用户 V2.2.3 提供）：TR 手写 + EMA 代 DMA + BBI + 回踩
    // 曾因此公式发现括号笔误导致"位置73多余)"，整体编译/求值作回归
    const sg = 'zhongjia = (high + low) / 2\n'
        'tr = max(max(high - low, abs(high - ref(close, 1))), abs(low - ref(close, 1)))\n'
        'atrv = ma(tr, 10)\n'
        'dma_zhongjia = ema(zhongjia, 9)\n'
        'dma_atr = ema(atrv, 9)\n'
        'zhichi_yuan = dma_zhongjia - 1.5 * dma_atr\n'
        'zhichi = (ref(zhichi_yuan, 1) + ref(zhichi_yuan, 2) + ref(zhichi_yuan, 3) + ref(zhichi_yuan, 4) + ref(zhichi_yuan, 5) + ref(zhichi_yuan, 6) + ref(zhichi_yuan, 7) + ref(zhichi_yuan, 8) + ref(zhichi_yuan, 9) + 10 * zhichi_yuan) / 20\n'
        'bbi = (ma(close, 3) + ma(close, 6) + ma(close, 12) + ma(close, 24)) / 4\n'
        'zhan5 = count(close > bbi, 5) >= 5\n'
        'guanzhu = zhan5 and (ref(zhan5, 1) == 0)\n'
        'dip = low < zhichi\n'
        'xg = dip and (ref(count(dip, 30), 1) == 0) and (count(guanzhu, 30) >= 1)';

    test('SG 支撑线回踩公式：编译、无未来函数、可求值', () {
      final f = CompiledFormula.compile(sg);
      expect(f.outputs, contains('XG'));
      expect(f.hasFutureFunctions, isFalse);
      final n = 120;
      final closes = List<double>.generate(n, (i) => 10 + (i % 7 - 3) * 0.1);
      final k = KlineData(
        List<double>.generate(n, (i) => closes[i] - 0.2),
        List<double>.from(closes),
        List<double>.generate(n, (i) => closes[i] + 0.2),
        closes,
        List<double>.filled(n, 1000),
        List<String>.generate(n, (i) => '$i'),
      );
      expect(f.eval(k)['XG']!.length, n);
    });

    test('SG 原版 BARSLAST 回踩写法：编译、无未来函数、可求值', () {
      // 用户原始通达信写法：COUNT(LOW<支撑线, BARSLAST(关注信号))
      // 与固定 30 根窗口版互为近似，此处验证 barslast 语义可用
      final f = CompiledFormula.compile('$sg\n'
          'bs = barslast(guanzhu)\n'
          'xg2 = dip and bs >= 0 and bs <= 30');
      expect(f.hasFutureFunctions, isFalse);
      final n = 120;
      final closes = List<double>.generate(n, (i) => 10 + (i % 7 - 3) * 0.1);
      final k = KlineData(
        List<double>.generate(n, (i) => closes[i] - 0.2),
        List<double>.from(closes),
        List<double>.generate(n, (i) => closes[i] + 0.2),
        closes,
        List<double>.filled(n, 1000),
        List<String>.generate(n, (i) => '$i'),
      );
      expect(f.eval(k)['XG2']!.length, n);
    });
  });
}
