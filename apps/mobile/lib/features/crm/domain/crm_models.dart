import 'package:flutter/foundation.dart';

String? _s(Map<Object?, Object?> m, String k) {
  final v = m[k];
  return v is String && v.isNotEmpty ? v : null;
}

DateTime? _d(Map<Object?, Object?> m, String k) {
  final v = m[k];
  return v is String ? DateTime.tryParse(v) : null;
}

Map<Object?, Object?> _obj(Object? json, String what) {
  if (json is Map) return json;
  throw FormatException('Malformed $what');
}

/// Keyset page of any list endpoint (`{items, next_cursor}`).
@immutable
class Paged<T> {
  const Paged({required this.items, required this.nextCursor});
  final List<T> items;
  final String? nextCursor;

  factory Paged.fromJson(Object? json, T Function(Object?) parse) {
    final m = _obj(json, 'page');
    final items = m['items'];
    if (items is! List) throw const FormatException('Malformed page');
    final c = m['next_cursor'];
    return Paged(
      items: [for (final i in items) parse(i)],
      nextCursor: c is String && c.isNotEmpty ? c : null,
    );
  }
}

// ----------------------------------------------------------------- contacts

@immutable
class Contact {
  const Contact({
    required this.id,
    required this.customerId,
    required this.fullName,
    required this.version,
    this.jobTitle,
    this.phone,
    this.email,
    this.notes,
    this.isPrimary = false,
  });

  final String id;
  final String customerId;
  final String fullName;
  final int version;
  final String? jobTitle;
  final String? phone;
  final String? email;
  final String? notes;
  final bool isPrimary;

  factory Contact.fromJson(Object? json) {
    final m = _obj(json, 'contact');
    final id = _s(m, 'id'), cid = _s(m, 'customer_id'), name = _s(m, 'full_name');
    if (id == null || cid == null || name == null) {
      throw const FormatException('Malformed contact');
    }
    final v = m['version'];
    return Contact(
      id: id,
      customerId: cid,
      fullName: name,
      version: v is int ? v : 1,
      jobTitle: _s(m, 'job_title'),
      phone: _s(m, 'phone'),
      email: _s(m, 'email'),
      notes: _s(m, 'notes'),
      isPrimary: m['is_primary'] == true,
    );
  }
}

/// Form values for creating or editing a contact.
@immutable
class ContactDraft {
  const ContactDraft({
    required this.fullName,
    this.jobTitle = '',
    this.phone = '',
    this.email = '',
    this.notes = '',
    this.isPrimary = false,
  });
  final String fullName;
  final String jobTitle;
  final String phone;
  final String email;
  final String notes;
  final bool isPrimary;

  /// Create: only fields that have a value. Update (PATCH): every field, so
  /// that clearing a field in the form clears it on the server (the API turns
  /// an empty string into null).
  Map<String, Object?> toJson({required bool includeEmpty}) {
    final all = <String, Object?>{
      'full_name': fullName.trim(),
      'job_title': jobTitle.trim(),
      'phone': phone.trim(),
      'email': email.trim(),
      'notes': notes.trim(),
      'is_primary': isPrimary,
    };
    if (includeEmpty) return all;
    return {
      for (final e in all.entries)
        if (e.value is bool || (e.value as String).isNotEmpty) e.key: e.value,
    };
  }
}

// --------------------------------------------------------------- activities

const activityTypes = ['visit', 'call', 'meeting', 'note'];

@immutable
class Activity {
  const Activity({
    required this.id,
    required this.customerId,
    required this.type,
    required this.summary,
    required this.occurredAt,
    this.contactId,
    this.outcome,
  });
  final String id;
  final String customerId;
  final String type;
  final String summary;
  final DateTime occurredAt;
  final String? contactId;
  final String? outcome;

  factory Activity.fromJson(Object? json) {
    final m = _obj(json, 'activity');
    final id = _s(m, 'id'), cid = _s(m, 'customer_id'), summary = _s(m, 'summary');
    final at = _d(m, 'occurred_at');
    if (id == null || cid == null || summary == null || at == null) {
      throw const FormatException('Malformed activity');
    }
    return Activity(
      id: id,
      customerId: cid,
      type: _s(m, 'type') ?? 'note',
      summary: summary,
      occurredAt: at,
      contactId: _s(m, 'contact_id'),
      outcome: _s(m, 'outcome'),
    );
  }
}

@immutable
class ActivityDraft {
  const ActivityDraft({
    required this.type,
    required this.summary,
    this.outcome = '',
    this.contactId,
    this.occurredAt,
  });
  final String type;
  final String summary;
  final String outcome;
  final String? contactId;

  /// When it happened, taken from the device clock when the user saved. Always
  /// sent, so an entry that waits in the outbox keeps the real time of the
  /// visit instead of the time it finally reached the server.
  final DateTime? occurredAt;

  Map<String, Object?> toJson() => {
        'type': type,
        'summary': summary.trim(),
        if (occurredAt != null) 'occurred_at': occurredAt!.toUtc().toIso8601String(),
        if (outcome.trim().isNotEmpty) 'outcome': outcome.trim(),
        'contact_id': ?contactId,
      };
}

// -------------------------------------------------------------------- tasks

enum TaskView { open, overdue, done }

@immutable
class TaskItem {
  const TaskItem({
    required this.id,
    required this.title,
    required this.status,
    required this.version,
    this.customerId,
    this.details,
    this.dueAt,
    this.completedAt,
  });
  final String id;
  final String title;
  final String status; // open | done | cancelled
  final int version;
  final String? customerId;
  final String? details;
  final DateTime? dueAt;
  final DateTime? completedAt;

  bool get isOpen => status == 'open';
  bool isOverdue(DateTime now) => isOpen && dueAt != null && dueAt!.isBefore(now);

  factory TaskItem.fromJson(Object? json) {
    final m = _obj(json, 'task');
    final id = _s(m, 'id'), title = _s(m, 'title');
    if (id == null || title == null) throw const FormatException('Malformed task');
    final v = m['version'];
    return TaskItem(
      id: id,
      title: title,
      status: _s(m, 'status') ?? 'open',
      version: v is int ? v : 1,
      customerId: _s(m, 'customer_id'),
      details: _s(m, 'details'),
      dueAt: _d(m, 'due_at'),
      completedAt: _d(m, 'completed_at'),
    );
  }
}

@immutable
class TaskDraft {
  const TaskDraft({required this.title, this.details = '', this.dueAt, this.customerId});
  final String title;
  final String details;
  final DateTime? dueAt;
  final String? customerId;

  Map<String, Object?> toJson() => {
        'title': title.trim(),
        if (details.trim().isNotEmpty) 'details': details.trim(),
        if (dueAt != null) 'due_at': dueAt!.toUtc().toIso8601String(),
        'customer_id': ?customerId,
      };
}
