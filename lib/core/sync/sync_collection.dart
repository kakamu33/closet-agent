import 'dart:async';
import 'dart:convert';
import 'package:uuid/uuid.dart';

typedef Json = Map<String, Object?>;

abstract interface class SyncJournal {
  Future<Json?> readSyncState(String collection);
  Future<void> writeSyncState(String collection, Json state);
}

abstract interface class SyncCoordinator {
  Future<T> runLocal<T>(Future<T> Function() action);
  Future<T> runSync<T>(String collection, Future<T> Function() action);
}

class SerialExecutor {
  Future<void> _tail = Future.value();
  Future<T> run<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }
}

class RemoteSnapshot<T> {
  const RemoteSnapshot(this.values, this.versions, {this.deleted = const {}});
  final List<T> values;
  final Map<String, int> versions;
  final Set<String> deleted;
}

class SyncConflictException implements Exception {
  const SyncConflictException(this.message, {this.deleted = false});
  final String message;
  final bool deleted;
  @override
  String toString() => message;
}

class SyncIssue {
  const SyncIssue({
    required this.mutation,
    required this.label,
    required this.message,
    required this.conflict,
    required this.deleted,
  });
  final String mutation, label, message;
  final bool conflict, deleted;
}

class SyncStatus {
  const SyncStatus({
    this.pending = 0,
    this.error,
    this.syncing = false,
    this.issues = const [],
  });
  final int pending;
  final Object? error;
  final bool syncing;
  final List<SyncIssue> issues;
}

Set<String> commandIds(Json command) {
  if (command['id'] case final String id) return {id};
  if (command['ids'] case final List ids) return ids.cast<String>().toSet();
  if (command['value'] case final Map value) {
    return {if (value['id'] case final String id) id};
  }
  if (command['values'] case final List values) {
    return {
      for (final value in values)
        if (value is Map && value['id'] is String) value['id'] as String,
    };
  }
  return {};
}

Json _clone(Json value) =>
    Map<String, Object?>.from(jsonDecode(jsonEncode(value)) as Map);

/// Metadata changes and local replay share an account-wide durable-store lock.
/// Network I/O uses a separate per-collection lock (also shared across Web tabs).
class SyncCollection<T> {
  SyncCollection({
    required this.name,
    required this.journal,
    required this.executor,
    required this.readLocal,
    required this.applyLocal,
    required this.applyRemote,
    required this.fetchRemote,
    required this.replaceLocal,
    this.onStatus,
    this.supersedes,
    this.commitRemote,
    this.fetchSnapshot,
    this.normalize,
    this.onDeleted,
    this.recoverLocal,
    this.onAcknowledged,
  });
  final String name;
  final SyncJournal journal;
  final SerialExecutor executor;
  final Future<List<T>> Function() readLocal;
  final Future<void> Function(Json) applyLocal, applyRemote;
  final Future<List<T>> Function() fetchRemote;
  final Future<void> Function(List<T>) replaceLocal;
  final void Function(SyncStatus)? onStatus;
  final bool Function(Json, Json)? supersedes;
  final Future<Map<String, int>> Function(Json)? commitRemote;
  final Future<RemoteSnapshot<T>> Function()? fetchSnapshot;
  final Future<Json> Function(Json)? normalize;
  final Future<void> Function(Set<String>)? onDeleted;
  final Future<List<Json>> Function()? recoverLocal;
  final Future<void> Function(Map<String, int>)? onAcknowledged;
  bool _disposed = false;
  int _revision = 0;
  Future<List<T>>? _inFlight;
  bool get disposed => _disposed;
  void dispose() => _disposed = true;
  Future<R> _local<R>(Future<R> Function() action) {
    final store = journal;
    return store is SyncCoordinator
        ? (store as SyncCoordinator).runLocal(() => executor.run(action))
        : executor.run(action);
  }

  Future<Json> _state() async =>
      await journal.readSyncState(name) ?? {'pending': <Json>[]};
  List<Json> _commands(Json state) => (state['pending'] as List? ?? [])
      .map((v) => Map<String, Object?>.from(v as Map))
      .toList();
  Future<void> _write(Json state, List<Json> pending) =>
      journal.writeSyncState(name, {...state, 'pending': pending});
  Future<Json> _normalized(Json command) async {
    final copy = _clone(command);
    final bases = copy['_base'] as Map? ?? {};
    if (copy['value'] case final Map value) {
      if (bases[value['id']] case final num version) {
        value['sync_version'] = version.toInt();
      }
    }
    if (copy['values'] case final List values) {
      for (final value in values.cast<Map>()) {
        if (bases[value['id']] case final num version) {
          value['sync_version'] = version.toInt();
        }
      }
    }
    return normalize == null ? copy : normalize!(copy);
  }

