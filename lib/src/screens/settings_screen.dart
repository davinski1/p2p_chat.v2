import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../state/providers.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final peerId = ref.watch(peerIdProvider);
    final isRunning = ref.watch(nodeRunningProvider);
    final discoveredPeers = ref.watch(discoveredPeersProvider);
    final listenAddresses = ref.watch(listenAddressesProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          // Identity section
          _SectionHeader(title: 'Identity'),
          ListTile(
            leading: const Icon(Icons.fingerprint),
            title: const Text('Your Peer ID'),
            subtitle: Text(
              peerId ?? 'Not started',
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
            trailing: peerId != null
                ? IconButton(
                    icon: const Icon(Icons.copy),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: peerId));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Peer ID copied')),
                      );
                    },
                  )
                : null,
          ),
          ListTile(
            leading: const Icon(Icons.qr_code),
            title: const Text('Show QR Code'),
            subtitle: const Text('Share your Peer ID as QR code'),
            onTap: () {
              if (peerId == null) return;
              showDialog(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Your QR Code'),
                  content: SizedBox(
                    width: 250,
                    height: 250,
                    child: QrImageView(
                      data: 'p2pchat:$peerId',
                      version: QrVersions.auto,
                      size: 250,
                      backgroundColor: Colors.white,
                    ),
                  ),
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

          const Divider(),

          // Network section
          _SectionHeader(title: 'Network'),
          SwitchListTile(
            secondary: const Icon(Icons.wifi),
            title: const Text('Node Status'),
            subtitle: Text(isRunning ? 'Running' : 'Stopped'),
            value: isRunning,
            onChanged: (value) async {
              final nodeService = ref.read(nodeServiceProvider);
              if (value) {
                final id = await nodeService.startNode();
                ref.read(peerIdProvider.notifier).state = id;
                ref.read(nodeRunningProvider.notifier).state = true;
              } else {
                await nodeService.stopNode();
                ref.read(nodeRunningProvider.notifier).state = false;
                ref.read(listenAddressesProvider.notifier).clear();
              }
            },
          ),
          ListTile(
            leading: const Icon(Icons.people),
            title: const Text('Discovered Peers'),
            subtitle: Text('${discoveredPeers.length} peers nearby'),
          ),

          // Listen addresses
          if (listenAddresses.isNotEmpty) ...[
            _SectionHeader(title: 'Your Addresses'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text(
                'Share one of these with someone to connect directly:',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            ...listenAddresses
                .where((a) => !a.contains('/127.0.0.1/'))
                .map((addr) => ListTile(
                      leading: const Icon(Icons.lan, size: 20),
                      title: Text(
                        addr,
                        style: const TextStyle(
                            fontFamily: 'monospace', fontSize: 11),
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.copy, size: 18),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: addr));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Address copied')),
                          );
                        },
                      ),
                      dense: true,
                    )),
          ],

          const Divider(),

          // Security section
          _SectionHeader(title: 'Security'),
          ListTile(
            leading: const Icon(Icons.lock),
            title: const Text('Encryption'),
            subtitle: const Text('XChaCha20-Poly1305 + X25519'),
            trailing: const Icon(Icons.check_circle, color: Colors.green),
          ),
          ListTile(
            leading: const Icon(Icons.security),
            title: const Text('Transport Security'),
            subtitle: const Text('Noise protocol (XX handshake)'),
            trailing: const Icon(Icons.check_circle, color: Colors.green),
          ),

          const Divider(),

          // About section
          _SectionHeader(title: 'About'),
          const ListTile(
            leading: Icon(Icons.info),
            title: Text('P2P Chat'),
            subtitle: Text('v0.1.0 — Decentralized messaging'),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
      ),
    );
  }
}
