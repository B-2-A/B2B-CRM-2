import 'dart:convert';

import 'package:flutter/foundation.dart';

const customerStatuses = ['lead', 'active', 'inactive'];

String? _str(Map<Object?, Object?> m, String k) {
  final v = m[k];
  return v is String && v.isNotEmpty ? v : null;
}

DateTime? _date(Map<Object?, Object?> m, String k) {
  final v = m[k];
  return v is String ? DateTime.tryParse(v) : null;
}

double? _num(Map<Object?, Object?> m, String k) {
  final v = m[k];
  return v is num ? v.toDouble() : null;
}

/// A customer as returned by `GET /v1/customers[/:id]` (snake_case on the wire).
@immutable
class Customer {
  const Customer({
    required this.id,
    required this.name,
    required this.status,
    required this.version,
    this.ownerMembershipId,
    this.createdAt,
    this.updatedAt,
    this.archivedAt,
    this.phone,
    this.email,
    this.website,
    this.addressLine,
    this.city,
    this.country,
    this.category,
    this.source,
    this.notes,
    this.latitude,
    this.longitude,
    this.tags = const [],
  });

  final String id;
  final String name;
  final String status;
  final int version; // optimistic-lock version, needed by M4 edits
  final String? ownerMembershipId;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? archivedAt;
  final String? phone;
  final String? email;
  final String? website;
  final String? addressLine;
  final String? city;
  final String? country;
  final String? category;
  final String? source;
  final String? notes;
  final double? latitude;
  final double? longitude;
  final List<String> tags;

  bool get isArchived => archivedAt != null;

  /// Defensive parse: only `id` and `name` are mandatory; anything else that is
  /// missing or of an unexpected type simply becomes null/default.
  factory Customer.fromJson(Object? json) {
    if (json is Map) {
      final id = _str(json, 'id');
      final name = _str(json, 'name');
      if (id != null && name != null) {
        final tags = json['tags'];
        final version = json['version'];
        return Customer(
          id: id,
          name: name,
          status: _str(json, 'status') ?? 'active',
          version: version is int ? version : 1,
          ownerMembershipId: _str(json, 'owner_membership_id'),
          createdAt: _date(json, 'created_at'),
          updatedAt: _date(json, 'updated_at'),
          archivedAt: _date(json, 'archived_at'),
          phone: _str(json, 'phone'),
          email: _str(json, 'email'),
          website: _str(json, 'website'),
          addressLine: _str(json, 'address_line'),
          city: _str(json, 'city'),
          country: _str(json, 'country'),
          category: _str(json, 'category'),
          source: _str(json, 'source'),
          notes: _str(json, 'notes'),
          latitude: _num(json, 'latitude'),
          longitude: _num(json, 'longitude'),
          tags: tags is List ? tags.whereType<String>().toList(growable: false) : const [],
        );
      }
    }
    throw const FormatException('Malformed customer');
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'status': status,
        'version': version,
        'owner_membership_id': ownerMembershipId,
        'created_at': createdAt?.toUtc().toIso8601String(),
        'updated_at': updatedAt?.toUtc().toIso8601String(),
        'archived_at': archivedAt?.toUtc().toIso8601String(),
        'phone': phone,
        'email': email,
        'website': website,
        'address_line': addressLine,
        'city': city,
        'country': country,
        'category': category,
        'source': source,
        'notes': notes,
        'latitude': latitude,
        'longitude': longitude,
        'tags': tags,
      };
}

/// One page of a keyset-paginated list.
@immutable
class CustomerPage {
  const CustomerPage({required this.items, required this.nextCursor});
  final List<Customer> items;
  final String? nextCursor;

  factory CustomerPage.fromJson(Object? json) {
    if (json is Map && json['items'] is List) {
      final cursor = json['next_cursor'];
      return CustomerPage(
        items: [for (final i in json['items'] as List) Customer.fromJson(i)],
        nextCursor: cursor is String && cursor.isNotEmpty ? cursor : null,
      );
    }
    throw const FormatException('Malformed customer page');
  }
}

/// Search + filters for the list. Immutable; empty strings mean "not set".
@immutable
class CustomerFilters {
  const CustomerFilters({
    this.query = '',
    this.status,
    this.category = '',
    this.city = '',
    this.tag = '',
    this.includeArchived = false,
  });

  final String query;
  final String? status;
  final String category;
  final String city;
  final String tag;
  final bool includeArchived;

  CustomerFilters copyWith({
    String? query,
    String? status,
    bool clearStatus = false,
    String? category,
    String? city,
    String? tag,
    bool? includeArchived,
  }) {
    return CustomerFilters(
      query: query ?? this.query,
      status: clearStatus ? null : (status ?? this.status),
      category: category ?? this.category,
      city: city ?? this.city,
      tag: tag ?? this.tag,
      includeArchived: includeArchived ?? this.includeArchived,
    );
  }

  /// True when any filter other than the free-text query is active.
  bool get hasFilters =>
      status != null || category.isNotEmpty || city.isNotEmpty || tag.isNotEmpty || includeArchived;

  bool get isEmpty => query.isEmpty && !hasFilters;

  /// Query parameters for `GET /v1/customers` (only what is set).
  Map<String, String> toQuery() => {
        if (query.trim().isNotEmpty) 'q': query.trim(),
        'status': ?status,
        if (category.trim().isNotEmpty) 'category': category.trim(),
        if (city.trim().isNotEmpty) 'city': city.trim(),
        if (tag.trim().isNotEmpty) 'tag': tag.trim().toLowerCase(),
        if (includeArchived) 'include_archived': 'true',
      };

  /// Stable key identifying this filter combination in the cache.
  String get cacheKey {
    final q = toQuery();
    final keys = q.keys.toList()..sort();
    return jsonEncode({for (final k in keys) k: q[k]});
  }

  @override
  bool operator ==(Object other) =>
      other is CustomerFilters && other.cacheKey == cacheKey;

  @override
  int get hashCode => cacheKey.hashCode;
}

/// Failure kinds shared by all CRM API clients (customers, contacts,
/// activities, tasks). `conflict` = 409 optimistic-lock clash; `invalid` =
/// the server rejected a value (400/422).
enum CustomersFailure {
  network,
  notFound,
  forbidden,
  unauthorized,
  throttled,
  server,
  conflict,
  invalid,
}

class CustomersException implements Exception {
  const CustomersException(this.kind, {this.current});
  final CustomersFailure kind;

  /// For `conflict`: the server's current copy of the record (raw JSON).
  final Object? current;

  /// Deliberately omits `current` and any server text (may contain PII).
  @override
  String toString() => 'CustomersException(${kind.name})';
}

/// A list result, possibly served from the local cache.
@immutable
class CustomerListResult {
  const CustomerListResult({
    required this.items,
    required this.nextCursor,
    this.fromCache = false,
    this.cachedAt,
  });
  final List<Customer> items;
  final String? nextCursor;
  final bool fromCache;
  final DateTime? cachedAt;
}

@immutable
class CustomerDetailResult {
  const CustomerDetailResult({
    required this.customer,
    this.fromCache = false,
    this.cachedAt,
  });
  final Customer customer;
  final bool fromCache;
  final DateTime? cachedAt;
}
