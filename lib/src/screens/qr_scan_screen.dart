import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../state/providers.dart';
import 'chat_screen.dart';

class QrScanScreen extends ConsumerStatefulWidget {
  const QrScanScreen({super.key});

  @override
  ConsumerState<QrScanScreen> createState() => _QrScanScreenState();
}

class _QrScanScreenState extends ConsumerState<QrScanScreen> {
  final MobileScannerController _controller = MobileScannerController();
  bool _processing = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _handleBarcode(BarcodeCapture capture) async {
    if (_processing) return;

    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw == null) continue;

      // Parse p2pchat:<PeerId> format
      String? peerId;
      if (raw.startsWith('p2pchat:')) {
        peerId = raw.substring('p2pchat:'.length).trim();
      } else if (raw.startsWith('12D3KooW')) {
        // Direct PeerId format
        peerId = raw.trim();
      }

      if (peerId != null && peerId.isNotEmpty) {
        _processing = true;
        await _addScannedPeer(peerId);
        return;
      }
    }
  }

  Future<void> _addScannedPeer(String peerId) async {
    final contactService = ref.read(contactServiceProvider);
    await contactService.addContact(peerId: peerId);

    final db = ref.read(databaseProvider);
    final conv = await db.getOrCreateConversation(peerId);

    if (mounted) {
      // Pop the scan screen and the add contact screen, go to chat
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            conversationId: conv.id,
            peerDisplayName: conv.title,
            recipientPeerId: peerId,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan QR Code'),
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _handleBarcode,
          ),
          // Overlay with scan area indicator
          Center(
            child: Container(
              width: 250,
              height: 250,
              decoration: BoxDecoration(
                border: Border.all(
                  color: Theme.of(context).colorScheme.primary,
                  width: 3,
                ),
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          // Instructions at bottom
          Positioned(
            bottom: 48,
            left: 0,
            right: 0,
            child: Text(
              'Point camera at a P2P Chat QR code',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: Colors.white,
                    shadows: [
                      const Shadow(blurRadius: 8, color: Colors.black),
                    ],
                  ),
            ),
          ),
        ],
      ),
    );
  }
}
