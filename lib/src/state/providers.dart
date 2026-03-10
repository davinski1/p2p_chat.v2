import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/app_database.dart';
import '../services/contact_service.dart';
import '../services/message_service.dart';
import '../services/node_service.dart';

/// Database singleton
final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(() => db.close());
  return db;
});

/// Node service singleton
final nodeServiceProvider = Provider<NodeService>((ref) {
  final service = NodeService();
  ref.onDispose(() => service.dispose());
  return service;
});

/// Message service
final messageServiceProvider = Provider<MessageService>((ref) {
  final db = ref.watch(databaseProvider);
  final node = ref.watch(nodeServiceProvider);
  final service = MessageService(db, node);
  ref.onDispose(() => service.dispose());
  return service;
});

/// Contact service
final contactServiceProvider = Provider<ContactService>((ref) {
  final db = ref.watch(databaseProvider);
  return ContactService(db);
});

/// Current peer ID
final peerIdProvider = StateProvider<String?>((ref) => null);

/// Node running state
final nodeRunningProvider = StateProvider<bool>((ref) => false);

/// Discovered peers (all peers ever seen in this session via mDNS)
final discoveredPeersProvider = StateNotifierProvider<DiscoveredPeersNotifier, Set<String>>(
  (ref) => DiscoveredPeersNotifier(),
);

class DiscoveredPeersNotifier extends StateNotifier<Set<String>> {
  DiscoveredPeersNotifier() : super({});

  void addPeer(String peerId) {
    state = {...state, peerId};
  }

  void removePeer(String peerId) {
    state = state.where((p) => p != peerId).toSet();
  }
}

/// Online peers — currently connected/discovered peers (subset of discovered)
final onlinePeersProvider = StateNotifierProvider<OnlinePeersNotifier, Set<String>>(
  (ref) => OnlinePeersNotifier(),
);

class OnlinePeersNotifier extends StateNotifier<Set<String>> {
  OnlinePeersNotifier() : super({});

  void addPeer(String peerId) {
    state = {...state, peerId};
  }

  void removePeer(String peerId) {
    state = state.where((p) => p != peerId).toSet();
  }
}

/// Listen addresses of the local node
final listenAddressesProvider = StateNotifierProvider<ListenAddressesNotifier, List<String>>(
  (ref) => ListenAddressesNotifier(),
);

class ListenAddressesNotifier extends StateNotifier<List<String>> {
  ListenAddressesNotifier() : super([]);

  void addAddress(String address) {
    if (!state.contains(address)) {
      state = [...state, address];
    }
  }

  void clear() {
    state = [];
  }
}

/// Conversations list (reactive stream)
final conversationsProvider = StreamProvider<List<dynamic>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchAllConversations();
});

/// Messages for a conversation (stream)
final messagesProvider = StreamProvider.family<List<dynamic>, int>((ref, conversationId) {
  final db = ref.watch(databaseProvider);
  return db.watchMessages(conversationId);
});
