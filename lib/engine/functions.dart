/// 通达信风格指标函数库（纯 Dart，零平台依赖）。
///
/// 语义对齐 MyTT（https://github.com/mpquant/MyTT）：
/// - MA/LLV/HHV/SUM/COUNT 为窗口滚动计算，窗口未满时输出 NaN；
/// - EMA 为 span=N、adjust=False 的指数递推：Y[i] = 2/(N+1)*X[i] + (1-2/(N+1))*Y[i-1]；
/// - SMA(X,N,M) 为中国版递推：Y[i] = M/N*X[i] + (1-M/N)*Y[i-1]（等价 alpha=M/N 的 ewm）；
/// - REF 为序列右移 N 位，头部补 NaN；
/// - CROSS(A,B)：A 上穿 B，即 A[i]>B[i] 且 A[i-1]<=B[i-1]（NaN 比较视为假）。
/// 不使用任何未来函数：第 i 根输出仅依赖第 i 根及之前的输入。
library;

import 'dart:math' as math;

const double kNaN = double.nan;

bool _isValid(double v) => !v.isNaN;

/// 算术平均移动平均。前 N-1 根为 NaN（语义同 pandas rolling(mean)）。
List<double> MA(List<double> x, int n) {
  final len = x.length;
  final out = List<double>.filled(len, kNaN);
  double sum = 0;
  int validCount = 0;
  for (var i = 0; i < len; i++) {
    final v = x[i];
    if (_isValid(v)) {
      sum += v;
      validCount++;
    }
    if (i >= n) {
      final old = x[i - n];
      if (_isValid(old)) {
        sum -= old;
        validCount--;
      }
    }
    if (i >= n - 1 && validCount == n) out[i] = sum / n;
  }
  return out;
}

/// 指数移动平均（span=N, adjust=False）。
List<double> EMA(List<double> x, int n) {
  final len = x.length;
  final out = List<double>.filled(len, kNaN);
  if (len == 0) return out;
  final alpha = 2.0 / (n + 1);
  double prev = x[0];
  out[0] = _isValid(prev) ? prev : kNaN;
  for (var i = 1; i < len; i++) {
    final v = x[i];
    if (!_isValid(v)) {
      out[i] = prev;
      continue;
    }
    if (!_isValid(prev)) {
      prev = v;
      out[i] = v;
      continue;
    }
    prev = alpha * v + (1 - alpha) * prev;
    out[i] = prev;
  }
  return out;
}

/// 通达信 SMA(X,N,M)：Y[i] = (X[i]*M + Y[i-1]*(N-M)) / N，Y[0]=X[0]。
List<double> SMA(List<double> x, int n, int m) {
  final len = x.length;
  final out = List<double>.filled(len, kNaN);
  if (len == 0) return out;
  final alpha = m / n;
  double prev = x[0];
  out[0] = _isValid(prev) ? prev : kNaN;
  for (var i = 1; i < len; i++) {
    final v = x[i];
    if (!_isValid(v)) {
      out[i] = prev;
      continue;
    }
    if (!_isValid(prev)) {
      prev = v;
      out[i] = v;
      continue;
    }
    prev = alpha * v + (1 - alpha) * prev;
    out[i] = prev;
  }
  return out;
}

/// 引用 N 根前的值，头部 N 根为 NaN。
/// N 为负数时引用未来（第 i-N 根），尾部 |N| 根为 NaN —— 属未来函数，慎用。
List<double> REF(List<double> x, int n) {
  final len = x.length;
  final out = List<double>.filled(len, kNaN);
  if (n >= 0) {
    for (var i = n; i < len; i++) {
      out[i] = x[i - n];
    }
  } else {
    for (var i = 0; i < len + n; i++) {
      out[i] = x[i - n];
    }
  }
  return out;
}

/// 最近 N 根最低值，窗口未满为 NaN。
List<double> LLV(List<double> x, int n) {
  final len = x.length;
  final out = List<double>.filled(len, kNaN);
  for (var i = n - 1; i < len; i++) {
    var m = x[i];
    for (var j = i - n + 1; j < i; j++) {
      if (x[j] < m) m = x[j];
    }
    out[i] = m;
  }
  return out;
}

