import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'theme.dart';

/// Monochrome particle mark: a drifting ring of dots around a dense particle
/// core. Tap to make the cloud burst outward and settle back.
class ParticleMark extends StatefulWidget {
  const ParticleMark({super.key, this.size = 132});

  final double size;

  @override
  State<ParticleMark> createState() => _ParticleMarkState();
}

class _Particle {
  const _Particle({
    required this.angle,
    required this.radius,
    required this.dot,
    required this.alpha,
    required this.orbit,
    required this.phase,
    required this.pulse,
    required this.core,
  });

  final double angle;
  final double radius;
  final double dot;
  final double alpha;
  final double orbit;
  final double phase;
  final double pulse;
  final bool core;
}

class _ParticleMarkState extends State<ParticleMark> with TickerProviderStateMixin {
  late final AnimationController _spin;
  late final AnimationController _burst;
  late final Listenable _repaint;
  late final List<_Particle> _particles;

  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(vsync: this, duration: const Duration(seconds: 24));
    _burst = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
    _repaint = Listenable.merge([_spin, _burst]);
    _particles = _buildParticles();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.of(context).disableAnimations;
    if (_reduceMotion) {
      _spin.stop();
    } else if (!_spin.isAnimating) {
      _spin.repeat();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    _burst.dispose();
    super.dispose();
  }

  void _onTap() {
    if (!_reduceMotion) _burst.forward(from: 0);
  }

  List<_Particle> _buildParticles() {
    final random = math.Random(42);
    final particles = <_Particle>[];
    for (var i = 0; i < 180; i++) {
      particles.add(
        _Particle(
          angle: random.nextDouble() * math.pi * 2,
          radius: 0.400 + (random.nextDouble() - 0.5) * 0.024,
          dot: 0.006 + random.nextDouble() * 0.010,
          alpha: 0.22 + random.nextDouble() * 0.65,
          orbit: (random.nextDouble() * 2 - 1) * 0.22,
          phase: random.nextDouble() * math.pi * 2,
          pulse: 0.004 + random.nextDouble() * 0.010,
          core: false,
        ),
      );
    }
    for (var i = 0; i < 120; i++) {
      particles.add(
        _Particle(
          angle: random.nextDouble() * math.pi * 2,
          radius: math.pow(random.nextDouble(), 0.55).toDouble() * 0.135,
          dot: 0.010 + random.nextDouble() * 0.014,
          alpha: 0.50 + random.nextDouble() * 0.50,
          orbit: (random.nextDouble() * 2 - 1) * 0.12,
          phase: random.nextDouble() * math.pi * 2,
          pulse: 0.002 + random.nextDouble() * 0.006,
          core: true,
        ),
      );
    }
    return particles;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      label: 'MAKERY',
      child: RepaintBoundary(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _onTap,
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: AnimatedBuilder(
              animation: _repaint,
              builder: (context, _) => CustomPaint(
                painter: _ParticlePainter(
                  particles: _particles,
                  progress: _spin.value,
                  burst: math.sin(math.pi * _burst.value),
                  color: palette.text,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ParticlePainter extends CustomPainter {
  const _ParticlePainter({
    required this.particles,
    required this.progress,
    required this.burst,
    required this.color,
  });

  final List<_Particle> particles;
  final double progress;
  final double burst;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final scale = size.shortestSide;
    final paint = Paint()..isAntiAlias = true;
    for (final particle in particles) {
      final angle = particle.angle + progress * particle.orbit * math.pi * 2;
      final pulse = math.sin(progress * math.pi * 6 + particle.phase) * particle.pulse;
      final boost = burst * (particle.core ? 0.10 : 0.055);
      final radius = (particle.radius + pulse + boost) * scale;
      final flicker = 0.78 + 0.22 * math.sin(progress * math.pi * 4 + particle.phase);
      final alpha = (particle.alpha * flicker * (1 - 0.55 * burst)).clamp(0.0, 1.0);
      paint.color = color.withValues(alpha: alpha);
      canvas.drawCircle(
        center + Offset(math.cos(angle) * radius, math.sin(angle) * radius),
        particle.dot * scale,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ParticlePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.burst != burst ||
        oldDelegate.color != color ||
        oldDelegate.particles != particles;
  }
}