  Future<void> _replay(List<Json> pending) async {
    for (final command in pending) {
      if (_disposed) return;
      await applyLocal(await _normalized(command));
    }
  }

  void _status(List<Json> pending, {Object? error, bool busy = false}) {
    final issues = [
      for (final command in pending)
        if (command['_error'] case final String message)
          SyncIssue(
            mutation: command['_mutation']! as String,
            label:
                (command['value'] is Map
                        ? ((command['value'] as Map)['name'] ??
                              (command['value'] as Map)['title'])
                        : null)
                    as String? ??
                (commandIds(command).firstOrNull ?? '同步任务'),
            message: message,
            conflict: command['_conflict'] == true,
            deleted: command['_deleted'] == true,
          ),
    ];
    if (!_disposed) {
      onStatus?.call(
        SyncStatus(
          pending: pending.length,
          syncing: busy,
          issues: issues,
          error: error ?? issues.firstOrNull?.message,
        ),
      );
    }
  }

  Future<List<T>> load() => _local(() async {
    if (_disposed) return readLocal();
    final state = await _state();
    final pending = _commands(state);
    // Upgrade journals without discarding unknown/old writes.
    var changed = false;
    if (recoverLocal != null && state['protocol'] != 2) {
      final covered = pending.expand(commandIds).toSet();
      for (final command in await recoverLocal!()) {
        if (commandIds(command).intersection(covered).isEmpty) {
          pending.add(command);
          covered.addAll(commandIds(command));
        }
      }
      state['protocol'] = 2;
      changed = true;
    }
    for (final command in pending) {
      if (command['_mutation'] == null) {
        command['_mutation'] = const Uuid().v4();
        changed = true;
      }
    }
    if (changed) await _write(state, pending);
    await _replay(pending);
    _status(pending);
    return readLocal();
  });
  Future<List<T>> mutate(Json command, {String? mutationId}) =>
      _local(() async {
        if (_disposed) throw StateError('会话已切换，请重新打开页面');
        final state = await _state();
        final pending = _commands(state);
        if (mutationId != null &&
            pending.any((cmd) => cmd['_mutation'] == mutationId)) {
          await _replay(pending);
          _status(pending, busy: _inFlight != null);
          return readLocal();
        }
        final saved = _clone(command)
          ..['_mutation'] = mutationId ?? const Uuid().v4();
        if (saved['_base'] == null) {
          final bases = <String, int>{};
          final values = [
            if (saved['value'] case final Map value) value,
            ...?(saved['values'] as List?)?.cast<Map>(),
          ];
          for (final value in values) {
            if (value['id'] case final String id) {
              bases[id] = (value['sync_version'] as num?)?.toInt() ?? 0;
            }
          }
          saved['_base'] = bases;
        }
        pending.add(saved);
        await _write(state, pending); // intent precedes all materialized writes
        _revision++;
        await _replay(pending);
        _status(pending, busy: _inFlight != null);
        return readLocal();
      });
  Future<List<T>> synchronize() {
    if (_inFlight case final active?) return active;
    final store = journal;
    final result = store is SyncCoordinator
        ? (store as SyncCoordinator).runSync(name, _synchronize)
        : _synchronize();
    _inFlight = result;
    result.then(
      (_) => _inFlight = null,
      onError: (Object _, StackTrace _) {
        _inFlight = null;
      },
    );
    return result;
  }

