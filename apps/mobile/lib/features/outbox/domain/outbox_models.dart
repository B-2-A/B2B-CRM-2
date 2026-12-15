import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

enum OutboxKind { contact, activity, task }

/// `pending` items are retried automatically; `failed` ones were rejected by
/// the server (a retry would give the same answer) and wait for the user.
enum OutboxStatus { pending, failed }

/// A create request that could not be delivered. [id] doubles as the
/// `Idempotency-Key`, so a retry after a lost response cannot create a second
/// record. The body is the exact JSON of the first attempt: the server
/// compares it with the original and refuses a key reused with other content.
@immutable
class OutboxItem {
  const OutboxItem({
    required this.id,
    required this.sessionKey,
    required this.kind,
    required this.path,
    required this.body,
    required this.createdAt,
    this.customerId,
    this.status = OutboxStatus.pending,
    this.attempts = 0,
    this.nextAttemptAt,
    this.lastError,
  });

  final String id;

  /// `tenant/user` that created it. Only that session sees or sends it.
  final String sessionKey;
  final OutboxKind kind;
  final String? customerId;
  final String path;
  final Map<String, Object?> body;
  final DateTime createdAt;
  final OutboxStatus status;
  final int attempts;
  final DateTime? nextAttemptAt;

  /// Name of a `CustomersFailure`; never server text (it may contain PII).
  final String? lastError;

  /// Short text for the list: contact name, activity summary or task title.
  String get title {
    final v = switch (kind) {
      OutboxKind.contact => body['full_name'],
      OutboxKind.activity => body['summary'],
      OutboxKind.task => body['title'],
    };
    return v is String ? v : '';
  }

  OutboxItem copyWith({
    OutboxStatus? status,
    int? attempts,
    DateTime? nextAttemptAt,
    bool clearNext = false,
    String? lastError,
    bool clearError = false,
  }) =>
      OutboxItem(
        id: id,
        sessionKey: sessionKey,
        kind: kind,
        customerId: customerId,
        path: path,
        body: body,
        createdAt: createdAt,
        status: status ?? this.status,
        attempts: attempts ?? this.attempts,
        nextAttemptAt: clearNext ? null : (nextAttemptAt ?? this.nextAttemptAt),
        lastError: clearError ? null : (lastError ?? this.lastError),
      );

  Map<String, Object?> toRow() => {
        'id': id,
        'session_key': sessionKey,
        'kind': kind.name,
        'customer_id': customerId,
        'path': path,
        'body': jsonEncode(body),
        'status': status.name,
        'attempts': attempts,
        'next_attempt_at': nextAttemptAt?.millisecondsSinceEpoch,
        'last_error': lastError,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static OutboxItem? fromRow(Map<String, Object?> r) {
    try {
      final body = jsonDecode(r['body']! as String);
      if (body is! Map<String, dynamic>) return null;
      final next = r['next_attempt_at'] as int?;
      return OutboxItem(
        id: r['id']! as String,
        sessionKey: r['session_key']! as String,
        kind: OutboxKind.values.byName(r['kind']! as String),
        customerId: r['customer_id'] as String?,
        path: r['path']! as String,
        body: body,
        status: OutboxStatus.values.byName(r['status']! as String),
        attempts: r['attempts']! as int,
        nextAttemptAt: next == null ? null : DateTime.fromMillisecondsSinceEpoch(next, isUtc: true),
        lastError: r['last_error'] as String?,
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at']! as int, isUtc: true),
      );
    } catch (_) {
      return null; // an unreadable row is skipped, never crashes the app
    }
  }
}

/// API path for a queued create.
String outboxPath(OutboxKind kind, String? customerId) {
  final cid = customerId == null ? '' : Uri.encodeComponent(customerId);
  return switch (kind) {
    OutboxKind.contact => '/customers/$cid/contacts',
    OutboxKind.activity => '/customers/$cid/activities',
    OutboxKind.task => '/tasks',
  };
}

/// 128 random bits as an Idempotency-Key the server accepts
/// (`[A-Za-z0-9_\-:.]{8,128}`).
String newIdempotencyKey([Random? random]) {
  final r = random ?? Random.secure();
  final hex = List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  return 'fc-$hex';
}

/// Delay before the next automatic attempt: 15 s doubling up to 5 min.
Duration outboxBackoff(int attempts) {
  final seconds = 15 * (1 << attempts.clamp(0, 5));
  return Duration(seconds: seconds > 300 ? 300 : seconds);
}
