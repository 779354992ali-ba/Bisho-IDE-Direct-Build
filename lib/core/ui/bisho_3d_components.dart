import 'package:flutter/material.dart';

/// Compact glossy icon tile used by Bisho IDE's premium 3D surfaces.
class Bisho3DIcon extends StatelessWidget {
  const Bisho3DIcon({
    super.key,
    required this.icon,
    required this.color,
    this.size = 48,
  });

  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * .29);
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * .13),
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(color, Colors.white, .28)!,
            color,
            Color.lerp(color, Colors.black, .28)!,
          ],
          stops: const [0, .48, 1],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: .25), width: 1),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: .30),
            blurRadius: size * .30,
            offset: Offset(0, size * .10),
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: .22),
            blurRadius: size * .16,
            offset: Offset(0, size * .07),
          ),
        ],
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size * .19),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withValues(alpha: .24),
              Colors.white.withValues(alpha: .02),
            ],
          ),
        ),
        child: Center(
          child: Icon(icon, color: Colors.white, size: size * .51,
            shadows: const [
              Shadow(color: Color(0x66000000), blurRadius: 4, offset: Offset(0, 2)),
            ],
          ),
        ),
      ),
    );
  }
}