  Future<List<T>> _synchronize() async {
    if (_disposed) return _local(readLocal);
    Object? lastError;
    try {
      await load();
      final attempted = <String>{};
      final blocked = <String>{};
      while (!_disposed) {
        final pending = await _local(() async => _commands(await _state()));
        _status(pending, busy: true);
        final command = pending
            .where(
              (cmd) =>
                  !attempted.contains(cmd['_mutation']) &&
                  commandIds(cmd).intersection(blocked).isEmpty,
            )
            .firstOrNull;
        if (command == null) break;
        final mutation = command['_mutation']! as String;
        attempted.add(mutation);
        try {
          final normalized = await _local(() => _normalized(command));
          if (_disposed) break;
          final versions = commitRemote == null
              ? <String, int>{}
              : await commitRemote!(normalized);
          if (commitRemote == null) await applyRemote(normalized);
          await _local(() async {
            if (_disposed) return;
            final state = await _state();
            final current = _commands(state);
            current.removeWhere((cmd) => cmd['_mutation'] == mutation);
            // Rebase only queued derivatives of this acknowledged local version.
            for (final next in current) {
              final base = Map<String, Object?>.from(
                next['_base'] as Map? ?? {},
              );
              for (final entry in versions.entries) {
                final before = (command['_base'] as Map?)?[entry.key] ?? 0;
                if (base[entry.key] == before) base[entry.key] = entry.value;
              }
              next['_base'] = base;
            }
            final known = Map<String, Object?>.from(
              state['versions'] as Map? ?? {},
            )..addAll(versions);
            await _write({...state, 'versions': known}, current);
            if (onAcknowledged != null) {
              final pendingIds = current.expand(commandIds).toSet();
              await onAcknowledged!({
                for (final entry in versions.entries)
                  if (!pendingIds.contains(entry.key)) entry.key: entry.value,
              });
              await _replay(current);
            } else if (!current.any(
              (cmd) =>
                  commandIds(cmd).intersection(commandIds(command)).isNotEmpty,
            )) {
              final local = _clone(normalized)..['_base'] = versions;
              if (local['value'] case final Map value) {
                value['sync_version'] =
                    versions[value['id']] ?? value['sync_version'] ?? 0;
              }
              if (local['values'] case final List values) {
                for (final value in values.cast<Map>()) {
                  value['sync_version'] =
                      versions[value['id']] ?? value['sync_version'] ?? 0;
                }
              }
              await applyLocal(await _normalized(local));
            }
          });
        } catch (error) {
          await _local(() async {
            final state = await _state();
            final current = _commands(state);
            final position = current.indexWhere(
              (cmd) => cmd['_mutation'] == mutation,
            );
            if (position < 0) return;
            if (current
                .skip(position + 1)
                .any((next) => supersedes?.call(command, next) ?? false)) {
              current.removeAt(position);
            } else {
              current[position]
                ..['_error'] = error.toString()
                ..['_conflict'] = error is SyncConflictException
                ..['_deleted'] =
                    error is SyncConflictException && error.deleted;
              blocked.addAll(commandIds(command));
              // Legacy generic commands without IDs are serialized conservatively.
              if (commandIds(command).isEmpty) {
                attempted.addAll(
                  current.map((cmd) => cmd['_mutation']! as String),
                );
              }
            }
            await _write(state, current);
          });
        }
      }
      if (!_disposed) {
        final revision = _revision;
        final snapshot = fetchSnapshot == null
            ? RemoteSnapshot(await fetchRemote(), const {})
            : await fetchSnapshot!();
        await _local(() async {
          if (_disposed) return;
          final state = await _state();
          final pending = _commands(state);
          await onDeleted?.call(snapshot.deleted);
          await journal.writeSyncState(name, {
            ...state,
            'versions': snapshot.versions,
            'deleted': snapshot.deleted.toList(),
          });
          if (revision == _revision &&
              (pending.isEmpty || fetchSnapshot != null)) {
            await replaceLocal(snapshot.values);
            await _replay(
              pending,
            ); // pending/conflicting edits remain visible and durable
          }
        });
      }
    } catch (error) {
      lastError = error;
    }
    return _local(() async {
      final pending = _commands(await _state());
      _status(pending, error: lastError);
      return readLocal();
    });
  }

  /// Explicit user resolution; automatic refresh never silently chooses a winner.
  Future<void> resolve(String mutation, {required bool useLocal}) async {
    if (_inFlight case final active?) await active;
    await _local(() async {
      if (_disposed) throw StateError('会话已切换');
      final state = await _state();
      final pending = _commands(state);
      final target = pending
          .where((cmd) => cmd['_mutation'] == mutation)
          .firstOrNull;
      if (target == null) return;
      final ids = commandIds(target);
      final deleted = (state['deleted'] as List? ?? []).cast<String>().toSet();
      if (useLocal && ids.intersection(deleted).isNotEmpty) {
        throw StateError('云端已删除此记录，请保留云端结果；需要时可重新录入');
      }
      if (useLocal) {
        final versions = state['versions'] as Map? ?? {};
        for (final command in pending.where(
          (cmd) => commandIds(cmd).intersection(ids).isNotEmpty,
        )) {
          command['_mutation'] = const Uuid().v4();
          command['_base'] = {
            for (final id in commandIds(command)) id: versions[id] ?? 0,
          };
          command.remove('_error');
          command.remove('_conflict');
          command.remove('_deleted');
        }
      } else {
        pending.removeWhere(
          (cmd) => commandIds(cmd).intersection(ids).isNotEmpty,
        );
      }
      await _write(state, pending);
      _revision++;
    });
    await synchronize();
  }
}
