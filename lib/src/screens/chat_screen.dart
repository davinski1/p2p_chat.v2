import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/contact_service.dart';
import '../state/providers.dart';
import '../widgets/message_bubble.dart';
import '../widgets/chat_input.dart';

class ChatScreen extends ConsumerStatefulWidget {
  final int conversationId;
  final String peerDisplayName;
  final String recipientPeerId;

  const ChatScreen({
    super.key,
    required this.conversationId,
    required this.peerDisplayName,
    required this.recipientPeerId,
  });

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    // Mark conversation as read
    final db = ref.read(databaseProvider);
    db.clearUnread(widget.conversationId);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _handleSend(String text) async {
    final messageService = ref.read(messageServiceProvider);
    await messageService.sendTextMessage(
      conversationId: widget.conversationId,
      recipientPeerId: widget.recipientPeerId,
      text: text,
    );

    // Scroll to bottom after sending
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
  }

  Future<void> _handleSendFile(String jsonContent, String fileName) async {
    final messageService = ref.read(messageServiceProvider);
    await messageService.sendFileMessage(
      conversationId: widget.conversationId,
      recipientPeerId: widget.recipientPeerId,
      jsonContent: jsonContent,
      fileName: fileName,
    );

    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
  }

  @override
  Widget build(BuildContext context) {
    final messagesAsync = ref.watch(messagesProvider(widget.conversationId));
    final onlinePeers = ref.watch(onlinePeersProvider);
    final isOnline = onlinePeers.contains(widget.recipientPeerId);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.peerDisplayName),
            Text(
              isOnline ? 'Online' : 'Offline',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: isOnline ? Colors.green : Colors.grey,
                  ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.info_outline),
            onPressed: () {
              showDialog(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Peer Info'),
                  content: SelectableText(widget.recipientPeerId),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              );
            },
          ),
          PopupMenuButton<String>(
            onSelected: (value) async {
              final db = ref.read(databaseProvider);
              final contactService = ref.read(contactServiceProvider);
              if (value == 'block') {
                final contact = await contactService.getContact(widget.recipientPeerId);
                final isCurrentlyBlocked = contact?.isBlocked ?? false;
                await contactService.setBlocked(widget.recipientPeerId, !isCurrentlyBlocked);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(isCurrentlyBlocked ? 'Contact unblocked' : 'Contact blocked')),
                  );
                }
              } else if (value == 'delete') {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Delete conversation?'),
                    content: const Text('This will delete all messages in this conversation.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                      TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
                    ],
                  ),
                );
                if (confirmed == true) {
                  await db.deleteConversation(widget.conversationId);
                  if (mounted) Navigator.pop(context);
                }
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'block', child: Text('Block / Unblock')),
              const PopupMenuItem(value: 'delete', child: Text('Delete conversation')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          // Messages
          Expanded(
            child: messagesAsync.when(
              data: (messages) {
                if (messages.isEmpty) {
                  return Center(
                    child: Text(
                      'Send a message to start the conversation',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: Theme.of(context).colorScheme.outline,
                          ),
                    ),
                  );
                }

                return ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 16),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final msg = messages[index];
                    return MessageBubble(
                      content: msg.content,
                      isOutgoing: msg.isOutgoing,
                      status: msg.status,
                      timestampMs: msg.timestampMs,
                      messageId: msg.id,
                      onLongPress: () {
                        showModalBottomSheet(
                          context: context,
                          builder: (ctx) => SafeArea(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ListTile(
                                  leading: const Icon(Icons.delete),
                                  title: const Text('Delete message'),
                                  onTap: () async {
                                    Navigator.pop(ctx);
                                    final db = ref.read(databaseProvider);
                                    await db.deleteMessage(msg.id);
                                  },
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                );
              },
              loading: () =>
                  const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error: $e')),
            ),
          ),

          // Input
          ChatInput(onSend: _handleSend, onSendFile: _handleSendFile),
        ],
      ),
    );
  }
}
