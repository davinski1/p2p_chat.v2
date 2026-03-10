import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../database/app_database.dart';
import 'node_service.dart';

/// Handles sending/receiving messages and persisting to database
class MessageService {
  final AppDatabase _db;
  final NodeService _nodeService;
  final _uuid = const Uuid();
  StreamSubscription? _eventSub;

  MessageService(this._db, this._nodeService) {
    _listenForMessages();
  }

  void _listenForMessages() {
    _eventSub = _nodeService.events.listen((event) {
      if (event is MessageReceivedEvent) {
        _handleIncomingMessage(event);
      } else if (event is DeliveryReceiptEvent) {
        _handleDeliveryReceipt(event);
      }
    });
  }

  Future<void> _handleIncomingMessage(MessageReceivedEvent event) async {
    // Skip messages from blocked peers
    final blockedIds = await _db.getBlockedPeerIds();
    if (blockedIds.contains(event.senderPeerId)) return;

    // Get or create conversation
    final conversation =
        await _db.getOrCreateConversation(event.senderPeerId);

    // Store message
    await _db.insertMessage(MessagesCompanion.insert(
      id: event.id,
      conversationId: conversation.id,
      senderPeerId: event.senderPeerId,
      content: event.plaintext,
      timestampMs: event.timestampMs,
      isOutgoing: false,
      status: const Value('delivered'),
    ));

    // Update conversation preview
    final preview = _messagePreview(event.plaintext);
    await _db.updateConversationPreview(
      conversation.id,
      preview,
      DateTime.fromMillisecondsSinceEpoch(event.timestampMs),
    );

    await _db.incrementUnread(conversation.id);
  }

  Future<void> _handleDeliveryReceipt(DeliveryReceiptEvent event) async {
    await _db.updateMessageStatus(event.messageId, event.status);
  }

  /// Send a text message to a peer
  Future<Message> sendTextMessage({
    required int conversationId,
    required String recipientPeerId,
    required String text,
  }) async {
    final messageId = _uuid.v4();
    final now = DateTime.now();
    final timestampMs = now.millisecondsSinceEpoch;

    // Store locally first
    await _db.insertMessage(MessagesCompanion.insert(
      id: messageId,
      conversationId: conversationId,
      senderPeerId: _nodeService.peerId ?? '',
      content: text,
      timestampMs: timestampMs,
      isOutgoing: true,
      status: const Value('sending'),
    ));

    // Update conversation preview
    await _db.updateConversationPreview(conversationId, _messagePreview(text), now);

    // Send via network
    try {
      await _nodeService.sendMessage(
        id: messageId,
        recipientPeerId: recipientPeerId,
        plaintext: text,
      );
      await _db.updateMessageStatus(messageId, 'sent');
    } catch (e) {
      await _db.updateMessageStatus(messageId, 'failed');
    }

    // Return the stored message
    final messages = await _db.getMessages(conversationId, limit: 1);
    return messages.first;
  }

  /// Send a file message to a peer
  Future<Message> sendFileMessage({
    required int conversationId,
    required String recipientPeerId,
    required String jsonContent,
    required String fileName,
  }) async {
    final messageId = _uuid.v4();
    final now = DateTime.now();
    final timestampMs = now.millisecondsSinceEpoch;

    // Store locally first
    await _db.insertMessage(MessagesCompanion.insert(
      id: messageId,
      conversationId: conversationId,
      senderPeerId: _nodeService.peerId ?? '',
      content: jsonContent,
      timestampMs: timestampMs,
      isOutgoing: true,
      status: const Value('sending'),
    ));

    // Update conversation preview
    await _db.updateConversationPreview(
      conversationId,
      'Sent a file: $fileName',
      now,
    );

    // Send via network (file JSON goes through the same encrypted channel)
    try {
      await _nodeService.sendMessage(
        id: messageId,
        recipientPeerId: recipientPeerId,
        plaintext: jsonContent,
      );
      await _db.updateMessageStatus(messageId, 'sent');
    } catch (e) {
      await _db.updateMessageStatus(messageId, 'failed');
    }

    final messages = await _db.getMessages(conversationId, limit: 1);
    return messages.first;
  }

  /// Generate a preview string for conversation list
  static String _messagePreview(String content) {
    try {
      final decoded = jsonDecode(content);
      if (decoded is Map && decoded['type'] == 'file') {
        return 'File: ${decoded['name'] ?? 'unknown'}';
      }
    } catch (_) {
      // Not JSON — plain text message
    }
    return content.length > 100 ? '${content.substring(0, 100)}...' : content;
  }

  /// Get messages for a conversation
  Future<List<Message>> getMessages(int conversationId,
      {int limit = 50, int offset = 0}) {
    return _db.getMessages(conversationId, limit: limit, offset: offset);
  }

  /// Watch messages for a conversation (reactive)
  Stream<List<Message>> watchMessages(int conversationId) {
    return _db.watchMessages(conversationId);
  }

  void dispose() {
    _eventSub?.cancel();
  }
}
