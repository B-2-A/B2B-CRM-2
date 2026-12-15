import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/application/auth_controller.dart';
import '../../crm/application/crm_providers.dart';
import '../../customers/domain/customer_models.dart';
import '../data/outbox_store.dart';
import '../domain/outbox_models.dart';

/// Overridden in `main()` and in tests; the default throws so a forgotten
/// wiring fails loudly.
final outboxStoreProvider = Provider<OutboxStore>(
  (ref) => throw UnimplementedError('outboxStoreProvider not overridden'),
);

/// Overridable clock (tests).
final outboxClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Most unsent items one session may hold; beyond it the form shows the normal
/// "no connection" error instead of queueing without limit.
const outboxMaxItems = 100;

/// How often due items are retried while something is waiting.
const outboxTick = Duration(seconds: 15);

@immutable
class OutboxState {
  const OutboxState({this.items = const [], this.flushing = false});
  final List<OutboxItem> items;
  final bool flushing;

  int get pending => items.where((i) => i.status == OutboxStatus.pending).length;
  int get failed => items.where((i) => i.status == OutboxStatus.failed).length;
}

/// Holds the signed-in user's unsent creates and sends them when it can.
///
/// Rules (see ADR 0005):
///  * Items are sent oldest first, one at a time, each with its own
///    Idempotency-Key, so a lost response can never produce a duplicate.
///  * No connection, 5xx or throttling: keep it, retry later with backoff.
///  * The server refuses it (4xx): mark it failed and let the user decide.
///    Nothing is ever dropped without the user's say-so.
///  * Session expiry keeps the queue; only an explicit sign-out (after a
///    warning) deletes it.
class OutboxController extends Notifier<OutboxState> {
  Timer? _timer;
  bool _flushing = false;
  int _gen = 0;

  @override
  OutboxState build() {
    final session = ref.watch(sessionKeyProvider);
    final gen = ++_gen;
    ref.onDispose(_stopTimer);
    _stopTimer();
    if (session == null) return const OutboxState();
    Future.microtask(() => _load(session, gen));
    return const OutboxState();
  }

  String? get _session => ref.read(sessionKeyProvider);

  Future<void> _load(String session, int gen) async {
    try {
      final items = await ref.read(outboxStoreProvider).list(session);
      if (gen != _gen) return;
      _set(items);
      if (state.pending > 0) unawaited(flush());
    } catch (_) {
      // An unreadable queue must not break the app; items stay on disk.
    }
  }

  void _set(List<OutboxItem> items) {
    state = OutboxState(items: items, flushing: _flushing);
    if (state.pending > 0) {
      _timer ??= Timer.periodic(outboxTick, (_) => unawaited(flush()));
    } else {
      _stopTimer();
    }
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _reload() async {
    final s = _session;
    if (s == null) return;
    final gen = _gen;
    try {
      final items = await ref.read(outboxStoreProvider).list(s);
      if (gen == _gen) _set(items);
    } catch (_) {}
  }

  /// Queues a create. Returns false when the queue is full or cannot be
  /// written, in which case the caller must show the normal error.
  Future<bool> enqueue({
    required OutboxKind kind,
    required Map<String, Object?> body,
    required String key,
    String? customerId,
  }) async {
    final s = _session;
    if (s == null || state.items.length >= outboxMaxItems) return false;
    final now = ref.read(outboxClockProvider)().toUtc();
    final item = OutboxItem(
      id: key,
      sessionKey: s,
      kind: kind,
      customerId: customerId,
      path: outboxPath(kind, customerId),
      body: body,
      createdAt: now,
      nextAttemptAt: now.add(outboxBackoff(0)),
    );
    try {
      await ref.read(outboxStoreProvider).insert(item);
    } catch (_) {
      return false;
    }
    await _reload();
    return true;
  }

  /// Sends everything that is due ([force]: everything pending, now).
  Future<void> flush({bool force = false}) async {
    if (_flushing || _session == null) return;
    _flushing = true;
    state = OutboxState(items: state.items, flushing: true);
    final store = ref.read(outboxStoreProvider);
    try {
      final now = ref.read(outboxClockProvider)().toUtc();
      final due = [
        for (final i in state.items)
          if (i.status == OutboxStatus.pending &&
              (force || i.nextAttemptAt == null || !i.nextAttemptAt!.isAfter(now)))
            i,
      ];
      for (final item in due) {
        if (_session != item.sessionKey) break; // user changed mid-flush
        try {
          await ref.read(crmApiProvider).sendQueued(item.path, item.body, item.id);
          await store.delete(item.id);
          _refreshScreens(item);
        } on CustomersException catch (e) {
          final stop = await _handleFailure(store, item, e.kind, now);
          if (stop) break;
        }
      }
    } finally {
      _flushing = false;
      await _reload();
      state = OutboxState(items: state.items, flushing: false);
    }
  }

  /// Returns true when the rest of the queue should wait (offline, server
  /// trouble, expired session).
  Future<bool> _handleFailure(
    OutboxStore store,
    OutboxItem item,
    CustomersFailure kind,
    DateTime now,
  ) async {
    switch (kind) {
      case CustomersFailure.network:
      case CustomersFailure.server:
      case CustomersFailure.throttled:
        final attempts = item.attempts + 1;
        await store.update(item.copyWith(
          attempts: attempts,
          nextAttemptAt: now.add(outboxBackoff(attempts)),
          lastError: kind.name,
        ));
        return true;
      case CustomersFailure.unauthorized:
        return true; // the session layer handles expiry; the item stays
      case CustomersFailure.notFound:
      case CustomersFailure.forbidden:
      case CustomersFailure.invalid:
      case CustomersFailure.conflict:
        await store.update(item.copyWith(
          status: OutboxStatus.failed,
          attempts: item.attempts + 1,
          clearNext: true,
          lastError: kind.name,
        ));
        return false;
    }
  }

  void _refreshScreens(OutboxItem item) {
    final cid = item.customerId;
    switch (item.kind) {
      case OutboxKind.contact:
        if (cid != null) ref.invalidate(contactsProvider(cid));
      case OutboxKind.activity:
        if (cid != null) ref.invalidate(activityListProvider(cid));
      case OutboxKind.task:
        ref.invalidate(taskListProvider);
    }
  }

  /// A failed item goes back to the queue (user pressed Retry).
  Future<void> retry(String id) async {
    final item = state.items.where((i) => i.id == id).firstOrNull;
    if (item == null) return;
    await ref.read(outboxStoreProvider).update(
          item.copyWith(status: OutboxStatus.pending, attempts: 0, clearNext: true, clearError: true),
        );
    await _reload();
    await flush(force: true);
  }

  Future<void> discard(String id) async {
    await ref.read(outboxStoreProvider).delete(id);
    await _reload();
  }
}

final outboxProvider = NotifierProvider<OutboxController, OutboxState>(OutboxController.new);
