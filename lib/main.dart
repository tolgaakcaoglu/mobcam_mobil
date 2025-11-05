import 'dart:async';
import 'dart:convert';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:image/image.dart' as img;

// --- Global Yapılandırma ---
const String CAMERA_WS_URL = 'ws://localhost:8080';
// ----------------------------

late List<CameraDescription> cameras;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Cihazın döndürülmesine izin ver
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  // --- YENİ: Tam ekran modu ---
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  // --------------------------

  try {
    cameras = await availableCameras();
  } catch (e) {
    cameras = [];
    print('Kamera hatası: $e');
  }

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Mobcam Mobil',
      theme: ThemeData.dark(),
      home: CameraScreen(),
    );
  }
}

class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  CameraController? _controller;
  Future<void>? _initializeControllerFuture;

  int _selectedCameraIndex = 0;
  bool _isStreaming = false;
  bool _hasLoggedStreamFormat = false; // Yeni tanılama bayrağı

  WebSocketChannel? _channel;
  bool _isProcessingFrame = false;
  bool _isDimmed = false;
  Timer? _dimmerTimer;

  @override
  void initState() {
    super.initState();
    if (cameras.isNotEmpty) {
      _initializeControllerFuture = _initializeCamera(_selectedCameraIndex);
    }
  }

  // --- Kamerayı kapatma mantığı artık _initializeCamera içinde değil ---
  Future<void> _disposeCamera() async {
    if (_controller == null) return;
    if (_controller!.value.isStreamingImages) {
      await _controller!.stopImageStream();
    }
    await _controller!.dispose();
    _controller = null; // Referansı temizle
  }

  Future<void> _initializeCamera(int cameraIndex) async {
    print("[DEBUG] _initializeCamera başladı.");
    if (cameras.isEmpty) {
      print("[DEBUG] Kamera listesi boş.");
      return;
    }

    ResolutionPreset resolution = ResolutionPreset.medium;
    ImageFormatGroup format = ImageFormatGroup.jpeg;

    try {
      print('[DEBUG] Deneniyor: Medium / JPEG');
      _controller = CameraController(
        cameras[cameraIndex],
        resolution,
        enableAudio: false,
        imageFormatGroup: format,
      );
      await _controller!.initialize();
      print('[DEBUG] BAŞARILI: Medium / JPEG.');
    } catch (e) {
      print('[DEBUG] HATA (Medium/jpeg): $e');
      print('[DEBUG] Deneniyor: Low / JPEG');
      resolution = ResolutionPreset.low;

      try {
        _controller = CameraController(
          cameras[cameraIndex],
          resolution,
          enableAudio: false,
          imageFormatGroup: format,
        );
        await _controller!.initialize();
        print('[DEBUG] BAŞARILI: Low / JPEG.');
      } catch (e2) {
        print('[DEBUG] HATA (Low/jpeg): $e2');
        print('[DEBUG] Tüm denemeler başarısız. Kamera başlatılamadı.');
        // YUV Fallback kaldırıldı.
        if (mounted) setState(() {});
        return;
      }
    }

    if (mounted) {
      setState(() {});
    }
    print("[DEBUG] _initializeCamera bitti.");
  }

  void _resetDimmerTimer() {
    _dimmerTimer?.cancel();
    if (_isStreaming && !_isDimmed) {
      _dimmerTimer = Timer(const Duration(seconds: 10), () {
        if (_isStreaming) {
          setState(() {
            _isDimmed = true;
          });
        }
      });
    }
  }

  void _toggleCamera() async {
    if (cameras.length > 1) {
      bool wasStreaming = _isStreaming;

      if (wasStreaming) {
        await _stopStreaming(); // Durdurmanın bitmesini bekle
      }

      await _disposeCamera();

      setState(() {
        _selectedCameraIndex = (_selectedCameraIndex + 1) % cameras.length;
        _isStreaming = false; // Arayüzün güncellenmesi için
      });

      _initializeControllerFuture = _initializeCamera(_selectedCameraIndex);
      await _initializeControllerFuture; // Yeni kameranın hazır olmasını bekle

      setState(() {}); // Yeni kamera önizlemesini göster

      // 2. Eğer akış daha önce açıksa, yeniden başlat
      if (wasStreaming) {
        _startStreaming();
      }
    }
  }

  void _startStreaming() async {
    if (!_isStreaming &&
        _controller != null &&
        _controller!.value.isInitialized) {
      // Akış sırasında cihaz yönünü kilitle
      // final orientation = MediaQuery.of(context).orientation;
      // if (orientation == Orientation.landscape) {
      //   SystemChrome.setPreferredOrientations([
      //     DeviceOrientation.landscapeLeft,
      //     DeviceOrientation.landscapeRight,
      //   ]);
      // } else {
      //   SystemChrome.setPreferredOrientations([
      //     DeviceOrientation.portraitUp,
      //     DeviceOrientation.portraitDown,
      //   ]);
      // }

      _hasLoggedStreamFormat = false; // Tanılama bayrağını sıfırla

      setState(() {
        _isStreaming = true;
      });
      _resetDimmerTimer();

      try {
        _channel = WebSocketChannel.connect(Uri.parse(CAMERA_WS_URL));
        _channel!.stream.listen(
          (message) {},
          onError: (error) {
            print('WebSocket Hatası: $error');
            _stopStreaming();
          },
          onDone: () {
            print('WebSocket Bağlantısı Kapandı.');
            _stopStreaming();
          },
        );

        await _controller!.startImageStream((CameraImage image) {
          // [DEBUG] Akış formatını sadece bir kez konsola yazdır
          if (!_hasLoggedStreamFormat) {
            print(
              '[DEBUG] Görüntü akışı başladı. Gelen format: ${image.format.group}',
            );
            _hasLoggedStreamFormat = true;
          }

          if (_isProcessingFrame || !_isStreaming || _channel == null) return;
          _isProcessingFrame = true;

          try {
            Map<String, dynamic>? frameData;
            final currentOrientation = MediaQuery.of(context).orientation;

            // 1. JPEG KONTROLÜ
            if (image.format.group == ImageFormatGroup.jpeg) {
              Uint8List jpegData = image.planes[0].bytes;
              int width = image.width;
              int height = image.height;

              // Cihaz dikey tutuluyorsa (ve sensör yatay veriyorsa) döndür
              if (currentOrientation == Orientation.portrait &&
                  width > height) {
                img.Image? originalImage = img.decodeJpg(jpegData);
                if (originalImage != null) {
                  img.Image rotatedImage = img.copyRotate(
                    originalImage,
                    angle: 90,
                  );
                  jpegData = Uint8List.fromList(
                    img.encodeJpg(rotatedImage, quality: 85),
                  );
                  width = rotatedImage.width;
                  height = rotatedImage.height;
                }
              }

              final String jpegBase64 = base64Encode(jpegData);
              frameData = {
                'type': 'jpeg',
                'width': width,
                'height': height,
                'frame': jpegBase64,
              };
            }
            // 2. YUV KONTROLÜ
            else if (image.format.group == ImageFormatGroup.yuv420) {
              frameData = _processYuvFrame(image);
              if (frameData != null) {
                frameData['type'] = 'yuv';
                // int width = frameData['width'];
                // int height = frameData['height'];

                // Genişlik/Yükseklik değiştirme bloğu kaldırıldı.
                // Artık metadata piksel verisiyle tutarlı.
              }
            } else {
              print(
                'HATA: Desteklenmeyen görüntü formatı: ${image.format.group}',
              );
              _isProcessingFrame = false;
              return;
            }

            if (frameData != null) {
              _channel!.sink.add(jsonEncode(frameData));
            }
          } catch (e) {
            print('Veri Gönderme Hatası: $e');
          } finally {
            _isProcessingFrame = false;
          }
        });

        print(
          'Akış başladı: $CAMERA_WS_URL. Boyut: ${_controller!.value.previewSize?.width.toInt()}x${_controller!.value.previewSize?.height.toInt()}',
        );
      } catch (e) {
        print('WebSocket bağlantı hatası: $e');
        _stopStreaming();
      }
    }
  }

  Map<String, dynamic>? _processYuvFrame(CameraImage image) {
    try {
      final int width = image.width;
      final int height = image.height;

      final Plane yPlane = image.planes[0];
      final Uint8List yData = _processPlane(
        yPlane.bytes,
        yPlane.bytesPerRow,
        yPlane.bytesPerPixel ?? 1,
        yPlane.width ?? width,
        yPlane.height ?? height,
      );

      final Plane uPlane = image.planes[1];
      final int uWidth = uPlane.width ?? (width + 1) ~/ 2;
      final int uHeight = uPlane.height ?? (height + 1) ~/ 2;

      final Uint8List uData = _processPlane(
        uPlane.bytes,
        uPlane.bytesPerRow,
        uPlane.bytesPerPixel ?? 1,
        uWidth,
        uHeight,
      );

      final Plane vPlane = image.planes[2];
      final int vWidth = vPlane.width ?? (width + 1) ~/ 2;
      final int vHeight = vPlane.height ?? (height + 1) ~/ 2;

      final Uint8List vData = _processPlane(
        vPlane.bytes,
        vPlane.bytesPerRow,
        vPlane.bytesPerPixel ?? 1,
        vWidth,
        vHeight,
      );

      final String yBase64 = base64Encode(yData);
      final String uBase64 = base64Encode(uData);
      final String vBase64 = base64Encode(vData);

      return {
        'width': width,
        'height': height,
        'uvWidth': uWidth,
        'yData': yBase64,
        'uData': uBase64,
        'vData': vBase64,
      };
    } catch (e) {
      print("YUV İşleme Hatası: $e");
      return null;
    }
  }

  Uint8List _processPlane(
    Uint8List bytes,
    int bytesPerRow,
    int bytesPerPixel,
    int logicalWidth,
    int logicalHeight,
  ) {
    final int totalBytes = logicalWidth * logicalHeight;

    if (totalBytes <= 0) {
      print('YUV Düzlem hatası: totalBytes 0 veya negatif.');
      return Uint8List(0);
    }

    final Uint8List cleanBytes = Uint8List(totalBytes);
    int cleanIndex = 0;

    if (bytesPerRow == logicalWidth && bytesPerPixel == 1) {
      if (bytes.length == totalBytes) {
        return bytes;
      } else if (bytes.length > totalBytes) {
        return bytes.sublist(0, totalBytes);
      }
    }

    for (int y = 0; y < logicalHeight; y++) {
      int rowStart = y * bytesPerRow;
      if (rowStart >= bytes.length) break;

      for (int x = 0; x < logicalWidth; x++) {
        final int paddedIndex = rowStart + (x * bytesPerPixel);
        if (paddedIndex < bytes.length && cleanIndex < totalBytes) {
          cleanBytes[cleanIndex++] = bytes[paddedIndex];
        } else {
          y = logicalHeight;
          break;
        }
      }
    }
    return cleanBytes;
  }

  Future<void> _stopStreaming() async {
    _dimmerTimer?.cancel();
    // Yön kilidini kaldır
    // await SystemChrome.setPreferredOrientations([
    //   DeviceOrientation.portraitUp,
    //   DeviceOrientation.portraitDown,
    //   DeviceOrientation.landscapeLeft,
    //   DeviceOrientation.landscapeRight,
    // ]);

    if (_isStreaming) {
      setState(() {
        _isStreaming = false;
      });
      // --- DÜZELTME: Kapatma mantığı artık _disposeCamera'da ---
      if (_controller != null && _controller!.value.isStreamingImages) {
        await _controller!.stopImageStream();
      }
      if (_channel != null) {
        await _channel!.sink.close();
      }
      _isProcessingFrame = false;
      print('Akış durduruldu.');
    }
  }

  @override
  void dispose() {
    _dimmerTimer?.cancel();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    _stopStreaming();
    // --- DÜZELTME: Widget kapandığında kamerayı manuel kapat ---
    _disposeCamera();
    // ----------------------------------------------------
    super.dispose();
  }

  // --- YENİ: BUILD METODU (Tam Ekran Arayüz) ---
  @override
  Widget build(BuildContext context) {
    // Tam ekran için sistem arayüzünü tekrar gizle (opsiyonel)
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    return Scaffold(
      resizeToAvoidBottomInset: false, // UI kaymasını engeller
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: _resetDimmerTimer,
        onPanDown: (_) => _resetDimmerTimer(),
        behavior: HitTestBehavior.translucent,
        child: FutureBuilder<void>(
          future: _initializeControllerFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.done) {
              if (_controller != null && _controller!.value.isInitialized) {
                // --- DÜZELTME: Stack ve OrientationBuilder YER DEĞİŞTİ ---
                // Bu, "Incorrect use of ParentDataWidget" hatasını çözer.
                return OrientationBuilder(
                  builder: (context, orientation) {
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        _buildCameraPreview(orientation), // Arka plan (Kamera)
                        // Kontroller (Positioned) doğrudan Stack içinde
                        orientation == Orientation.portrait
                            ? _buildPortraitControls()
                            : _buildLandscapeControls(),
                        if (_isDimmed)
                          Container(
                            color: Colors.black.withOpacity(0.98),
                            alignment: Alignment.center,
                            child: SlideToUnlock(
                              onUnlocked: () {
                                setState(() {
                                  _isDimmed = false;
                                });
                                _resetDimmerTimer();
                              },
                            ),
                          ),
                      ],
                    );
                  },
                );
                // --- DÜZELTME SONU ---
              } else {
                return _buildErrorUI('Kamera bulunamadı veya başlatılamadı.');
              }
            } else if (snapshot.hasError) {
              return _buildErrorUI('Kamera başlatma hatası: ${snapshot.error}');
            } else {
              return const Center(child: CircularProgressIndicator());
            }
          },
        ),
      ),
    );
  }

  // --- YENİ: Hata Arayüzü ---
  Widget _buildErrorUI(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 18, color: Colors.white70),
        ),
      ),
    );
  }

  // --- YENİ: Tam Ekran Kamera Önizlemesi ---
  Widget _buildCameraPreview(Orientation orientation) {
    if (_controller == null || !_controller!.value.isInitialized) {
      return Container(color: Colors.black);
    }

    // Ekranı doldurmak için FittedBox kullan
    return FittedBox(
      fit: BoxFit.contain,
      child: SizedBox(
        width: _controller!.value.previewSize!.width.toDouble(),
        // height: _controller!.value.previewSize!.height.toDouble(),
        child: CameraPreview(_controller!),
      ),
    );
  }

  // --- YENİ: Görüntü Üzerindeki Kontroller ---
  // --- BU WIDGET KALDIRILDI (Artık Gerekmiyor) ---
  // Widget _buildControlsOverlay() {
  // ...
  // }
  // ---------------------------------------------

  // --- YENİ: Dikey Kontrol Arayüzü ---
  Widget _buildPortraitControls() {
    return Positioned(
      bottom: 24,
      left: 24,
      right: 24,
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildStatusIndicator(),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _buildToggleButton(),
                _buildDimButton(),
                _buildStreamButton(),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // --- YENİ: Yatay Kontrol Arayüzü ---
  Widget _buildLandscapeControls() {
    return Positioned(
      left: 24,
      bottom: 24,
      child: SafeArea(
        child: SizedBox(
          width: MediaQuery.of(context).size.width - 48,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  _buildStatusIndicator(),
                  const SizedBox(height: 24),
                  _buildToggleButton(),
                  const SizedBox(width: 16),
                  _buildDimButton(),
                ],
              ),
              _buildStreamButton(),
            ],
          ),
        ),
      ),
    );
  }

  // --- YENİ: Durum Göstergesi (Yarı Saydam) ---
  Widget _buildStatusIndicator() {
    // Sadece akış varsa durumu göster
    if (!_isStreaming) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: .5),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Text(
        'AKTİF (${_controller!.value.previewSize?.width.toInt()}x${_controller!.value.previewSize?.height.toInt()})',
        style: const TextStyle(
          color: Colors.greenAccent,
          fontWeight: FontWeight.bold,
          fontSize: 14,
        ),
        textAlign: TextAlign.center,
      ),
    );
  }

  // --- YENİ: Akış Butonu (FAB Stili) ---
  Widget _buildStreamButton() {
    return FloatingActionButton.large(
      onPressed: _isStreaming ? _stopStreaming : _startStreaming,
      backgroundColor: _isStreaming
          ? Colors.red.shade700
          : Colors.green.shade700,
      child: Icon(
        _isStreaming ? Icons.stop : Icons.play_arrow,
        color: Colors.white,
        size: 38,
      ),
    );
  }

  // --- YENİ: Kamera Değiştirme Butonu (FAB Stili) ---
  Widget _buildToggleButton() {
    // Sadece 1'den fazla kamera varsa göster
    if (cameras.length <= 1) return const SizedBox.shrink();

    return FloatingActionButton(
      onPressed: _toggleCamera,
      backgroundColor: Colors.black.withValues(alpha: .5),
      mini: true,
      child: const Icon(Icons.flip_camera_ios, color: Colors.white, size: 20),
    );
  }

  Widget _buildDimButton() {
    if (!_isStreaming) return const SizedBox.shrink();

    return FloatingActionButton(
      onPressed: () {
        setState(() {
          _isDimmed = !_isDimmed;
        });
      },
      backgroundColor: Colors.black.withOpacity(0.5),
      mini: true,
      child: Icon(
        _isDimmed ? Icons.lightbulb : Icons.lightbulb_outline,
        color: Colors.white,
        size: 20,
      ),
    );
  }
}

