// Automatic FlutterFlow imports
import '/backend/backend.dart';
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import 'index.dart'; // Imports other custom widgets
import '/custom_code/actions/index.dart'; // Imports custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:math';

class WaveformViewer extends StatefulWidget {
  const WaveformViewer({
    super.key,
    required this.bits,
    this.width,
    this.height,
  });

  final List<int> bits;
  final double? width;
  final double? height;

  @override
  State<WaveformViewer> createState() => _WaveformViewerState();
}

class _WaveformViewerState extends State<WaveformViewer> {
  late Color waveformColor;

  @override
  void initState() {
    super.initState();

    final random = Random();

    waveformColor = Color.fromARGB(
      255,
      random.nextInt(256),
      random.nextInt(256),
      random.nextInt(256),
    );
  }

  @override
  Widget build(BuildContext context) {
    final double viewerHeight = widget.height ?? 120;

    if (widget.bits.isEmpty) {
      return SizedBox(
        width: widget.width ?? double.infinity,
        height: viewerHeight,
        child: const Center(
          child: Text(
            'No waveform data',
            style: TextStyle(color: Colors.grey),
          ),
        ),
      );
    }

    return SizedBox(
      width: widget.width ?? double.infinity,
      height: viewerHeight,
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: CustomPaint(
                size: Size(
                  widget.bits.length * 24.0 + 16,
                  viewerHeight,
                ),
                painter: WaveformPainter(
                  widget.bits,
                  waveformColor,
                ),
              ),
            ),
          ),
          SizedBox(
            width: 30,
            height: viewerHeight,
            child: Stack(
              children: [
                Positioned(
                  top: viewerHeight * 0.30 - 10,
                  left: 10,
                  child: const Text('1'),
                ),
                Positioned(
                  top: viewerHeight * 0.75 - 10,
                  left: 10,
                  child: const Text('0'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class WaveformPainter extends CustomPainter {
  final List<int> bits;
  final Color waveformColor;

  WaveformPainter(
    this.bits,
    this.waveformColor,
  );

  @override
  void paint(Canvas canvas, Size size) {
    final paintLine = Paint()
      ..color = waveformColor
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    final paintGrid = Paint()
      ..color = Colors.grey.withOpacity(0.25)
      ..strokeWidth = 1;

    const double leftPad = 8;
    const double bitWidth = 24;

    final double highY = size.height * 0.30;
    final double lowY = size.height * 0.75;

    for (double x = 0; x < size.width; x += bitWidth) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        paintGrid,
      );
    }

    if (bits.isEmpty) return;

    double x = leftPad;
    double currentY = bits[0] == 1 ? highY : lowY;

    for (int i = 0; i < bits.length; i++) {
      final double nextY = bits[i] == 1 ? highY : lowY;

      if (i > 0 && bits[i] != bits[i - 1]) {
        canvas.drawLine(
          Offset(x, currentY),
          Offset(x, nextY),
          paintLine,
        );

        currentY = nextY;
      }

      canvas.drawLine(
        Offset(x, currentY),
        Offset(x + bitWidth, currentY),
        paintLine,
      );

      x += bitWidth;
    }
  }

  @override
  bool shouldRepaint(covariant WaveformPainter oldDelegate) {
    if (oldDelegate.waveformColor != waveformColor) {
      return true;
    }

    if (oldDelegate.bits.length != bits.length) {
      return true;
    }

    for (int i = 0; i < bits.length; i++) {
      if (oldDelegate.bits[i] != bits[i]) {
        return true;
      }
    }

    return false;
  }
}