/// 最近 N 根最高值，窗口未满为 NaN。
List<double> HHV(List<double> x, int n) {
  final len = x.length;
  final out = List<double>.filled(len, kNaN);
  for (var i = n - 1; i < len; i++) {
    var m = x[i];
    for (var j = i - n + 1; j < i; j++) {
      if (x[j] > m) m = x[j];
    }
    out[i] = m;
  }
  return out;
}

/// 最近 N 根求和，窗口未满为 NaN。
List<double> SUM(List<double> x, int n) {
  final len = x.length;
  final out = List<double>.filled(len, kNaN);
  double sum = 0;
  int cnt = 0;
  for (var i = 0; i < len; i++) {
    final v = x[i];
    if (_isValid(v)) {
      sum += v;
      cnt++;
    }
    if (i >= n) {
      final old = x[i - n];
      if (_isValid(old)) {
        sum -= old;
        cnt--;
      }
    }
    if (i >= n - 1 && cnt == n) out[i] = sum;
  }
  return out;
}

/// 最近 N 根内条件成立的天数，窗口未满为 NaN。
List<double> COUNT(List<double> cond, int n) {
  final len = cond.length;
  final out = List<double>.filled(len, kNaN);
  int cnt = 0;
  for (var i = 0; i < len; i++) {
    if (cond[i] != 0 && _isValid(cond[i])) cnt++;
    if (i >= n && cond[i - n] != 0 && _isValid(cond[i - n])) cnt--;
    if (i >= n - 1) out[i] = cnt.toDouble();
  }
  return out;
}

/// BARSLAST：上一次条件成立到当前的周期数。cond 非 0 的当根输出 0，
/// 此前从未成立为 NaN。只回看历史，非未来函数（语义对齐通达信）。
List<double> BARSLAST(List<double> cond) {
  final len = cond.length;
  final out = List<double>.filled(len, kNaN);
  var last = -1;
  for (var i = 0; i < len; i++) {
    if (cond[i] != 0 && _isValid(cond[i])) last = i;
    if (last >= 0) out[i] = (i - last).toDouble();
  }
  return out;
}

/// 条件选择：cond 非 0 取 a，否则取 b。
List<double> IFF(List<double> cond, List<double> a, List<double> b) {
  final len = cond.length;
  final out = List<double>.filled(len, kNaN);
  for (var i = 0; i < len; i++) {
    final c = cond[i];
    if (!_isValid(c)) {
      out[i] = kNaN;
    } else {
      out[i] = c != 0 ? a[i] : b[i];
    }
  }
  return out;
}

List<double> ABS(List<double> x) =>
    x.map((v) => _isValid(v) ? v.abs() : v).toList();

/// 两序列逐根取大（短序列按最后一根对齐 extend）。
List<double> MAX(List<double> a, List<double> b) =>
    _zip(a, b, (x, y) => x > y ? x : y);

/// 两序列逐根取小。
List<double> MIN(List<double> a, List<double> b) =>
    _zip(a, b, (x, y) => x < y ? x : y);

List<double> _zip(
    List<double> a, List<double> b, double Function(double, double) f) {
  final len = a.length;
  final out = List<double>.filled(len, kNaN);
  for (var i = 0; i < len; i++) {
    final x = a[i];
    final y = b.length == len ? b[i] : b[b.length - 1];
    out[i] = (_isValid(x) && _isValid(y)) ? f(x, y) : kNaN;
  }
  return out;
}

/// A 上穿 B：A[i]>B[i] 且 A[i-1]<=B[i-1]（NaN 比较为假）。
List<double> CROSS(List<double> a, List<double> b) {
  final len = a.length;
  final out = List<double>.filled(len, 0);
  for (var i = 1; i < len; i++) {
    final ai = a[i], bi = b[i], ap = a[i - 1], bp = b[i - 1];
    if (_isValid(ai) && _isValid(bi) && _isValid(ap) && _isValid(bp)) {
      if (ai > bi && ap <= bp) out[i] = 1;
    }
  }
  return out;
}

