import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// A till (checkout point) of the store. Every device of the shop picks the
/// till it works as; sales and the cash book record that till.
///
/// A till can be protected by a PIN that is asked for when a device starts
/// using it. Only a salted hash of the PIN is stored.
@immutable
class Till {
  const Till({
    required this.id,
    required this.name,
    this.pinSalt = '',
    this.pinHash = '',
  });

  /// A new till; [pin] null means no PIN is required.
  factory Till.create(String name, {String? pin}) {
    final String id = _randomToken(8);
    if (pin == null) return Till(id: id, name: name.trim());
    final String salt = _randomToken(16);
    return Till(
      id: id,
      name: name.trim(),
      pinSalt: salt,
      pinHash: hashPin(pin, salt),
    );
  }

  final String id;
  final String name;
  final String pinSalt;
  final String pinHash;

  bool get requiresPin => pinHash.isNotEmpty;

  /// PINs are 4 to 8 digits.
  static String? validatePin(String pin) {
    if (!RegExp(r'^\d{4,8}$').hasMatch(pin)) {
      return 'Use 4 to 8 digits.';
    }
    return null;
  }

  bool checkPin(String pin) =>
      !requiresPin || hashPin(pin.trim(), pinSalt) == pinHash;

  Till renamed(String newName) =>
      Till(id: id, name: newName.trim(), pinSalt: pinSalt, pinHash: pinHash);

  /// A copy with a new PIN, or no PIN when [pin] is null.
  Till withPin(String? pin) {
    if (pin == null) return Till(id: id, name: name);
    final String salt = _randomToken(16);
    return Till(id: id, name: name, pinSalt: salt, pinHash: hashPin(pin, salt));
  }

  /// Salted, stretched SHA-256 of the PIN.
  @visibleForTesting
  static String hashPin(String pin, String salt) {
    List<int> digest = utf8.encode('$salt:$pin');
    for (int i = 0; i < 2000; i++) {
      digest = sha256.convert([...digest, ...utf8.encode(salt)]).bytes;
    }
    return base64Url.encode(digest);
  }

  static String _randomToken(int length) {
    final Random rng = Random.secure();
    const String chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(length, (_) => chars[rng.nextInt(chars.length)]).join();
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (requiresPin) 'pinSalt': pinSalt,
    if (requiresPin) 'pinHash': pinHash,
  };

  static Till? fromJson(dynamic json) {
    if (json is! Map) return null;
    final String id = json['id']?.toString() ?? '';
    final String name = json['name']?.toString() ?? '';
    if (id.isEmpty || name.isEmpty) return null;
    return Till(
      id: id,
      name: name,
      pinSalt: json['pinSalt']?.toString() ?? '',
      pinHash: json['pinHash']?.toString() ?? '',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Till &&
      other.id == id &&
      other.name == name &&
      other.pinHash == pinHash;

  @override
  int get hashCode => Object.hash(id, name, pinHash);
}
