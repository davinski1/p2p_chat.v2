import 'package:drift/drift.dart';

/// Contacts table — known peers
class Contacts extends Table {
  TextColumn get peerId => text()(); // libp2p PeerId
  TextColumn get displayName => text().withDefault(const Constant(''))();
  TextColumn get x25519PublicKey => text().nullable()(); // hex-encoded
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get lastSeen => dateTime().nullable()();
  BoolColumn get isBlocked => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {peerId};
}

/// Conversations table — one per peer
class Conversations extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get peerIds =>
      text()(); // comma-separated for group (single for 1:1)
  TextColumn get title => text().withDefault(const Constant(''))();
  TextColumn get lastMessagePreview => text().withDefault(const Constant(''))();
  DateTimeColumn get lastMessageAt => dateTime().nullable()();
  IntColumn get unreadCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Messages table — all chat messages
class Messages extends Table {
  TextColumn get id => text()(); // UUID
  IntColumn get conversationId =>
      integer().references(Conversations, #id)();
  TextColumn get senderPeerId => text()();
  TextColumn get content => text()();
  IntColumn get timestampMs => integer()(); // Unix millis
  TextColumn get status => text().withDefault(const Constant('sending'))();
  // sending, sent, delivered, read, failed
  BoolColumn get isOutgoing => boolean()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}