class SlideToUnlock extends StatefulWidget {
  final VoidCallback onUnlocked;

  const SlideToUnlock({Key? key, required this.onUnlocked}) : super(key: key);

  @override
  _SlideToUnlockState createState() => _SlideToUnlockState();
}

class _SlideToUnlockState extends State<SlideToUnlock> {
  double _dragPosition = 0;
  bool _unlocked = false;

  @override
  Widget build(BuildContext context) {
    final orientation = MediaQuery.of(context).orientation;

    return LayoutBuilder(
      builder: (context, constraints) {
        final double trackWidth = orientation == Orientation.landscape
            ? constraints.maxWidth * 0.5
            : constraints.maxWidth * 0.8;
        final double thumbSize = 50;
        final double maxDrag = trackWidth - thumbSize;

        return GestureDetector(
          onHorizontalDragUpdate: (details) {
            setState(() {
              _dragPosition = (_dragPosition + details.delta.dx).clamp(
                0.0,
                maxDrag,
              );
            });
          },
          onHorizontalDragEnd: (details) {
            if (_dragPosition >= maxDrag * 0.9) {
              if (!_unlocked) {
                _unlocked = true;
                widget.onUnlocked();
              }
            } else {
              setState(() {
                _dragPosition = 0;
              });
            }
          },
          child: Container(
            width: trackWidth,
            height: thumbSize,
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.2),
              borderRadius: BorderRadius.circular(thumbSize / 2),
            ),
            child: Stack(
              children: [
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 50),
                  left: _dragPosition,
                  child: Container(
                    width: thumbSize,
                    height: thumbSize,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.arrow_forward_ios,
                      color: Colors.black54,
                    ),
                  ),
                ),
                Center(
                  child: Text(
                    'Kilidi Açmak İçin Kaydırın',
                    style: TextStyle(
                      color: Colors.white.withOpacity(0.6),
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