/// MACD：DIF=EMA(C,12)-EMA(C,26)，DEA=EMA(DIF,9)，MACD=2*(DIF-DEA)。
({List<double> dif, List<double> dea, List<double> macd}) MACD(
    List<double> close,
    {int short = 12,
    int long = 26,
    int mid = 9}) {
  final dif = _sub(EMA(close, short), EMA(close, long));
  final dea = EMA(dif, mid);
  final macd = _sub(dif, dea).map((v) => v.isNaN ? v : v * 2).toList();
  return (dif: dif, dea: dea, macd: macd);
}

/// KDJ（默认 9,3,1）。
({List<double> k, List<double> d, List<double> j}) KDJ(
    List<double> high, List<double> low, List<double> close,
    {int n = 9, int m1 = 3, int m2 = 3}) {
  final rsv = List<double>.filled(close.length, kNaN);
  for (var i = 0; i < close.length; i++) {
    final hh = HHV(high, n)[i];
    final ll = LLV(low, n)[i];
    if (_isValid(hh) && _isValid(ll) && hh != ll) {
      rsv[i] = (close[i] - ll) / (hh - ll) * 100;
    }
  }
  final k = SMA(rsv, m1, 1);
  final d = SMA(k, m2, 1);
  // J = 3K - 2D
  final j = List<double>.filled(close.length, kNaN);
  for (var i = 0; i < close.length; i++) {
    if (_isValid(k[i]) && _isValid(d[i])) j[i] = 3 * k[i] - 2 * d[i];
  }
  return (k: k, d: d, j: j);
}

List<double> _sub(List<double> a, List<double> b) =>
    _zip(a, b, (x, y) => x - y);

// ---------------------------------------------------------------------------
// 常用进阶函数：递归、区间条件、极值位置与统计。
// 除已有明确标识的未来函数族外，下列函数均只依赖当前及历史数据。
// ---------------------------------------------------------------------------

/// DMA(X,A) 动态移动平均：Y[i] = A[i]*X[i] + (1-A[i])*Y[i-1]。
/// A 可以是常量或逐根变化的序列，取值范围为 0~1；首根有效 X 用作初值。
/// X 或 A 缺失时延续上一有效值，A 越界时当前根输出 NaN。
List<double> DMA(List<double> x, List<double> a) {
  final len = x.length;
  final out = List<double>.filled(len, kNaN);
  if (len == 0 || a.isEmpty) return out;
  var prev = kNaN;
  for (var i = 0; i < len; i++) {
    final v = x[i];
    if (!_isValid(v)) {
      out[i] = prev;
      continue;
    }
    if (!_isValid(prev)) {
      prev = v;
      out[i] = v;
      continue;
    }
    final alpha = a.length == len ? a[i] : a.last;
    if (!_isValid(alpha)) {
      out[i] = prev;
      continue;
    }
    if (alpha < 0 || alpha > 1) {
      out[i] = kNaN;
      continue;
    }
    prev = alpha * v + (1 - alpha) * prev;
    out[i] = prev;
  }
  return out;
}

/// 通用滚动窗口计算：窗口未满或含 NaN 时输出 NaN。
List<double> _rollingApply(
    List<double> x, int n, double Function(List<double> window) calculate) {
  if (n < 1) throw ArgumentError('滚动窗口周期 N 必须大于 0');
  final len = x.length;
  final out = List<double>.filled(len, kNaN);
  if (len < n) return out;
  final window = List<double>.filled(n, 0);
  for (var i = n - 1; i < len; i++) {
    var valid = true;
    for (var j = 0; j < n; j++) {
      final v = x[i - n + 1 + j];
      window[j] = v;
      if (!_isValid(v)) valid = false;
    }
    if (valid) out[i] = calculate(window);
  }
  return out;
}

