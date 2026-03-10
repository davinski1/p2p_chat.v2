import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';
import 'chat_screen.dart';
import 'qr_scan_screen.dart';

class ContactAddScreen extends ConsumerStatefulWidget {
  const ContactAddScreen({super.key});

  @override
  ConsumerState<ContactAddScreen> createState() => _ContactAddScreenState();
}

class _ContactAddScreenState extends ConsumerState<ContactAddScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final _peerIdController = TextEditingController();
  final _nameController = TextEditingController();
  final _addressController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _peerIdController.dispose();
    _nameController.dispose();
    _addressController.dispose();
    super.dispose();
  }

  Future<void> _addNearbyPeer(String peerId) async {
    final contactService = ref.read(contactServiceProvider);
    await contactService.addContact(peerId: peerId);

    final db = ref.read(databaseProvider);
    final conv = await db.getOrCreateConversation(peerId);

    if (mounted) {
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

  /// Extract PeerId from a multiaddr string (the /p2p/<PEER_ID> component)
  String? _extractPeerIdFromMultiaddr(String addr) {
    final parts = addr.split('/');
    for (int i = 0; i < parts.length - 1; i++) {
      if (parts[i] == 'p2p') {
        return parts[i + 1];
      }
    }
    return null;
  }

  Future<void> _addManually() async {
    var peerId = _peerIdController.text.trim();
    final address = _addressController.text.trim();

    // Auto-extract PeerId from address if PeerId field is empty
    if (peerId.isEmpty && address.isNotEmpty) {
      peerId = _extractPeerIdFromMultiaddr(address) ?? '';
    }

    if (peerId.isEmpty) return;

    // Dial the address if provided
    if (address.isNotEmpty) {
      final nodeService = ref.read(nodeServiceProvider);
      await nodeService.dialAddress(address);
    }

    final contactService = ref.read(contactServiceProvider);
    await contactService.addContact(
      peerId: peerId,
      displayName: _nameController.text.trim(),
    );

    // Create conversation and navigate to chat
    final db = ref.read(databaseProvider);
    final conv = await db.getOrCreateConversation(
      peerId,
      name: _nameController.text.trim().isNotEmpty
          ? _nameController.text.trim()
          : null,
    );

    if (mounted) {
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
    final discoveredPeers = ref.watch(discoveredPeersProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Add Contact'),
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(text: 'Manual', icon: Icon(Icons.edit)),
            Tab(text: 'Nearby', icon: Icon(Icons.wifi_tethering)),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          // Manual entry tab
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _peerIdController,
                  decoration: const InputDecoration(
                    labelText: 'Peer ID',
                    hintText: '12D3KooW...',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.fingerprint),
                  ),
                  style: const TextStyle(fontFamily: 'monospace'),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'Display Name (optional)',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.person),
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _addressController,
                  decoration: const InputDecoration(
                    labelText: 'Address (optional)',
                    hintText: '/ip4/IP/tcp/PORT/p2p/PEERID',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.lan),
                    helperText: 'Direct connection when mDNS is unavailable',
                  ),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: _addManually,
                  icon: const Icon(Icons.person_add),
                  label: const Text('Add Contact'),
                ),
                const SizedBox(height: 32),
                // QR Code scanning
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const QrScanScreen(),
                      ),
                    );
                  },
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('Scan QR Code'),
                ),
              ],
            ),
          ),

          // Nearby peers tab (mDNS discovered)
          discoveredPeers.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 16),
                      Text(
                        'Searching for nearby peers...',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Make sure both devices are on the same network',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  itemCount: discoveredPeers.length,
                  itemBuilder: (context, index) {
                    final peerId = discoveredPeers.elementAt(index);
                    return ListTile(
                      leading: const CircleAvatar(
                        child: Icon(Icons.person),
                      ),
                      title: Text(
                        peerId.length > 16
                            ? '${peerId.substring(0, 16)}...'
                            : peerId,
                      ),
                      subtitle: Text(
                        peerId,
                        style: const TextStyle(
                            fontFamily: 'monospace', fontSize: 10),
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: const Icon(Icons.add_circle_outline),
                      onTap: () => _addNearbyPeer(peerId),
                    );
                  },
                ),
        ],
      ),
    );
  }
}
