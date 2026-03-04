import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

class FaceDetectionScreen extends StatefulWidget {
  const FaceDetectionScreen({super.key});

  @override
  State<FaceDetectionScreen> createState() => _FaceDetectionScreenState();
}

class _FaceDetectionScreenState extends State<FaceDetectionScreen> {
  CameraController? _cameraController;
  late final FaceDetector _faceDetector;

  bool _isDetecting = false;
  List<Face> _faces = <Face>[];
  Size? _inputImageSize;
  InputImageRotation? _inputImageRotation;
  CameraLensDirection _cameraLensDirection = CameraLensDirection.front;

  final Map<DeviceOrientation, int> _orientations =
      <DeviceOrientation, int>{
    DeviceOrientation.portraitUp: 0,
    DeviceOrientation.landscapeLeft: 90,
    DeviceOrientation.portraitDown: 180,
    DeviceOrientation.landscapeRight: 270,
  };

  @override
  void initState() {
    super.initState();
    _faceDetector = FaceDetector(
      options: FaceDetectorOptions(
        enableClassification: true,
        enableContours: true,
        enableLandmarks: true,
        enableTracking: true,
        performanceMode: FaceDetectorMode.accurate,
        minFaceSize: 0.06,
      ),
    );
    _initializeCamera();
  }

