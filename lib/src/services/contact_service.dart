import 'package:drift/drift.dart';

import '../database/app_database.dart';

/// Manages contacts and peer discovery
class ContactService {
  final AppDatabase _db;

  ContactService(this._db);

  Future<List<Contact>> getAllContacts() => _db.getAllContacts();

  Future<Contact?> getContact(String peerId) => _db.getContact(peerId);

  /// Add a new contact by peer ID
  Future<void> addContact({
    required String peerId,
    String displayName = '',
  }) async {
    await _db.upsertContact(ContactsCompanion(
      peerId: Value(peerId),
      displayName: Value(displayName.isEmpty ? peerId.substring(0, 8) : displayName),
    ));
  }

  /// Block/unblock a contact
  Future<void> setBlocked(String peerId, bool blocked) async {
    await ((_db.update(_db.contacts))
          ..where((c) => c.peerId.equals(peerId)))
        .write(ContactsCompanion(isBlocked: Value(blocked)));
  }

  /// Update display name
  Future<void> updateDisplayName(String peerId, String name) async {
    await ((_db.update(_db.contacts))
          ..where((c) => c.peerId.equals(peerId)))
        .write(ContactsCompanion(displayName: Value(name)));
  }

  /// Delete a contact
  Future<void> deleteContact(String peerId) async {
    await (_db.delete(_db.contacts)
          ..where((c) => c.peerId.equals(peerId)))
        .go();
  }
}
