import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'theme.dart';

/// Large particle wordmark inspired by the MiMo hero: the letters are built
/// from sampled glyph pixels, sit in a faint dot field, and assemble/float.
class ParticleWordmark extends StatefulWidget {
  const ParticleWordmark({super.key, this.text = 'MAKERY', this.height = 150});

  final String text;
  final double height;

  @override
  State<ParticleWordmark> createState() => _ParticleWordmarkState();
}

class _WordParticle {
  const _WordParticle({
    required this.x,
    required this.y,
    required this.startX,
    required this.startY,
    required this.radius,
    required this.alpha,
    required this.phase,
    required this.drift,
  });

  final double x;
  final double y;
  final double startX;
  final double startY;
  final double radius;
  final double alpha;
  final double phase;
  final double drift;
}

class _ParticleWordmarkState extends State<ParticleWordmark>
    with TickerProviderStateMixin {
  late final AnimationController _assemble;
  late final AnimationController _drift;
  late final AnimationController _press;
  List<_WordParticle>? _particles;
  Size _size = Size.zero;
  int _generation = 0;
  bool _pending = false;
  bool _reduceMotion = false;
  Offset? _pointer;

  @override
  void initState() {
    super.initState();
    _assemble = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1300),
    )..forward();
    _drift = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 14),
    )..repeat();
    _press = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.of(context).disableAnimations;
    if (_reduceMotion) {
      _assemble.value = 1;
      _drift.stop();
    } else if (!_drift.isAnimating) {
      _drift.repeat();
    }
  }

  @override
  void dispose() {
    _assemble.dispose();
    _drift.dispose();
    _press.dispose();
    super.dispose();
  }

  void _ensureParticles(Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    if ((_size.width - size.width).abs() < 0.5 &&
        (_size.height - size.height).abs() < 0.5 &&
        (_particles != null || _pending)) {
      return;
    }
    _size = size;
    _pending = true;
    final generation = ++_generation;
    _sampleGlyph(size)
        .then((particles) {
          if (!mounted || generation != _generation) return;
          setState(() {
            _particles = particles;
            _pending = false;
          });
        })
        .catchError((_) {
          if (!mounted || generation != _generation) return;
          setState(() => _pending = false);
        });
  }

  Future<List<_WordParticle>> _sampleGlyph(Size size) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final maxWidth = size.width * 0.94;
    var fontSize = size.height * 0.84;
    var painter = _textPainter(fontSize);
    painter.layout();
    if (painter.width > maxWidth && painter.width > 0) {
      fontSize *= maxWidth / painter.width;
      painter = _textPainter(fontSize);
    }
    painter.layout(maxWidth: maxWidth);
    final offset = Offset(
      (size.width - painter.width) / 2,
      (size.height - painter.height) / 2,
    );
    painter.paint(canvas, offset);
    final picture = recorder.endRecording();
    final width = size.width.ceil().clamp(1, 4096);
    final height = size.height.ceil().clamp(1, 4096);
    final image = await picture.toImage(width, height);
    picture.dispose();
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    if (data == null) return const [];

    final bytes = data.buffer.asUint8List();
    final random = math.Random(20261114);
    final particles = <_WordParticle>[];
    const step = 3;
    for (var y = 0; y < height; y += step) {
      final row = y * width * 4;
      for (var x = 0; x < width; x += step) {
        final alpha = bytes[row + x * 4 + 3];
        if (alpha < 96) continue;
        particles.add(
          _WordParticle(
            x: x / width,
            y: y / height,
            startX: random.nextDouble(),
            startY: random.nextDouble() * 1.4 - 0.2,
            radius: 0.75 + random.nextDouble() * 0.85,
            alpha: 0.48 + random.nextDouble() * 0.52,
            phase: random.nextDouble() * math.pi * 2,
            drift: 0.35 + random.nextDouble() * 0.75,
          ),
        );
        if (particles.length >= 2400) return particles;
      }
    }
    return particles;
  }

  TextPainter _textPainter(double fontSize) {
    return TextPainter(
      text: TextSpan(
        text: widget.text,
        style: TextStyle(
          color: const Color(0xFFFFFFFF),
          fontFamily: AppFonts.sans,
          fontFamilyFallback: AppFonts.sansFallback,
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          letterSpacing: fontSize * -0.02,
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      maxLines: 1,
    );
  }

  void _hover(Offset position) {
    setState(() => _pointer = position);
    if (_press.value < 1) _press.forward();
  }

  void _release() {
    if (_press.value > 0) _press.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, widget.height);
        _ensureParticles(size);
        final particles = _particles;
        return Semantics(
          label: widget.text,
          child: RepaintBoundary(
            child: MouseRegion(
              onHover: (event) => _hover(event.localPosition),
              onExit: (_) => _release(),
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (event) => _hover(event.localPosition),
                onPointerMove: (event) => _hover(event.localPosition),
                onPointerUp: (_) => _release(),
                onPointerCancel: (_) => _release(),
                child: SizedBox(
                  width: size.width,
                  height: size.height,
                  child: particles == null
                      ? Center(
                          child: Text(
                            widget.text,
                            style: TextStyle(
                              color: palette.faint.withValues(alpha: 0.22),
                              fontFamily: AppFonts.sans,
                              fontFamilyFallback: AppFonts.sansFallback,
                              fontSize: widget.height * 0.5,
                              fontWeight: FontWeight.w600,
                              letterSpacing: widget.height * 0.5 * -0.02,
                            ),
                          ),
                        )
                      : AnimatedBuilder(
                          animation: Listenable.merge([
                            _assemble,
                            _drift,
                            _press,
                          ]),
                          builder: (context, _) {
                            return CustomPaint(
                              painter: _WordParticlePainter(
                                particles: particles,
                                assemble: _assemble.value,
                                drift: _drift.value,
                                press: _reduceMotion ? 0 : _press.value,
                                pointer: _pointer,
                                color: palette.text,
                              ),
                            );
                          },
                        ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _WordParticlePainter extends CustomPainter {
  const _WordParticlePainter({
    required this.particles,
    required this.assemble,
    required this.drift,
    required this.press,
    required this.pointer,
    required this.color,
  });

  final List<_WordParticle> particles;
  final double assemble;
  final double drift;
  final double press;
  final Offset? pointer;
  final Color color;

  Offset _react(Offset position, Size size, {double amountScale = 1}) {
    final center = pointer;
    if (center == null || press <= 0) return position;
    final radius = size.height * 0.42;
    final delta = position - center;
    final distance = delta.distance;
    if (distance >= radius) return position;
    final falloff = 1 - distance / radius;
    final strength = falloff * falloff * press;
    final direction = distance < 0.001 ? const Offset(1, 0) : delta / distance;
    final tangent = Offset(-direction.dy, direction.dx);
    final amount = size.height * 0.13 * strength * amountScale;
    return position + direction * amount + tangent * amount * 0.9;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final fieldPaint = Paint()..color = color.withValues(alpha: 0.055);
    for (var y = 7.0; y < size.height; y += 13) {
      final shift = (y / 13).round().isEven ? 0.0 : 6.5;
      for (var x = 7.0 + shift; x < size.width; x += 13) {
        final position = _react(Offset(x, y), size, amountScale: 0.45);
        canvas.drawCircle(position, 0.7, fieldPaint);
      }
    }

    final paint = Paint()..isAntiAlias = true;
    final eased = Curves.easeOutCubic.transform(assemble.clamp(0.0, 1.0));
    for (final particle in particles) {
      final target = Offset(particle.x * size.width, particle.y * size.height);
      final start = Offset(
        particle.startX * size.width,
        particle.startY * size.height,
      );
      final wave = math.sin(drift * math.pi * 4 + particle.phase);
      final sway = Offset(
        wave * particle.drift,
        math.cos(drift * math.pi * 4 + particle.phase) * particle.drift * 0.6,
      );
      final base =
          Offset.lerp(start, target, eased)! + sway * (0.35 + 0.65 * eased);
      final position = _react(base, size);
      final alpha = (particle.alpha * (0.35 + 0.65 * eased)).clamp(0.0, 1.0);
      paint.color = color.withValues(alpha: alpha);
      canvas.drawCircle(position, particle.radius, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _WordParticlePainter oldDelegate) {
    return oldDelegate.particles != particles ||
        oldDelegate.assemble != assemble ||
        oldDelegate.drift != drift ||
        oldDelegate.press != press ||
        oldDelegate.pointer != pointer ||
        oldDelegate.color != color;
  }
}
