import 'dart:math';

import 'package:flutter/material.dart';

import 'pal.dart';

enum TagKind { plain, accent, warn }

class Tag extends StatelessWidget {
  const Tag(this.text, {super.key, this.kind = TagKind.plain, this.onTap});

  final String text;
  final TagKind kind;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    final (fg, bg) = switch (kind) {
      TagKind.accent => (p.acc, p.tint(p.acc)),
      TagKind.warn => (p.warn, p.tint(p.warn)),
      TagKind.plain => (p.txt, p.surf2),
    };
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
        child: Text(text, style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w700)),
      ),
    );
  }
}

enum ButtonKind { primary, ghost, danger }

class BigButton extends StatelessWidget {
  const BigButton(this.label, {super.key, required this.onPressed, this.kind = ButtonKind.primary});

  final String label;
  final VoidCallback? onPressed;
  final ButtonKind kind;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    final (bg, fg) = switch (kind) {
      ButtonKind.primary => (p.acc, p.onAcc),
      ButtonKind.ghost => (p.surf2, p.txt),
      ButtonKind.danger => (p.warn, Colors.white),
    };
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: fg,
          padding: const EdgeInsets.symmetric(vertical: 17),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
        child: Text(label),
      ),
    );
  }
}

class StatBox extends StatelessWidget {
  const StatBox(this.value, this.label, {super.key});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: p.surf2, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        Text(label.toUpperCase(), style: TextStyle(color: p.mut, fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: .8)),
      ]),
    );
  }
}

enum RowState { todo, active, done }

class StepRow extends StatelessWidget {
  const StepRow(this.title, this.trailing, {super.key, this.state = RowState.todo});

  final String title;
  final String trailing;
  final RowState state;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 7),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(color: p.surf2, borderRadius: BorderRadius.circular(16)),
      child: Row(children: [
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: state == RowState.done ? p.acc : null,
            border: Border.all(color: switch (state) { RowState.done => p.acc, RowState.active => p.acc2, RowState.todo => p.line }, width: 2),
          ),
          child: state == RowState.done ? Icon(Icons.check, size: 14, color: p.onAcc) : null,
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500))),
        Text(trailing, style: TextStyle(color: p.mut, fontSize: 11, fontWeight: FontWeight.w700)),
      ]),
    );
  }
}

class ProgressRing extends StatelessWidget {
  const ProgressRing({super.key, required this.progress, required this.label, required this.sub});

  final double progress;
  final String label;
  final String sub;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    return SizedBox(
      width: 190,
      height: 190,
      child: Stack(alignment: Alignment.center, children: [
        CustomPaint(size: const Size(190, 190), painter: _RingPainter(progress, p.line, p.acc)),
        Column(mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: TextStyle(fontSize: 42, fontWeight: FontWeight.w800, color: p.acc)),
          Text(sub, style: TextStyle(fontSize: 12, color: p.mut)),
        ]),
      ]),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.progress, this.track, this.fill);

  final double progress;
  final Color track;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: 84);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 11
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, 2 * pi, false, base..color = track);
    canvas.drawArc(rect, -pi / 2, 2 * pi * progress.clamp(0, 1), false, base..color = fill);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.progress != progress || old.track != track || old.fill != fill;
}

/// A rounded notice with an optional action, used for warnings and errors.
class Banner2 extends StatelessWidget {
  const Banner2(this.text, {super.key, this.kind = TagKind.warn, this.onTap});

  final String text;
  final TagKind kind;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    final color = kind == TagKind.accent ? p.acc : p.warn;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(color: p.tint(color, .12), borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          Icon(kind == TagKind.accent ? Icons.info_outline : Icons.warning_amber_rounded, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: color, fontSize: 12.5))),
        ]),
      ),
    );
  }
}

String mb(num bytes) => '${(bytes / 1e6).toStringAsFixed(bytes < 1e7 ? 1 : 0)} MB';
