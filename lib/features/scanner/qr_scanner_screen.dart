import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  final MobileScannerController _controller = MobileScannerController();
  bool _handled = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw != null && raw.trim().isNotEmpty) {
        _handled = true;
        Navigator.of(context).pop(raw.trim());
        return;
      }
    }
  }

  Future<void> _pickFromGallery() async {
    final picker = ImagePicker();
    final file = await picker.pickImage(source: ImageSource.gallery);
    if (file == null || !mounted) return;
    final capture = await _controller.analyzeImage(file.path);
    if (!mounted) return;
    if (capture != null && capture.barcodes.isNotEmpty) {
      final raw = capture.barcodes.first.rawValue;
      if (raw != null && raw.trim().isNotEmpty) {
        Navigator.of(context).pop(raw.trim());
        return;
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('未在所选图片中识别到二维码')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final supported = Platform.isAndroid || Platform.isIOS || Platform.isMacOS;
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: AppBar(
        title: const Text('扫描节点 / 订阅二维码'),
        actions: [
          if (supported)
            IconButton(
              tooltip: '从相册识图',
              icon: const Icon(Icons.photo_library_outlined),
              onPressed: _pickFromGallery,
            ),
          if (supported)
            IconButton(
              tooltip: '闪光灯',
              icon: const Icon(Icons.flash_on_rounded),
              onPressed: _controller.toggleTorch,
            ),
        ],
      ),
      body: supported
          ? Stack(
              children: [
                MobileScanner(
                  controller: _controller,
                  onDetect: _onDetect,
                ),
                Center(
                  child: Container(
                    width: 240,
                    height: 240,
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: Theme.of(context).colorScheme.primary,
                        width: 2.5,
                      ),
                      borderRadius: BorderRadius.circular(18),
                    ),
                  ),
                ),
                Positioned(
                  left: 24,
                  right: 24,
                  bottom: 36,
                  child: Center(
                    child: FilledButton.tonalIcon(
                      onPressed: _pickFromGallery,
                      icon: const Icon(Icons.image_search_rounded),
                      label: const Text('从相册选择二维码图片'),
                    ),
                  ),
                ),
              ],
            )
          : const Center(
              child: Text('当前桌面平台请直接使用剪贴板导入节点或订阅链接'),
            ),
    );
  }
}
