import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/node_service.dart';
import '../state/providers.dart';
import 'chat_screen.dart';
import 'contact_add_screen.dart';
import 'settings_screen.dart';

class ConversationListScreen extends ConsumerStatefulWidget {
  const ConversationListScreen({super.key});

  @override
  ConsumerState<ConversationListScreen> createState() =>
      _ConversationListScreenState();
}

class _ConversationListScreenState
    extends ConsumerState<ConversationListScreen> {
  @override
  void initState() {
    super.initState();
    _initializeNode();
  }

  Future<void> _initializeNode() async {
    final nodeService = ref.read(nodeServiceProvider);
    try {
      final peerId = await nodeService.startNode();
      ref.read(peerIdProvider.notifier).state = peerId;
      ref.read(nodeRunningProvider.notifier).state = true;

      // Force-initialize MessageService so incoming messages are captured immediately
      ref.read(messageServiceProvider);

      // Listen for peer discovery and status events
      nodeService.events.listen((event) {
        if (event is NewListenAddrEvent) {
          ref.read(listenAddressesProvider.notifier).addAddress(event.address);
        } else if (event is PeerDiscoveredEvent) {
          ref.read(discoveredPeersProvider.notifier).addPeer(event.peerId);
          ref.read(onlinePeersProvider.notifier).addPeer(event.peerId);
          // Update lastSeen in database
          final db = ref.read(databaseProvider);
          db.updateLastSeen(event.peerId, DateTime.now());
        } else if (event is PeerLostEvent) {
          ref.read(onlinePeersProvider.notifier).removePeer(event.peerId);
          // Update lastSeen on disconnect
          final db = ref.read(databaseProvider);
          db.updateLastSeen(event.peerId, DateTime.now());
        }
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to start node: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final peerId = ref.watch(peerIdProvider);
    final conversations = ref.watch(conversationsProvider);
    final isRunning = ref.watch(nodeRunningProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('P2P Chat'),
        actions: [
          // Status indicator
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Icon(
              Icons.circle,
              size: 12,
              color: isRunning ? Colors.green : Colors.grey,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          // Peer ID banner
          if (peerId != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: Row(
                children: [
                  Icon(Icons.fingerprint,
                      size: 16,
                      color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      peerId,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontFamily: 'monospace',
                          ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.copy, size: 16),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: peerId));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Peer ID copied')),
                      );
                    },
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
            ),

          // Conversation list
          Expanded(
            child: conversations.when(
              data: (convs) {
                if (convs.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.chat_bubble_outline,
                            size: 64,
                            color: Theme.of(context).colorScheme.outline),
                        const SizedBox(height: 16),
                        Text(
                          'No conversations yet',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Add a contact to start chatting',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  );
                }

                return ListView.builder(
                  itemCount: convs.length,
                  itemBuilder: (context, index) {
                    final conv = convs[index];
                    return _ConversationTile(conversation: conv);
                  },
                );
              },
              loading: () =>
                  const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error: $e')),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const ContactAddScreen()),
        ),
        child: const Icon(Icons.person_add),
      ),
    );
  }
}

class _ConversationTile extends ConsumerWidget {
  final dynamic conversation;

  const _ConversationTile({required this.conversation});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // In production, `conversation` is a Drift Conversation object
    final title = conversation.title ?? 'Unknown';
    final preview = conversation.lastMessagePreview ?? '';
    final unread = conversation.unreadCount ?? 0;
    final peerIds = conversation.peerIds as String;
    final onlinePeers = ref.watch(onlinePeersProvider);
    final isOnline = onlinePeers.contains(peerIds);

    return ListTile(
      leading: Stack(
        children: [
          CircleAvatar(
            backgroundColor: Theme.of(context).colorScheme.primaryContainer,
            child: Text(
              title.isNotEmpty ? title[0].toUpperCase() : '?',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              ),
            ),
          ),
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isOnline ? Colors.green : Colors.grey.shade400,
                border: Border.all(
                  color: Theme.of(context).colorScheme.surface,
                  width: 2,
                ),
              ),
            ),
          ),
        ],
      ),
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: unread > 0
            ? const TextStyle(fontWeight: FontWeight.bold)
            : null,
      ),
      subtitle: Text(
        preview,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: unread > 0
          ? Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                shape: BoxShape.circle,
              ),
              child: Text(
                '$unread',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onPrimary,
                  fontSize: 12,
                ),
              ),
            )
          : null,
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            conversationId: conversation.id,
            peerDisplayName: title,
            recipientPeerId: conversation.peerIds,
          ),
        ),
      ),
      onLongPress: () {
        showModalBottomSheet(
          context: context,
          builder: (ctx) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.block),
                  title: const Text('Block contact'),
                  onTap: () async {
                    Navigator.pop(ctx);
                    final contactService = ref.read(contactServiceProvider);
                    await contactService.setBlocked(peerIds, true);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Contact blocked')),
                      );
                    }
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.delete),
                  title: const Text('Delete conversation'),
                  onTap: () async {
                    Navigator.pop(ctx);
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (dlg) => AlertDialog(
                        title: const Text('Delete conversation?'),
                        content: const Text('This will delete all messages in this conversation.'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(dlg, false), child: const Text('Cancel')),
                          TextButton(onPressed: () => Navigator.pop(dlg, true), child: const Text('Delete')),
                        ],
                      ),
                    );
                    if (confirmed == true) {
                      final db = ref.read(databaseProvider);
                      await db.deleteConversation(conversation.id);
                    }
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