/// WMA(X,N) 线性加权移动平均：窗口内权重从 1 到 N，最新一根权重最大。
List<double> WMA(List<double> x, int n) => _rollingApply(x, n, (w) {
      var weighted = 0.0;
      for (var j = 0; j < n; j++) {
        weighted += w[j] * (j + 1);
      }
      return weighted / (n * (n + 1) / 2);
    });

/// VALUEWHEN(COND,X)：条件成立时取当前 X，否则递归保留上次条件成立时的 X。
/// 第一次条件成立前为 NaN；条件成立但 X 无效时，跟随值也变为无效。
List<double> VALUEWHEN(List<double> cond, List<double> x) {
  final len = x.length;
  final out = List<double>.filled(len, kNaN);
  var last = kNaN;
  for (var i = 0; i < len; i++) {
    if (i < cond.length && cond[i] != 0 && _isValid(cond[i])) last = x[i];
    out[i] = last;
  }
  return out;
}

/// BARSSINCE(COND)：第一次条件成立到当前的周期数，成立后不再被后续触发重置。
List<double> BARSSINCE(List<double> cond) {
  final out = List<double>.filled(cond.length, kNaN);
  var first = -1;
  for (var i = 0; i < cond.length; i++) {
    if (first < 0 && cond[i] != 0 && _isValid(cond[i])) first = i;
    if (first >= 0) out[i] = (i - first).toDouble();
  }
  return out;
}

/// BARSLASTCOUNT(COND)：截至当前连续成立的周期数，当前不成立时为 0。
List<double> BARSLASTCOUNT(List<double> cond) {
  final out = List<double>.filled(cond.length, 0);
  var count = 0;
  for (var i = 0; i < cond.length; i++) {
    count = cond[i] != 0 && _isValid(cond[i]) ? count + 1 : 0;
    out[i] = count.toDouble();
  }
  return out;
}

/// HHVBARS(X,N)：最近 N 根最高点距离当前的周期数，当前根最高为 0。
List<double> HHVBARS(List<double> x, int n) => _rollingApply(x, n, (w) {
      var best = 0;
      for (var j = 1; j < n; j++) {
        if (w[j] > w[best]) best = j;
      }
      return (n - 1 - best).toDouble();
    });

/// LLVBARS(X,N)：最近 N 根最低点距离当前的周期数，当前根最低为 0。
List<double> LLVBARS(List<double> x, int n) => _rollingApply(x, n, (w) {
      var best = 0;
      for (var j = 1; j < n; j++) {
        if (w[j] < w[best]) best = j;
      }
      return (n - 1 - best).toDouble();
    });

/// SUMBARS(X,A)：从当前向前累加 X，首次达到 A 所需的最小周期数（含当前根）。
/// A 可为常量或序列；历史不足、遇到无效值或 A<=0 时输出 NaN。
List<double> SUMBARS(List<double> x, List<double> a) {
  final len = x.length;
  final out = List<double>.filled(len, kNaN);
  if (len == 0 || a.isEmpty) return out;
  for (var i = 0; i < len; i++) {
    final target = a.length == len ? a[i] : a.last;
    if (!_isValid(target) || target <= 0) continue;
    var sum = 0.0;
    var valid = true;
    for (var j = i; j >= 0; j--) {
      final v = x[j];
      if (!_isValid(v)) {
        valid = false;
        break;
      }
      sum += v;
      if (sum >= target) {
        out[i] = (i - j + 1).toDouble();
        break;
      }
    }
    if (!valid) out[i] = kNaN;
  }
  return out;
}

/// EVERY(COND,N)：最近 N 根条件是否每根都成立；窗口未满返回 0。
List<double> EVERY(List<double> cond, int n) {
  if (n < 1) throw ArgumentError('EVERY 的周期 N 必须大于 0');
  return COUNT(cond, n).map((v) => v == n ? 1.0 : 0.0).toList();
}

/// EXIST(COND,N)：最近 N 根内是否至少一根条件成立；窗口未满返回 0。
List<double> EXIST(List<double> cond, int n) {
  if (n < 1) throw ArgumentError('EXIST 的周期 N 必须大于 0');
  return COUNT(cond, n).map((v) => v > 0 ? 1.0 : 0.0).toList();
}

