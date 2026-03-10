import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Mirrors Rust NodeEvent enum
sealed class NodeEvent {}

class NodeStartedEvent extends NodeEvent {
  final String peerId;
  NodeStartedEvent(this.peerId);
}

class PeerDiscoveredEvent extends NodeEvent {
  final String peerId;
  PeerDiscoveredEvent(this.peerId);
}

class PeerLostEvent extends NodeEvent {
  final String peerId;
  PeerLostEvent(this.peerId);
}

class MessageReceivedEvent extends NodeEvent {
  final String id;
  final String senderPeerId;
  final String plaintext;
  final int timestampMs;
  MessageReceivedEvent({
    required this.id,
    required this.senderPeerId,
    required this.plaintext,
    required this.timestampMs,
  });
}

class KeyExchangeCompletedEvent extends NodeEvent {
  final String peerId;
  KeyExchangeCompletedEvent(this.peerId);
}

class DeliveryReceiptEvent extends NodeEvent {
  final String messageId;
  final String status;
  DeliveryReceiptEvent({required this.messageId, required this.status});
}

class NewListenAddrEvent extends NodeEvent {
  final String address;
  NewListenAddrEvent(this.address);
}

class NodeErrorEvent extends NodeEvent {
  final String description;
  NodeErrorEvent(this.description);
}

// FFI typedefs
typedef _FfiStartNodeC = Pointer<Utf8> Function(Pointer<Utf8> configJson);
typedef _FfiStartNodeDart = Pointer<Utf8> Function(Pointer<Utf8> configJson);

typedef _FfiPollEventC = Pointer<Utf8> Function();
typedef _FfiPollEventDart = Pointer<Utf8> Function();

typedef _FfiSendMessageC = Pointer<Utf8> Function(Pointer<Utf8> msgJson);
typedef _FfiSendMessageDart = Pointer<Utf8> Function(Pointer<Utf8> msgJson);

typedef _FfiGetPeerIdC = Pointer<Utf8> Function();
typedef _FfiGetPeerIdDart = Pointer<Utf8> Function();

typedef _FfiStopNodeC = Pointer<Utf8> Function();
typedef _FfiStopNodeDart = Pointer<Utf8> Function();

typedef _FfiDialAddressC = Pointer<Utf8> Function(Pointer<Utf8> addrJson);
typedef _FfiDialAddressDart = Pointer<Utf8> Function(Pointer<Utf8> addrJson);

typedef _FfiFreeStringC = Void Function(Pointer<Utf8> ptr);
typedef _FfiFreeStringDart = void Function(Pointer<Utf8> ptr);

/// Service wrapping the Rust FFI calls for the libp2p node.
class NodeService {
  String? _peerId;
  final _eventController = StreamController<NodeEvent>.broadcast();
  Timer? _pollTimer;
  bool _running = false;

  // FFI bindings
  late final DynamicLibrary _lib;
  late final _FfiStartNodeDart _ffiStartNode;
  late final _FfiPollEventDart _ffiPollEvent;
  late final _FfiSendMessageDart _ffiSendMessage;
  late final _FfiGetPeerIdDart _ffiGetPeerId;
  late final _FfiStopNodeDart _ffiStopNode;
  late final _FfiDialAddressDart _ffiDialAddress;
  late final _FfiFreeStringDart _ffiFreeString;
  bool _ffiLoaded = false;

  String? get peerId => _peerId;
  Stream<NodeEvent> get events => _eventController.stream;
  bool get isRunning => _running;

  /// Try to load the Rust shared library
  bool _loadFfi() {
    if (_ffiLoaded) return true;

    try {
      // Look for the shared library in common locations
      String libPath;
      if (Platform.isMacOS) {
        // On macOS, check the app bundle and common dev paths
        final exeDir = File(Platform.resolvedExecutable).parent.path;
        final candidates = [
          '$exeDir/../Frameworks/libp2p_chat_backend.dylib',
          '$exeDir/libp2p_chat_backend.dylib',
          'rust/target/release/libp2p_chat_backend.dylib',
          'rust/target/debug/libp2p_chat_backend.dylib',
        ];
        libPath = candidates.firstWhere(
          (p) => File(p).existsSync(),
          orElse: () => 'libp2p_chat_backend.dylib',
        );
      } else if (Platform.isLinux) {
        final exeDir = File(Platform.resolvedExecutable).parent.path;
        final candidates = [
          '$exeDir/lib/libp2p_chat_backend.so',
          '$exeDir/libp2p_chat_backend.so',
          'rust/target/release/libp2p_chat_backend.so',
          'rust/target/debug/libp2p_chat_backend.so',
        ];
        libPath = candidates.firstWhere(
          (p) => File(p).existsSync(),
          orElse: () => 'libp2p_chat_backend.so',
        );
      } else {
        libPath = 'libp2p_chat_backend.so';
      }

      _lib = DynamicLibrary.open(libPath);

      _ffiStartNode = _lib
          .lookupFunction<_FfiStartNodeC, _FfiStartNodeDart>('ffi_start_node');
      _ffiPollEvent = _lib
          .lookupFunction<_FfiPollEventC, _FfiPollEventDart>('ffi_poll_event');
      _ffiSendMessage = _lib
          .lookupFunction<_FfiSendMessageC, _FfiSendMessageDart>('ffi_send_message');
      _ffiGetPeerId = _lib
          .lookupFunction<_FfiGetPeerIdC, _FfiGetPeerIdDart>('ffi_get_peer_id');
      _ffiStopNode = _lib
          .lookupFunction<_FfiStopNodeC, _FfiStopNodeDart>('ffi_stop_node');
      _ffiDialAddress = _lib
          .lookupFunction<_FfiDialAddressC, _FfiDialAddressDart>('ffi_dial_address');
      _ffiFreeString = _lib
          .lookupFunction<_FfiFreeStringC, _FfiFreeStringDart>('ffi_free_string');

      _ffiLoaded = true;
      return true;
    } catch (e) {
      print('Warning: Could not load Rust FFI library: $e');
      print('Running in stub mode (no real networking)');
      return false;
    }
  }

