import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

import '../models/schema.dart';

part 'app_database.g.dart';

@DriftDatabase(tables: [Contacts, Conversations, Messages])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  AppDatabase.forTesting(super.e);

  @override
  int get schemaVersion => 1;

  // === Contact queries ===

  Future<List<Contact>> getAllContacts() => select(contacts).get();

  Future<Contact?> getContact(String peerId) =>
      (select(contacts)..where((c) => c.peerId.equals(peerId)))
          .getSingleOrNull();

  Future<int> upsertContact(ContactsCompanion contact) =>
      into(contacts).insertOnConflictUpdate(contact);

  Future<void> updateLastSeen(String peerId, DateTime time) =>
      (update(contacts)..where((c) => c.peerId.equals(peerId)))
          .write(ContactsCompanion(lastSeen: Value(time)));

  // === Conversation queries ===

  Future<List<Conversation>> getAllConversations() =>
      (select(conversations)
            ..orderBy([(c) => OrderingTerm.desc(c.lastMessageAt)]))
          .get();

  Stream<List<Conversation>> watchAllConversations() =>
      (select(conversations)
            ..orderBy([(c) => OrderingTerm.desc(c.lastMessageAt)]))
          .watch();

  Future<Conversation?> getConversationByPeerId(String peerId) =>
      (select(conversations)..where((c) => c.peerIds.equals(peerId)))
          .getSingleOrNull();

  Future<int> insertConversation(ConversationsCompanion conv) =>
      into(conversations).insert(conv);

  Future<void> updateConversationPreview(
    int convId,
    String preview,
    DateTime time,
  ) =>
      (update(conversations)..where((c) => c.id.equals(convId))).write(
        ConversationsCompanion(
          lastMessagePreview: Value(preview),
          lastMessageAt: Value(time),
        ),
      );

  Future<void> incrementUnread(int convId) async {
    await customStatement(
      'UPDATE conversations SET unread_count = unread_count + 1 WHERE id = ?',
      [convId],
    );
  }

  Future<void> clearUnread(int convId) =>
      (update(conversations)..where((c) => c.id.equals(convId)))
          .write(const ConversationsCompanion(unreadCount: Value(0)));

  // === Message queries ===

  Future<List<Message>> getMessages(int conversationId, {int limit = 50, int offset = 0}) =>
      (select(messages)
            ..where((m) => m.conversationId.equals(conversationId))
            ..orderBy([(m) => OrderingTerm.desc(m.timestampMs)])
            ..limit(limit, offset: offset))
          .get();

  Stream<List<Message>> watchMessages(int conversationId) =>
      (select(messages)
            ..where((m) => m.conversationId.equals(conversationId))
            ..orderBy([(m) => OrderingTerm.asc(m.timestampMs)]))
          .watch();

  Future<int> insertMessage(MessagesCompanion msg) =>
      into(messages).insert(msg);

  Future<void> updateMessageStatus(String messageId, String status) =>
      (update(messages)..where((m) => m.id.equals(messageId)))
          .write(MessagesCompanion(status: Value(status)));

  Future<void> deleteMessage(String id) =>
      (delete(messages)..where((m) => m.id.equals(id))).go();

  Future<void> deleteConversation(int id) async {
    await (delete(messages)..where((m) => m.conversationId.equals(id))).go();
    await (delete(conversations)..where((c) => c.id.equals(id))).go();
  }

  Future<Set<String>> getBlockedPeerIds() async {
    final blocked = await (select(contacts)
          ..where((c) => c.isBlocked.equals(true)))
        .get();
    return blocked.map((c) => c.peerId).toSet();
  }

  /// Get or create a conversation for a peer
  Future<Conversation> getOrCreateConversation(String peerId, {String? name}) async {
    final existing = await getConversationByPeerId(peerId);
    if (existing != null) return existing;

    final id = await insertConversation(ConversationsCompanion.insert(
      peerIds: peerId,
      title: Value(name ?? peerId.substring(0, 8)),
    ));

    return (select(conversations)..where((c) => c.id.equals(id))).getSingle();
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'p2p_chat.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}