/// LAST(COND,A,B)：从前 A 根到前 B 根的闭区间内条件是否持续成立。
/// A>=B>=0；B=0 表示包含当前根，A=0 表示从首根开始。历史不足返回 0。
List<double> LAST(List<double> cond, int a, int b) {
  if (a < 0 || b < 0 || b > a) {
    throw ArgumentError('LAST 要求 A>=B>=0');
  }
  final out = List<double>.filled(cond.length, 0);
  for (var i = 0; i < cond.length; i++) {
    final end = i - b;
    final start = a == 0 ? 0 : i - a;
    if (end < 0 || start < 0 || start > end) continue;
    var allTrue = true;
    for (var j = start; j <= end; j++) {
      if (cond[j] == 0 || !_isValid(cond[j])) {
        allTrue = false;
        break;
      }
    }
    if (allTrue) out[i] = 1;
  }
  return out;
}

/// LONGCROSS(A,B,N)：此前连续 N 根 A<B，且当前根 A 上穿 B 时返回 1。
List<double> LONGCROSS(List<double> a, List<double> b, int n) {
  if (n < 1) throw ArgumentError('LONGCROSS 的周期 N 必须大于 0');
  final len = a.length;
  final out = List<double>.filled(len, 0);
  for (var i = n; i < len; i++) {
    if (i == 0 || i >= b.length) continue;
    if (!_isValid(a[i]) ||
        !_isValid(b[i]) ||
        !_isValid(a[i - 1]) ||
        !_isValid(b[i - 1]) ||
        !(a[i] > b[i] && a[i - 1] <= b[i - 1])) {
      continue;
    }
    var below = true;
    for (var j = i - n; j < i; j++) {
      if (j >= b.length || !_isValid(a[j]) || !_isValid(b[j]) || a[j] >= b[j]) {
        below = false;
        break;
      }
    }
    if (below) out[i] = 1;
  }
  return out;
}

/// BETWEEN(A,B,C)：A 位于 B、C 之间（含边界，B/C 可反序）时返回 1。
List<double> BETWEEN(List<double> a, List<double> b, List<double> c) {
  final len = a.length;
  final out = List<double>.filled(len, kNaN);
  for (var i = 0; i < len; i++) {
    final av = a[i];
    final bv = b.length == len ? b[i] : b.last;
    final cv = c.length == len ? c[i] : c.last;
    if (!_isValid(av) || !_isValid(bv) || !_isValid(cv)) continue;
    final lower = math.min(bv, cv);
    final upper = math.max(bv, cv);
    out[i] = av >= lower && av <= upper ? 1 : 0;
  }
  return out;
}

/// STD(X,N)：最近 N 根的估算（样本）标准差，分母为 N-1。
List<double> STD(List<double> x, int n) {
  if (n < 2) throw ArgumentError('STD 的周期 N 必须大于等于 2');
  return _rollingApply(x, n, (w) {
    final mean = w.reduce((a, b) => a + b) / n;
    var squared = 0.0;
    for (final v in w) {
      squared += (v - mean) * (v - mean);
    }
    return math.sqrt(squared / (n - 1));
  });
}

/// STDP(X,N)：最近 N 根的总体标准差，分母为 N。
List<double> STDP(List<double> x, int n) => _rollingApply(x, n, (w) {
      final mean = w.reduce((a, b) => a + b) / n;
      var squared = 0.0;
      for (final v in w) {
        squared += (v - mean) * (v - mean);
      }
      return math.sqrt(squared / n);
    });

/// AVEDEV(X,N)：最近 N 根相对其算术平均值的平均绝对偏差。
List<double> AVEDEV(List<double> x, int n) => _rollingApply(x, n, (w) {
      final mean = w.reduce((a, b) => a + b) / n;
      var deviation = 0.0;
      for (final v in w) {
        deviation += (v - mean).abs();
      }
      return deviation / n;
    });

