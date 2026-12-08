import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../analysis/pick_review.dart';

String _percent(double? value) => value == null
    ? '--'
    : '${value >= 0 ? '+' : ''}${value.toStringAsFixed(2)}%';

String _points(double? value) => value == null
    ? '--'
    : '${value >= 0 ? '+' : ''}${value.toStringAsFixed(2)} 个百分点';

Widget _reviewSection(
  BuildContext context,
  String title,
  List<PickReviewItem> items,
  Color color,
  IconData icon,
) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 12),
      Row(
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 6),
          Text(
            '$title（${items.length}）',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ],
      ),
      const SizedBox(height: 6),
      if (items.isEmpty)
        Text('无', style: Theme.of(context).textTheme.bodySmall)
      else
        ...items.map((item) {
          final pick = item.market.pick;
          return Card(
            margin: const EdgeInsets.symmetric(vertical: 3),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${pick.name}（${pick.code}）',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  SelectableText(item.reason),
                  const SizedBox(height: 6),
                  Text(
                    '${item.market.industry} · 个股近10日 ${_percent(item.market.tenDayChange)}'
                    ' · 行业近10日 ${_percent(item.market.sector?.tenDayChange)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Text(
                    '相对行业 ${_points(item.market.relativeToIndustry10d)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          );
        }),
    ],
  );
}

Future<void> showPickReviewReport(
  BuildContext context,
  PickReviewReport report,
) {
  final snapshot = report.snapshot;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: const Icon(Icons.auto_awesome_outlined),
      title: const Text('AI 近两周板块对照分析'),
      content: SizedBox(
        width: 560,
        child: ListView(
          shrinkWrap: true,
          children: [
            Text(
              '${DateFormat('yyyy-MM-dd HH:mm').format(snapshot.fetchedAt)}'
              ' · ${snapshot.sectors.length} 个行业板块 · ${snapshot.picks.length} 只标的',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            SelectableText(
              report.marketSummary,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
            if (snapshot.warnings.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '数据提示：${snapshot.warnings.join('；')}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
              ),
            ],
            _reviewSection(
              context,
              '重点关注',
              report.byCategory(PickReviewCategory.focus),
              Colors.red.shade700,
              Icons.star_outline,
            ),
            _reviewSection(
              context,
              '可以剔除',
              report.byCategory(PickReviewCategory.remove),
              Colors.green.shade700,
              Icons.remove_circle_outline,
            ),
            _reviewSection(
              context,
              '继续观察',
              report.byCategory(PickReviewCategory.watch),
              Colors.orange.shade800,
              Icons.visibility_outlined,
            ),
            const Divider(height: 24),
            Text(
              '“可以剔除”仅指从当前候选名单降低优先级，不会自动删除标的。'
              '分析仅基于近期价格与板块相对强弱，不包含实时新闻和财务信息，不构成投资建议。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}