  Future<void> _initializeCamera() async {
    final cameras = await availableCameras();
    final camera = cameras.firstWhere(
      (c) => c.lensDirection == CameraLensDirection.front,
      orElse: () => cameras.first,
    );

    _cameraLensDirection = camera.lensDirection;
    _cameraController = CameraController(
      camera,
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup:
          Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
    );

    await _cameraController!.initialize();
    await _cameraController!.startImageStream(_processCameraImage);
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _processCameraImage(CameraImage image) async {
    if (_isDetecting || _cameraController == null) return;
    _isDetecting = true;

    try {
      final inputImage = _toInputImage(image);
      if (inputImage == null) {
        _isDetecting = false;
        return;
      }

      final faces = await _faceDetector.processImage(inputImage);
      if (!mounted) {
        _isDetecting = false;
        return;
      }

      setState(() {
        _faces = faces;
      });
    } catch (e) {
      debugPrint('人脸检测错误: $e');
    }

    _isDetecting = false;
  }

  InputImage? _toInputImage(CameraImage image) {
    if (_cameraController == null) return null;

    final camera = _cameraController!.description;
    final sensorOrientation = camera.sensorOrientation;

    InputImageRotation? rotation;
    if (Platform.isIOS) {
      rotation = InputImageRotationValue.fromRawValue(sensorOrientation);
    } else {
      var rotationCompensation =
          _orientations[_cameraController!.value.deviceOrientation];
      if (rotationCompensation == null) return null;

      if (camera.lensDirection == CameraLensDirection.front) {
        rotationCompensation = (sensorOrientation + rotationCompensation) % 360;
      } else {
        rotationCompensation =
            (sensorOrientation - rotationCompensation + 360) % 360;
      }

      rotation = InputImageRotationValue.fromRawValue(rotationCompensation);
    }
    if (rotation == null) return null;

    final format = InputImageFormatValue.fromRawValue(image.format.raw);
    if (format == null ||
        (Platform.isAndroid && format != InputImageFormat.nv21) ||
        (Platform.isIOS && format != InputImageFormat.bgra8888)) {
      return null;
    }

    if (image.planes.length != 1) return null;
    final plane = image.planes.first;

    _inputImageSize = Size(image.width.toDouble(), image.height.toDouble());
    _inputImageRotation = rotation;

    return InputImage.fromBytes(
      bytes: plane.bytes,
      metadata: InputImageMetadata(
        size: _inputImageSize!,
        rotation: rotation,
        format: format,
        bytesPerRow: plane.bytesPerRow,
      ),
    );
  }

  @override
  void dispose() {
    _cameraController?.dispose();
    _faceDetector.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final customPaint = (_inputImageSize != null && _inputImageRotation != null)
        ? CustomPaint(
            painter: _FaceBoxPainter(
              faces: _faces,
              imageSize: _inputImageSize!,
              rotation: _inputImageRotation!,
              lensDirection: _cameraLensDirection,
            ),
          )
        : null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('人脸检测'),
        backgroundColor: Colors.blue,
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          CameraPreview(controller, child: customPaint),
          Positioned(
            left: 16,
            right: 16,
            bottom: 20,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                _faces.isEmpty ? '未检测到人脸' : '检测到 ${_faces.length} 张人脸',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 16),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FaceBoxPainter extends CustomPainter {
  _FaceBoxPainter({
    required this.faces,
    required this.imageSize,
    required this.rotation,
    required this.lensDirection,
  });

  final List<Face> faces;
  final Size imageSize;
  final InputImageRotation rotation;
  final CameraLensDirection lensDirection;

  @override
  void paint(Canvas canvas, Size size) {
    if (faces.isEmpty) return;

    final boxPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = Colors.greenAccent;

    final contourPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..color = Colors.orangeAccent;

    final landmarkPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = Colors.cyanAccent;

    final labelBackgroundPaint = Paint()..color = Colors.black.withValues(alpha: 0.62);

    final labelStyle = const TextStyle(
      color: Colors.white,
      fontSize: 12,
      fontWeight: FontWeight.w600,
    );

    for (final face in faces) {
      final boxRect = _toCanvasRect(face.boundingBox, size);
      Rect finalRect = boxRect;

      final faceContour = face.contours[FaceContourType.face];
      if (faceContour != null && faceContour.points.isNotEmpty) {
        final contourPath = Path();
        Rect? contourRect;
        for (var i = 0; i < faceContour.points.length; i++) {
          final point = faceContour.points[i];
          final p = _toCanvasPoint(
            Offset(point.x.toDouble(), point.y.toDouble()),
            size,
          );
          if (i == 0) {
            contourPath.moveTo(p.dx, p.dy);
            contourRect = Rect.fromLTWH(p.dx, p.dy, 0, 0);
          } else {
            contourPath.lineTo(p.dx, p.dy);
            contourRect = contourRect?.expandToInclude(Rect.fromLTWH(p.dx, p.dy, 0, 0));
          }
        }
        contourPath.close();
        canvas.drawPath(contourPath, contourPaint);

        if (contourRect != null) {
          finalRect = finalRect.expandToInclude(contourRect);
        }
      }

      final expandedRect = Rect.fromCenter(
        center: finalRect.center,
        width: finalRect.width * 1.12,
        height: finalRect.height * 1.18,
      );
      canvas.drawRect(expandedRect, boxPaint);

      _drawLandmarks(face, canvas, size, landmarkPaint);

      final label = _buildFaceLabel(face);
      if (label.isNotEmpty) {
        _drawLabel(
          canvas,
          expandedRect,
          label,
          labelStyle,
          labelBackgroundPaint,
        );
      }
    }
  }

  void _drawLandmarks(
    Face face,
    Canvas canvas,
    Size canvasSize,
    Paint pointPaint,
  ) {
    for (final landmark in face.landmarks.values) {
      if (landmark == null) continue;
      final p = _toCanvasPoint(
        Offset(
          landmark.position.x.toDouble(),
          landmark.position.y.toDouble(),
        ),
        canvasSize,
      );
      canvas.drawCircle(p, 3.2, pointPaint);
    }
  }

  String _buildFaceLabel(Face face) {
    final items = <String>[];
    if (face.trackingId != null) {
      items.add('ID:${face.trackingId}');
    }
    if (face.smilingProbability != null) {
      items.add('笑容 ${(face.smilingProbability! * 100).toStringAsFixed(0)}%');
    }

    final left = face.leftEyeOpenProbability;
    final right = face.rightEyeOpenProbability;
    if (left != null && right != null) {
      final avg = ((left + right) / 2) * 100;
      items.add('睁眼 ${avg.toStringAsFixed(0)}%');
    }
    return items.join('  ');
  }

  void _drawLabel(
    Canvas canvas,
    Rect faceRect,
    String text,
    TextStyle style,
    Paint bgPaint,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    const padding = 6.0;
    final desiredTop = faceRect.top - painter.height - padding * 2 - 4;
    final top = desiredTop < 0 ? faceRect.bottom + 4 : desiredTop;
    final left =
        faceRect.left.clamp(0.0, math.max(0.0, faceRect.right)).toDouble();

    final bgRect = Rect.fromLTWH(
      left,
      top,
      painter.width + padding * 2,
      painter.height + padding * 2,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(bgRect, const Radius.circular(6)),
      bgPaint,
    );
    painter.paint(canvas, Offset(left + padding, top + padding));
  }

  Rect _toCanvasRect(Rect rect, Size canvasSize) {
    final points = <Offset>[
      _toCanvasPoint(rect.topLeft, canvasSize),
      _toCanvasPoint(rect.topRight, canvasSize),
      _toCanvasPoint(rect.bottomLeft, canvasSize),
      _toCanvasPoint(rect.bottomRight, canvasSize),
    ];

    var minX = points.first.dx;
    var minY = points.first.dy;
    var maxX = points.first.dx;
    var maxY = points.first.dy;

    for (final p in points.skip(1)) {
      minX = math.min(minX, p.dx);
      minY = math.min(minY, p.dy);
      maxX = math.max(maxX, p.dx);
      maxY = math.max(maxY, p.dy);
    }

    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  Offset _toCanvasPoint(Offset point, Size canvasSize) {
    final frameSize = _orientedFrameSize();

    final normalized = _normalizedUiPoint(point);
    final scale = math.max(
      canvasSize.width / frameSize.width,
      canvasSize.height / frameSize.height,
    );
    final scaledWidth = frameSize.width * scale;
    final scaledHeight = frameSize.height * scale;
    final offsetX = (scaledWidth - canvasSize.width) / 2.0;
    final offsetY = (scaledHeight - canvasSize.height) / 2.0;

    return Offset(
      normalized.dx * scaledWidth - offsetX,
      normalized.dy * scaledHeight - offsetY,
    );
  }

  Size _orientedFrameSize() {
    if (rotation == InputImageRotation.rotation90deg ||
        rotation == InputImageRotation.rotation270deg) {
      return Size(
        Platform.isIOS ? imageSize.width : imageSize.height,
        Platform.isIOS ? imageSize.height : imageSize.width,
      );
    }
    return imageSize;
  }

  Offset _normalizedUiPoint(Offset imagePoint) {
    switch (rotation) {
      case InputImageRotation.rotation90deg:
        final x = imagePoint.dx /
            (Platform.isIOS ? imageSize.width : imageSize.height);
        final y = imagePoint.dy /
            (Platform.isIOS ? imageSize.height : imageSize.width);
        return Offset(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));
      case InputImageRotation.rotation270deg:
        final x = 1.0 -
            imagePoint.dx /
                (Platform.isIOS ? imageSize.width : imageSize.height);
        final y = imagePoint.dy /
            (Platform.isIOS ? imageSize.height : imageSize.width);
        return Offset(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));
      case InputImageRotation.rotation180deg:
      case InputImageRotation.rotation0deg:
        var x = imagePoint.dx / imageSize.width;
        final y = imagePoint.dy / imageSize.height;
        if (lensDirection == CameraLensDirection.front) {
          x = 1.0 - x;
        }
        return Offset(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));
    }
  }

  @override
  bool shouldRepaint(_FaceBoxPainter oldDelegate) {
    return oldDelegate.faces != faces ||
        oldDelegate.imageSize != imageSize ||
        oldDelegate.rotation != rotation ||
        oldDelegate.lensDirection != lensDirection;
  }
}
