import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'status_indicator.dart';

class MessageBubble extends StatelessWidget {
  final String content;
  final bool isOutgoing;
  final String status;
  final int timestampMs;
  final String? messageId;
  final VoidCallback? onLongPress;

  const MessageBubble({
    super.key,
    required this.content,
    required this.isOutgoing,
    required this.status,
    required this.timestampMs,
    this.messageId,
    this.onLongPress,
  });

  /// Try to parse content as a file message JSON.
  Map<String, dynamic>? _tryParseFile() {
    try {
      final decoded = jsonDecode(content);
      if (decoded is Map<String, dynamic> && decoded['type'] == 'file') {
        return decoded;
      }
    } catch (_) {}
    return null;
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _saveFile(BuildContext context, Map<String, dynamic> fileData) async {
    final fileName = fileData['name'] as String? ?? 'file';
    final b64 = fileData['data'] as String? ?? '';

    final outputPath = await FilePicker.platform.saveFile(
      dialogTitle: 'Save file',
      fileName: fileName,
    );
    if (outputPath == null) return;

    try {
      final bytes = base64Decode(b64);
      await File(outputPath).writeAsBytes(bytes);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved to $outputPath')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final time = DateTime.fromMillisecondsSinceEpoch(timestampMs);
    final timeStr =
        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

    final fileData = _tryParseFile();
    final isFile = fileData != null;

    final fgColor = isOutgoing
        ? theme.colorScheme.onPrimary
        : theme.colorScheme.onSurface;

    return Align(
      alignment: isOutgoing ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: onLongPress,
        child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.75,
        ),
        margin: const EdgeInsets.symmetric(vertical: 2, horizontal: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isOutgoing
              ? theme.colorScheme.primary
              : theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isOutgoing ? 16 : 4),
            bottomRight: Radius.circular(isOutgoing ? 4 : 16),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (isFile)
              _FileBubbleContent(
                fileData: fileData,
                fgColor: fgColor,
                isOutgoing: isOutgoing,
                formatSize: _formatSize,
                onSave: () => _saveFile(context, fileData),
              )
            else
              Text(
                content,
                style: TextStyle(color: fgColor),
              ),
            const SizedBox(height: 2),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  timeStr,
                  style: TextStyle(
                    fontSize: 11,
                    color: isOutgoing
                        ? theme.colorScheme.onPrimary.withValues(alpha: 0.7)
                        : theme.colorScheme.outline,
                  ),
                ),
                if (isOutgoing) ...[
                  const SizedBox(width: 4),
                  StatusIndicator(
                    status: status,
                    color: theme.colorScheme.onPrimary.withValues(alpha: 0.7),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
      ),
    );
  }
}

class _FileBubbleContent extends StatelessWidget {
  final Map<String, dynamic> fileData;
  final Color fgColor;
  final bool isOutgoing;
  final String Function(int) formatSize;
  final VoidCallback onSave;

  const _FileBubbleContent({
    required this.fileData,
    required this.fgColor,
    required this.isOutgoing,
    required this.formatSize,
    required this.onSave,
  });

  IconData _iconForMime(String mime) {
    if (mime.startsWith('image/')) return Icons.image;
    if (mime.startsWith('video/')) return Icons.video_file;
    if (mime.startsWith('audio/')) return Icons.audio_file;
    if (mime == 'application/pdf') return Icons.picture_as_pdf;
    return Icons.insert_drive_file;
  }

  @override
  Widget build(BuildContext context) {
    final name = fileData['name'] as String? ?? 'file';
    final size = fileData['size'] as int? ?? 0;
    final mime = fileData['mime'] as String? ?? 'application/octet-stream';

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(_iconForMime(mime), color: fgColor, size: 32),
        const SizedBox(width: 8),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                style: TextStyle(
                  color: fgColor,
                  fontWeight: FontWeight.w600,
                ),
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                formatSize(size),
                style: TextStyle(
                  color: fgColor.withValues(alpha: 0.7),
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          onPressed: onSave,
          icon: Icon(Icons.save_alt, color: fgColor),
          tooltip: 'Save file',
          constraints: const BoxConstraints(),
          padding: const EdgeInsets.all(4),
        ),
      ],
    );
  }
}
