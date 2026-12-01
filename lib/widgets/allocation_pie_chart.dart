import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../core/formatting.dart';
import '../data/portfolio/portfolio_allocation.dart';
import '../data/settings/display_settings.dart';

/// Brand-themed allocation donut — CustomPaint only (no chart package).
class AllocationPieChart extends StatelessWidget {
  const AllocationPieChart({
    super.key,
    required this.slices,
    this.onSliceTap,
    this.size = 168,
    this.breachHints = const [],
  });

  final List<PortfolioAllocationSlice> slices;
  final ValueChanged<PortfolioAllocationSlice>? onSliceTap;
  final double size;
  final List<String> breachHints;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    if (slices.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(
          'No allocation yet.',
          textAlign: TextAlign.center,
          style: theme.textTheme.muted,
        ),
      );
    }

    final colors = _sliceColors(theme, slices.length);
    final priceFormat = context.select<DisplaySettings, PriceFormat>(
      (d) => d.priceFormat,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 720;
        final chart = SizedBox(
          width: size,
          height: size,
          child: CustomPaint(
            painter: _AllocationPiePainter(
              slices: slices,
              colors: colors,
              trackColor: theme.colorScheme.border.withValues(alpha: 0.45),
            ),
          ),
        );
        final legend = _Legend(
          slices: slices,
          colors: colors,
          priceFormat: priceFormat,
          onSliceTap: onSliceTap,
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Allocation', style: theme.textTheme.large),
            const SizedBox(height: 10),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  chart,
                  const SizedBox(width: 20),
                  Expanded(child: legend),
                ],
              )
            else ...[
              Center(child: chart),
              const SizedBox(height: 12),
              legend,
            ],
            if (breachHints.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                breachHints.join(' · '),
                style: theme.textTheme.muted,
              ),
            ],
          ],
        );
      },
    );
  }

  /// Derive distinct fills from the active brand scheme (no ad-hoc hex).
  static List<Color> _sliceColors(ShadThemeData theme, int count) {
    final scheme = theme.colorScheme;
    final base = <Color>[
      scheme.secondary,
      scheme.primary,
      scheme.selection,
      scheme.primary.withValues(alpha: 0.72),
      scheme.secondary.withValues(alpha: 0.85),
      Color.lerp(scheme.primary, scheme.secondary, 0.45) ?? scheme.primary,
      Color.lerp(scheme.primary, scheme.foreground, 0.25) ?? scheme.primary,
      Color.lerp(scheme.secondary, scheme.border, 0.35) ?? scheme.secondary,
    ];
    if (count <= base.length) return base.take(count).toList();
    return [
      for (var i = 0; i < count; i++) base[i % base.length],
    ];
  }
}

class _Legend extends StatelessWidget {
  const _Legend({
    required this.slices,
    required this.colors,
    required this.priceFormat,
    this.onSliceTap,
  });

  final List<PortfolioAllocationSlice> slices;
  final List<Color> colors;
  final PriceFormat priceFormat;
  final ValueChanged<PortfolioAllocationSlice>? onSliceTap;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return Column(
      children: [
        for (var i = 0; i < slices.length; i++) ...[
          if (i > 0) const SizedBox(height: 4),
          _LegendRow(
            slice: slices[i],
            color: colors[i],
            priceFormat: priceFormat,
            onTap: slices[i].symbol != null && onSliceTap != null
                ? () => onSliceTap!(slices[i])
                : null,
            textStyle: theme.textTheme.small,
            mutedStyle: theme.textTheme.muted,
          ),
        ],
      ],
    );
  }
}

class _LegendRow extends StatelessWidget {
  const _LegendRow({
    required this.slice,
    required this.color,
    required this.priceFormat,
    required this.textStyle,
    required this.mutedStyle,
    this.onTap,
  });

  final PortfolioAllocationSlice slice;
  final Color color;
  final PriceFormat priceFormat;
  final TextStyle? textStyle;
  final TextStyle? mutedStyle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Row(
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            slice.label,
            style: textStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '${slice.weightPct.toStringAsFixed(0)}%',
          style: textStyle,
        ),
        const SizedBox(width: 8),
        Text(
          formatDisplayMoney(slice.value, priceFormat),
          style: mutedStyle,
        ),
      ],
    );

    if (onTap == null) {
      return SizedBox(height: 44, child: Align(child: row));
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(height: 44, child: Align(child: row)),
    );
  }
}

class _AllocationPiePainter extends CustomPainter {
  _AllocationPiePainter({
    required this.slices,
    required this.colors,
    required this.trackColor,
  });

  final List<PortfolioAllocationSlice> slices;
  final List<Color> colors;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2;
    final stroke = radius * 0.42;
    final rect = Rect.fromCircle(center: center, radius: radius - stroke / 2);

    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = trackColor
      ..strokeCap = StrokeCap.butt;
    canvas.drawArc(rect, 0, math.pi * 2, false, track);

    var start = -math.pi / 2;
    for (var i = 0; i < slices.length; i++) {
      final sweep = (slices[i].weight.clamp(0.0, 1.0)) * math.pi * 2;
      if (sweep <= 0) continue;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = colors[i]
        ..strokeCap = StrokeCap.butt;
      canvas.drawArc(rect, start, sweep, false, paint);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _AllocationPiePainter oldDelegate) {
    return oldDelegate.slices != slices ||
        oldDelegate.colors != colors ||
        oldDelegate.trackColor != trackColor;
  }
}
