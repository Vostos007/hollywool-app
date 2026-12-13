import 'package:material_ui/material_ui.dart';

import '../models.dart';
import 'theme.dart';

Color parseHex(String hex) {
  final v = int.tryParse(hex.replaceFirst('#', ''), radix: 16) ?? 0x999999;
  return Color(0xFF000000 | v);
}

List<Color> swatchColors(YarnSwatch? s) {
  final colors = s?.hex.map(parseHex).toList() ?? const <Color>[];
  return colors.isEmpty ? const [Color(0xFFBDBDBD)] : colors;
}

/// Round color chip. Several colors draw a melange / gradient; unavailable colors are crossed out.
class SwatchDot extends StatelessWidget {
  const SwatchDot({super.key, required this.swatch, this.size = 28, this.selected = false, this.available = true});

  final YarnSwatch? swatch;
  final double size;
  final bool selected;
  final bool available;

  @override
  Widget build(BuildContext context) {
    final colors = swatchColors(swatch);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(selected ? 2.5 : 0),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: selected ? scheme.primary : Hw.line, width: selected ? 2 : 1),
      ),
      child: CustomPaint(painter: _SwatchPainter(colors, crossed: !available)),
    );
  }
}

class _SwatchPainter extends CustomPainter {
  _SwatchPainter(this.colors, {this.crossed = false});

  final List<Color> colors;
  final bool crossed;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()..isAntiAlias = true;
    if (colors.length == 1) {
      paint.color = colors.first;
    } else {
      paint.shader = SweepGradient(colors: [...colors, colors.first]).createShader(rect);
    }
    canvas.drawOval(rect, paint);
    if (crossed) {
      final line = Paint()
        ..color = Colors.white.withValues(alpha: 0.9)
        ..strokeWidth = size.width / 14;
      canvas.drawLine(
        rect.bottomLeft + Offset(size.width * .2, -size.height * .2),
        rect.topRight + Offset(-size.width * .2, size.height * .2),
        line,
      );
    }
  }

  @override
  bool shouldRepaint(_SwatchPainter old) => old.colors != colors || old.crossed != crossed;
}

/// Picture stand-in while the catalog has no photos: skeins of the first colors side by side.
class YarnCover extends StatelessWidget {
  const YarnCover({super.key, required this.swatches, this.icon});

  final List<YarnSwatch> swatches;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    if (swatches.isEmpty) {
      return ColoredBox(
        color: Hw.placeholder,
        child: Center(child: Icon(icon ?? Icons.inventory_2_outlined, size: 40, color: Hw.brown.withValues(alpha: .5))),
      );
    }
    final shown = swatches.take(6).toList();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final s in shown)
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    for (final c in swatchColors(s)) ...[
                      Color.lerp(c, Colors.white, .12)!,
                      Color.lerp(c, Colors.black, .12)!,
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