  /// Call an FFI function that returns a JSON string, auto-freeing the native memory
  String _callFfi(Pointer<Utf8> Function() fn) {
    final ptr = fn();
    final result = ptr.toDartString();
    _ffiFreeString(ptr);
    return result;
  }

  /// Parse a JSON FFI result. Throws on error.
  dynamic _parseResult(String json) {
    final decoded = jsonDecode(json);
    if (decoded is Map && decoded.containsKey('error')) {
      throw Exception(decoded['error']);
    }
    if (decoded is Map && decoded.containsKey('ok')) {
      return decoded['ok'];
    }
    return decoded;
  }

  /// Parse a polled event JSON into a NodeEvent
  NodeEvent? _parseEvent(String json) {
    if (json == 'null') return null;

    final map = jsonDecode(json);
    if (map is! Map<String, dynamic>) return null;

    final type_ = map['type'] as String?;
    switch (type_) {
      case 'NodeStarted':
        return NodeStartedEvent(map['peer_id'] as String);
      case 'NewListenAddr':
        return NewListenAddrEvent(map['address'] as String);
      case 'PeerDiscovered':
        return PeerDiscoveredEvent(map['peer_id'] as String);
      case 'PeerLost':
        return PeerLostEvent(map['peer_id'] as String);
      case 'MessageReceived':
        final msg = map['message'] as Map<String, dynamic>;
        return MessageReceivedEvent(
          id: msg['id'] as String,
          senderPeerId: msg['sender_peer_id'] as String,
          plaintext: msg['plaintext'] as String,
          timestampMs: msg['timestamp_ms'] as int,
        );
      case 'KeyExchangeCompleted':
        return KeyExchangeCompletedEvent(map['peer_id'] as String);
      case 'DeliveryReceiptReceived':
        final receipt = map['receipt'] as Map<String, dynamic>;
        return DeliveryReceiptEvent(
          messageId: receipt['message_id'] as String,
          status: receipt['status'] as String,
        );
      case 'Error':
        return NodeErrorEvent(map['description'] as String);
      default:
        return null;
    }
  }

  /// Start the libp2p node with the given configuration
  Future<String> startNode({
    int listenPort = 0,
    bool enableMdns = true,
    bool enableDht = true,
    List<String> relayAddresses = const [],
    String keypairPath = '',
  }) async {
    if (_loadFfi()) {
      // Real FFI path
      final configJson = jsonEncode({
        'listen_port': listenPort,
        'enable_mdns': enableMdns,
        'enable_dht': enableDht,
        'relay_addresses': relayAddresses,
        'keypair_path': keypairPath,
      });

      final configPtr = configJson.toNativeUtf8();
      try {
        final resultJson = _callFfi(() => _ffiStartNode(configPtr));
        final peerId = _parseResult(resultJson) as String;
        _peerId = peerId;
        _running = true;
        _startEventPolling();
        _eventController.add(NodeStartedEvent(_peerId!));
        return _peerId!;
      } finally {
        calloc.free(configPtr);
      }
    } else {
      // Stub fallback
      _peerId = '12D3KooW${DateTime.now().millisecondsSinceEpoch}';
      _running = true;
      _startEventPolling();
      _eventController.add(NodeStartedEvent(_peerId!));
      return _peerId!;
    }
  }

  void _startEventPolling() {
    _pollTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!_running || !_ffiLoaded) return;

      try {
        final json = _callFfi(() => _ffiPollEvent());
        final event = _parseEvent(json);
        if (event != null) {
          _eventController.add(event);
        }
      } catch (e) {
        // Silently ignore poll errors (channel closed, etc.)
      }
    });
  }

  /// Send a message to a peer
  Future<void> sendMessage({
    required String id,
    required String recipientPeerId,
    required String plaintext,
  }) async {
    if (_ffiLoaded) {
      final msgJson = jsonEncode({
        'id': id,
        'recipient_peer_id': recipientPeerId,
        'plaintext': plaintext,
      });

      final msgPtr = msgJson.toNativeUtf8();
      try {
        final resultJson = _callFfi(() => _ffiSendMessage(msgPtr));
        _parseResult(resultJson); // throws on error
      } finally {
        calloc.free(msgPtr);
      }
    }
    // Stub mode: no-op (message stored locally by MessageService)
  }

  /// Dial a multiaddr directly (manual peer connection)
  Future<void> dialAddress(String multiaddr) async {
    if (_ffiLoaded) {
      final addrJson = jsonEncode({'address': multiaddr});
      final addrPtr = addrJson.toNativeUtf8();
      try {
        final resultJson = _callFfi(() => _ffiDialAddress(addrPtr));
        _parseResult(resultJson);
      } finally {
        calloc.free(addrPtr);
      }
    }
  }

  /// Get our peer ID
  String? getPeerId() => _peerId;

  /// Stop the node
  Future<void> stopNode() async {
    _running = false;
    _pollTimer?.cancel();

    if (_ffiLoaded) {
      try {
        final resultJson = _callFfi(() => _ffiStopNode());
        _parseResult(resultJson);
      } catch (_) {}
    }
  }

  void dispose() {
    _pollTimer?.cancel();
    _eventController.close();
  }
}