/// 线性回归系数：窗口横轴固定为 0..N-1，返回 (截距, 斜率)。
(double intercept, double slope) _linearRegression(List<double> w) {
  final n = w.length;
  final meanX = (n - 1) / 2;
  final meanY = w.reduce((a, b) => a + b) / n;
  var covariance = 0.0;
  var varianceX = 0.0;
  for (var j = 0; j < n; j++) {
    covariance += (j - meanX) * (w[j] - meanY);
    varianceX += (j - meanX) * (j - meanX);
  }
  final slope = covariance / varianceX;
  return (meanY - slope * meanX, slope);
}

/// SLOPE(X,N)：最近 N 根对时间序号做最小二乘线性回归的斜率。
List<double> SLOPE(List<double> x, int n) {
  if (n < 2) throw ArgumentError('SLOPE 的周期 N 必须大于等于 2');
  return _rollingApply(x, n, (w) => _linearRegression(w).$2);
}

/// FORCAST(X,N)：线性回归对当前根的预测值（通达信函数名保留 FORCAST 拼写）。
List<double> FORCAST(List<double> x, int n) {
  if (n < 2) throw ArgumentError('FORCAST 的周期 N 必须大于等于 2');
  return _rollingApply(x, n, (w) {
    final regression = _linearRegression(w);
    return regression.$1 + regression.$2 * (n - 1);
  });
}

/// SQRT(X)：逐根开平方，负数或无效值返回 NaN。
List<double> SQRT(List<double> x) =>
    x.map((v) => _isValid(v) ? math.sqrt(v) : kNaN).toList();

/// POW(X,Y)：逐根计算 X 的 Y 次幂，两个参数均可为序列。
List<double> POW(List<double> x, List<double> y) =>
    _zip(x, y, (a, b) => math.pow(a, b).toDouble());

// ---------------------------------------------------------------------------
// 未来函数族（zig 之字转向及其配套）。
// 语义对齐通达信 TCalc64 官方函数说明：
//   ZIG(K,N)  价格变化量超过 N% 时转向；PEAK/PEAKBARS/TROUGH/TROUGHBARS(K,N,M)
//   取前 M 个已确认波峰/波谷的值/距离（M=1 为最近一个）；ZIGA(K,X) 为绝对量变体；
//   BACKSET(X,N) 若 X 非 0 将当前到前 N-1 周期置 1。
// ⚠️ 这些是"未来函数"：拐点靠未来走势确认，最新几根的信号可能漂移/重绘，
//    选股结果仅供参考。本实现对整个历史序列计算，与通达信盘中行为一致。
// ---------------------------------------------------------------------------

class _Pivot {
  final int idx;
  final double price;
  final bool isPeak;
  const _Pivot(this.idx, this.price, this.isPeak);
}

/// ZIG 状态机：返回全部已确认拐点（按时间序）。
/// [pct] 为百分数（5 表示 5%）；[absAmt] 非 null 时按绝对量转向（ZIGA）。
List<_Pivot> _zigPivots(List<double> x, double pct, [double? absAmt]) {
  final pivots = <_Pivot>[];
  final len = x.length;
  if (len == 0 || !_isValid(x[0])) return pivots;
  final r = pct / 100.0;
  // trend: 1 上升跟踪 / -1 下降跟踪 / 0 未定（以 x[0] 为锚）
  var trend = 0;
  var maxPrice = x[0], maxIdx = 0;
  var minPrice = x[0], minIdx = 0;
  for (var i = 1; i < len; i++) {
    final v = x[i];
    if (!_isValid(v)) continue;
    if (trend == 1) {
      if (v > maxPrice) {
        maxPrice = v;
        maxIdx = i;
      } else if (maxPrice > 0 &&
          (absAmt != null ? maxPrice - v >= absAmt : v <= maxPrice * (1 - r))) {
        pivots.add(_Pivot(maxIdx, maxPrice, true));
        trend = -1;
        minPrice = v;
        minIdx = i;
      }
    } else if (trend == -1) {
      if (v < minPrice) {
        minPrice = v;
        minIdx = i;
      } else if (minPrice > 0 &&
          (absAmt != null ? v - minPrice >= absAmt : v >= minPrice * (1 + r))) {
        pivots.add(_Pivot(minIdx, minPrice, false));
        trend = 1;
        maxPrice = v;
        maxIdx = i;
      }
    } else if (minPrice > 0) {
      // 未定方向：相对锚点 x[0] 涨/跌破阈值即确认首个拐点
      if (absAmt != null ? v - x[0] >= absAmt : v >= x[0] * (1 + r)) {
        pivots.add(_Pivot(0, x[0], false));
        trend = 1;
        maxPrice = v;
        maxIdx = i;
      } else if (absAmt != null ? x[0] - v >= absAmt : v <= x[0] * (1 - r)) {
        pivots.add(_Pivot(0, x[0], true));
        trend = -1;
        minPrice = v;
        minIdx = i;
      }
    }
  }
  return pivots;
}

