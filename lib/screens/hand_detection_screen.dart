import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';

class HandDetectionScreen extends StatefulWidget {
  const HandDetectionScreen({super.key});

  @override
  State<HandDetectionScreen> createState() => _HandDetectionScreenState();
}

class _HandDetectionScreenState extends State<HandDetectionScreen> {
  CameraController? _cameraController;
  late final PoseDetector _poseDetector;

  bool _isDetecting = false;
  List<Pose> _poses = [];
  Size? _inputImageSize;
  InputImageRotation? _inputImageRotation;
  CameraLensDirection _cameraLensDirection = CameraLensDirection.front;

  final Map<DeviceOrientation, int> _orientations = {
    DeviceOrientation.portraitUp: 0,
    DeviceOrientation.landscapeLeft: 90,
    DeviceOrientation.portraitDown: 180,
    DeviceOrientation.landscapeRight: 270,
  };

  @override
  void initState() {
    super.initState();
    _poseDetector = PoseDetector(
      options: PoseDetectorOptions(
        model: PoseDetectionModel.base,
        mode: PoseDetectionMode.stream,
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

      final poses = await _poseDetector.processImage(inputImage);
      if (!mounted) {
        _isDetecting = false;
        return;
      }

      setState(() {
        _poses = poses;
      });
    } catch (e) {
      debugPrint('姿态检测错误: $e');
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
    _poseDetector.close();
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
            painter: _PoseHandPainter(
              poses: _poses,
              imageSize: _inputImageSize!,
              rotation: _inputImageRotation!,
              lensDirection: _cameraLensDirection,
            ),
          )
        : null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('手势识别'),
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
                _poses.isEmpty ? '未检测到手部' : '检测到 ${_poses.length} 个姿态',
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

class _PoseHandPainter extends CustomPainter {
  _PoseHandPainter({
    required this.poses,
    required this.imageSize,
    required this.rotation,
    required this.lensDirection,
  });

  final List<Pose> poses;
  final Size imageSize;
  final InputImageRotation rotation;
  final CameraLensDirection lensDirection;

  static const List<List<PoseLandmarkType>> _handConnections = [
    [PoseLandmarkType.leftWrist, PoseLandmarkType.leftThumb],
    [PoseLandmarkType.leftWrist, PoseLandmarkType.leftIndex],
    [PoseLandmarkType.leftWrist, PoseLandmarkType.leftPinky],
    [PoseLandmarkType.leftIndex, PoseLandmarkType.leftPinky],
    [PoseLandmarkType.rightWrist, PoseLandmarkType.rightThumb],
    [PoseLandmarkType.rightWrist, PoseLandmarkType.rightIndex],
    [PoseLandmarkType.rightWrist, PoseLandmarkType.rightPinky],
    [PoseLandmarkType.rightIndex, PoseLandmarkType.rightPinky],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (poses.isEmpty) return;

    final pointPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = Colors.redAccent;

    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..color = Colors.lightBlueAccent;

    for (final pose in poses) {
      for (final connection in _handConnections) {
        final landmark1 = pose.landmarks[connection[0]];
        final landmark2 = pose.landmarks[connection[1]];
        
        if (landmark1 != null && landmark2 != null) {
          final point1 = _toCanvasPoint(landmark1, size);
          final point2 = _toCanvasPoint(landmark2, size);
          canvas.drawLine(point1, point2, linePaint);
        }
      }

      for (final type in [
        PoseLandmarkType.leftWrist,
        PoseLandmarkType.leftThumb,
        PoseLandmarkType.leftIndex,
        PoseLandmarkType.leftPinky,
        PoseLandmarkType.rightWrist,
        PoseLandmarkType.rightThumb,
        PoseLandmarkType.rightIndex,
        PoseLandmarkType.rightPinky,
      ]) {
        final landmark = pose.landmarks[type];
        if (landmark != null) {
          canvas.drawCircle(_toCanvasPoint(landmark, size), 5, pointPaint);
        }
      }
    }
  }

  Offset _toCanvasPoint(PoseLandmark landmark, Size canvasSize) {
    final frameSize = _orientedFrameSize();
    final normalized = _normalizedUiPoint(landmark);
    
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

  Offset _normalizedUiPoint(PoseLandmark landmark) {
    switch (rotation) {
      case InputImageRotation.rotation90deg:
        final x = landmark.x /
            (Platform.isIOS ? imageSize.width : imageSize.height);
        final y = landmark.y /
            (Platform.isIOS ? imageSize.height : imageSize.width);
        return Offset(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));
      case InputImageRotation.rotation270deg:
        final x = 1.0 -
            landmark.x /
                (Platform.isIOS ? imageSize.width : imageSize.height);
        final y = landmark.y /
            (Platform.isIOS ? imageSize.height : imageSize.width);
        return Offset(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));
      case InputImageRotation.rotation180deg:
      case InputImageRotation.rotation0deg:
        var x = landmark.x / imageSize.width;
        final y = landmark.y / imageSize.height;
        if (lensDirection == CameraLensDirection.front) {
          x = 1.0 - x;
        }
        return Offset(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));
    }
  }

  @override
  bool shouldRepaint(_PoseHandPainter oldDelegate) {
    return oldDelegate.poses != poses ||
        oldDelegate.imageSize != imageSize ||
        oldDelegate.rotation != rotation ||
        oldDelegate.lensDirection != lensDirection;
  }
}
