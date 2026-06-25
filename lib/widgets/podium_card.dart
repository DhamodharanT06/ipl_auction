import 'package:flutter/material.dart';

/// ✅ FIX: No longer wraps itself in [Expanded]. Previously this widget
/// returned `Expanded(child: ...)` directly, which only works when
/// PodiumCard is a *direct* child of a Row/Column. As soon as any wrapper
/// widget (like an entrance animation) was placed between the Row and this
/// card, Flutter would throw "Incorrect use of ParentDataWidget" at runtime.
/// Now the card just renders its content; callers that need flex behavior
/// wrap it in `Expanded` themselves at the call site.
class PodiumCard extends StatelessWidget {
  const PodiumCard({
    super.key,
    required this.name,
    required this.points,
    required this.rank,
  });

  final String name;
  final double points;
  final int rank;

  @override
  Widget build(BuildContext context) {
    final height = rank == 1 ? 150.0 : rank == 2 ? 125.0 : 110.0;
    final color = rank == 1
        ? const Color(0xFFFDE047)
        : rank == 2
            ? const Color(0xFFD1D5DB)
            : const Color(0xFFFB923C);

    return Container(
      height: height,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: color.withOpacity(0.20),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withOpacity(0.60)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text('#$rank', style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(name, textAlign: TextAlign.center, maxLines: 1),
          const SizedBox(height: 4),
          Text(points.toStringAsFixed(1)),
        ],
      ),
    );
  }
}