/// ZIG 之字转向（未来函数）：输出阶梯序列，第 i 根 = 截至 i 最近一个已确认拐点价。
List<double> ZIG(List<double> x, double pct) => _zigSeries(x, pct, null);

/// ZIGA 之字转向（未来函数，绝对量版）：价格变化超过 [amt] 元时转向。
List<double> ZIGA(List<double> x, double amt) => _zigSeries(x, 0, amt);

List<double> _zigSeries(List<double> x, double pct, double? amt) {
  final len = x.length;
  final out = List<double>.filled(len, kNaN);
  final pivots = _zigPivots(x, pct, amt);
  var p = 0;
  for (var i = 0; i < len; i++) {
    while (p < pivots.length && pivots[p].idx <= i) p++;
    if (p > 0) out[i] = pivots[p - 1].price;
  }
  return out;
}

List<double> _pivotValue(
    List<double> x, double pct, int m, bool wantPeak, bool bars) {
  final len = x.length;
  final out = List<double>.filled(len, kNaN);
  final list = _zigPivots(x, pct).where((p) => p.isPeak == wantPeak).toList();
  if (m < 1 || list.length < m) return out;
  final target = list[list.length - m]; // m=1 为最近一个
  for (var i = target.idx; i < len; i++) {
    out[i] = bars ? (i - target.idx).toDouble() : target.price;
  }
  return out;
}

/// PEAK（未来函数）：前 m 个 ZIG 波峰值，m=1 为最近波峰；该波峰确认前为 NaN。
List<double> PEAK(List<double> x, double pct, int m) =>
    _pivotValue(x, pct, m, true, false);

/// PEAKBARS（未来函数）：前 m 个 ZIG 波峰到当前的周期数。
List<double> PEAKBARS(List<double> x, double pct, int m) =>
    _pivotValue(x, pct, m, true, true);

/// TROUGH（未来函数）：前 m 个 ZIG 波谷值。
List<double> TROUGH(List<double> x, double pct, int m) =>
    _pivotValue(x, pct, m, false, false);

/// TROUGHBARS（未来函数）：前 m 个 ZIG 波谷到当前的周期数。
List<double> TROUGHBARS(List<double> x, double pct, int m) =>
    _pivotValue(x, pct, m, false, true);

/// BACKSET（未来函数）：若 cond 非 0，将当前位置到前 n-1 周期置 1，否则 0。
List<double> BACKSET(List<double> cond, int n) {
  final len = cond.length;
  final out = List<double>.filled(len, 0);
  if (n < 1) return out;
  for (var i = 0; i < len; i++) {
    if (cond[i] != 0 && _isValid(cond[i])) {
      for (var j = i; j >= 0 && j > i - n; j--) {
        out[j] = 1;
      }
    }
  }
  return out;
}

/// FILTER（非未来函数）：信号去抖——条件成立后，其后 n 周期内的信号置 0。
List<double> FILTER(List<double> cond, int n) {
  final len = cond.length;
  final out = List<double>.filled(len, 0);
  var lastTrue = -1;
  for (var i = 0; i < len; i++) {
    if (cond[i] != 0 && _isValid(cond[i])) {
      if (lastTrue < 0 || i - lastTrue > n) out[i] = 1;
      lastTrue = i;
    }
  }
  return out;
}
