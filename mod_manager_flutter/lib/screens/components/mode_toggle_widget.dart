import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../utils/state_providers.dart';

class ModeToggleWidget extends StatelessWidget {
  final AnimationController modeToggleAnimationController;
  final Animation<double> modeToggleAnimation;
  final ActivationMode activationMode;
  final Function(ActivationMode) onModeChanged;

  const ModeToggleWidget({
    super.key,
    required this.modeToggleAnimationController,
    required this.modeToggleAnimation,
    required this.activationMode,
    required this.onModeChanged,
  });

  @override
  Widget build(BuildContext context) {
    return _ModeToggleContent(
      modeToggleAnimationController: modeToggleAnimationController,
      modeToggleAnimation: modeToggleAnimation,
      activationMode: activationMode,
      onModeChanged: onModeChanged,
    );
  }
}

class _ModeToggleContent extends ConsumerWidget {
  final AnimationController modeToggleAnimationController;
  final Animation<double> modeToggleAnimation;
  final ActivationMode activationMode;
  final Function(ActivationMode) onModeChanged;

  const _ModeToggleContent({
    required this.modeToggleAnimationController,
    required this.modeToggleAnimation,
    required this.activationMode,
    required this.onModeChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDarkMode = ref.watch(isDarkModeProvider);

    return ClipRRect(
      borderRadius: BorderRadius.circular(19),
      child: Container(
        height: 38,
        decoration: _trackDecoration(isDarkMode),
        child: Stack(
          children: [
            // Animated sliding background with liquid wave effect
            _slidingIndicator(
              AnimatedBuilder(
                animation: modeToggleAnimation,
                builder: (context, child) =>
                    _buildLiquid(modeToggleAnimation.value),
              ),
            ),
            // Shadow overlay for the background indicator
            _slidingIndicator(_buildIndicatorShadow()),
            _buildButtons(isDarkMode),
          ],
        ),
      ),
    );
  }

  BoxDecoration _trackDecoration(bool isDarkMode) => BoxDecoration(
    color: isDarkMode
        ? const Color(0xFF1F2937).withValues(alpha: 0.6)
        : const Color(0xFFF3F4F6),
    borderRadius: BorderRadius.circular(19),
    border: Border.all(
      color: isDarkMode
          ? Colors.white.withValues(alpha: 0.08)
          : Colors.black.withValues(alpha: 0.06),
      width: 1,
    ),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: isDarkMode ? 0.2 : 0.05),
        blurRadius: 8,
        offset: const Offset(0, 2),
      ),
    ],
  );

  /// Places [child] under whichever mode is active and slides it across.
  Widget _slidingIndicator(Widget child) {
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 600),
      curve: Curves.easeInOutCubic,
      left: activationMode == ActivationMode.single ? 2 : 76,
      top: 2,
      bottom: 2,
      width: 72,
      child: child,
    );
  }

  Widget _buildLiquid(double animProgress) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(17),
      child: Stack(
        children: [
          // Main gradient background
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.lerp(
                    const Color(0xFF0EA5E9),
                    const Color(0xFF06B6D4),
                    animProgress * 0.3,
                  )!,
                  Color.lerp(
                    const Color(0xFF06B6D4),
                    const Color(0xFF0EA5E9),
                    animProgress * 0.3,
                  )!,
                ],
              ),
            ),
          ),
          // Three wave layers, each fainter and finer, for depth
          _waveLayer(animProgress, 3.0, 1.5, 0.3, 0),
          _waveLayer(animProgress, 2.2, 2.0, 0.2, pi / 2),
          _waveLayer(animProgress, 1.5, 2.5, 0.15, pi),
          // Shimmer effect that flows with the animation
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment(-1.5 + (animProgress * 3.0), -0.5),
                  end: Alignment(0.5 + (animProgress * 3.0), 0.5),
                  colors: [
                    Colors.transparent,
                    Colors.white.withValues(alpha: 0.25),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 0.5, 1.0],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _waveLayer(
    double animProgress,
    double amplitude,
    double frequency,
    double alpha,
    double phaseShift,
  ) {
    return Positioned.fill(
      child: CustomPaint(
        painter: _LiquidWavePainter(
          animationValue: animProgress,
          waveAmplitude: amplitude,
          waveFrequency: frequency,
          color: Colors.white.withValues(alpha: alpha),
          phaseShift: phaseShift,
        ),
      ),
    );
  }

  Widget _buildIndicatorShadow() {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(17),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0EA5E9).withValues(alpha: 0.5),
            blurRadius: 16,
            offset: const Offset(0, 2),
            spreadRadius: 1,
          ),
          BoxShadow(
            color: const Color(0xFF0EA5E9).withValues(alpha: 0.3),
            blurRadius: 24,
            offset: const Offset(0, 4),
          ),
        ],
      ),
    );
  }

  Widget _buildButtons(bool isDarkMode) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildModeButton(
          label: 'Single',
          isActive: activationMode == ActivationMode.single,
          onTap: () => _switchTo(ActivationMode.single),
          isDarkMode: isDarkMode,
          animationController: modeToggleAnimationController,
        ),
        _buildModeButton(
          label: 'Multi',
          isActive: activationMode == ActivationMode.multi,
          onTap: () => _switchTo(ActivationMode.multi),
          isDarkMode: isDarkMode,
          animationController: modeToggleAnimationController,
        ),
      ],
    );
  }

  void _switchTo(ActivationMode mode) {
    if (activationMode == mode) return;
    unawaited(modeToggleAnimationController.forward(from: 0.0));
    onModeChanged(mode);
  }

  Widget _buildModeButton({
    required String label,
    required bool isActive,
    required VoidCallback onTap,
    required bool isDarkMode,
    required AnimationController animationController,
  }) {
    return GestureDetector(
      // The button has no fill of its own, so without this only the letters
      // of the label take clicks.
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 74,
        height: 38,
        alignment: Alignment.center,
        child: AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          style: TextStyle(
            fontSize: 13,
            fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
            color: isActive 
                ? Colors.white
                : isDarkMode 
                    ? Colors.white.withValues(alpha: 0.5)
                    : Colors.black.withValues(alpha: 0.5),
            letterSpacing: 0.3,
          ),
          child: Text(label),
        ),
      ),
    );
  }
}

// Custom painter for liquid wave effect
class _LiquidWavePainter extends CustomPainter {
  final double animationValue;
  final double waveAmplitude;
  final double waveFrequency;
  final Color color;
  final double phaseShift;

  _LiquidWavePainter({
    required this.animationValue,
    required this.waveAmplitude,
    required this.waveFrequency,
    required this.color,
    this.phaseShift = 0.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final path = Path();
    
    // Start from bottom left
    path.moveTo(0, size.height);
    
    // Create smooth wave across the width
    for (double x = 0; x <= size.width; x += 1) {
      final normalizedX = x / size.width;
      
      // Create wave that animates smoothly
      final wave = sin(
        (normalizedX * waveFrequency * 2 * pi) + 
        (animationValue * 4 * pi) + 
        phaseShift
      );
      
      // Apply wave amplitude with smooth falloff at edges
      final edgeFactor = sin(normalizedX * pi);
      final y = (size.height * 0.5) + (wave * waveAmplitude * edgeFactor);
      
      path.lineTo(x, y);
    }
    
    // Complete the path
    path.lineTo(size.width, size.height);
    path.close();
    
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_LiquidWavePainter oldDelegate) {
    return oldDelegate.animationValue != animationValue ||
           oldDelegate.waveAmplitude != waveAmplitude ||
           oldDelegate.waveFrequency != waveFrequency;
  }
}