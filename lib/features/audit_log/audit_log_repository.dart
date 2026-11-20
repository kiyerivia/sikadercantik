import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../shared/domain/models.dart';
import '../../shared/providers/auth_providers.dart';

class AuditLogRepository {
  final SupabaseClient _client;
  static const String _prefKey = 'sikadercantik_audit_logs_cache_v2';

  AuditLogRepository(this._client);

  Future<List<AuditLogEntry>> getAuditLogs() async {
    try {
      // 1. Try fetching from Supabase table
      final response = await _client
          .from('audit_logs')
          .select()
          .order('created_at', ascending: false)
          .limit(100);

      final list = (response as List)
          .map((item) => AuditLogEntry.fromMap(Map<String, dynamic>.from(item)))
          .toList();

      await _saveToLocalCache(list);
      return list;
    } catch (e) {
      debugPrint('AuditLogRepository: remote fetch fallback: $e');
    }

    // 2. Fallback to SharedPreferences cache (empty on fresh start)
    return await _loadFromLocalCache();
  }

  Future<void> logAction({
    required String actionType,
    required String description,
    String? targetId,
    Profile? actor,
  }) async {
    final currentUser = _client.auth.currentUser;
    final String userId = actor?.id ?? currentUser?.id ?? '';
    final String userName = actor?.fullName ??
        (currentUser?.email != null ? currentUser!.email!.split('@').first : 'Superadmin Dinkes');
    final String userRole = actor?.role ?? 'superadmin';

    final newEntry = AuditLogEntry(
      id: 'log-${DateTime.now().millisecondsSinceEpoch}',
      userId: userId.isNotEmpty ? userId : null,
      userName: userName,
      userRole: userRole,
      actionType: actionType,
      description: description,
      targetId: targetId,
      createdAt: DateTime.now(),
    );

    // Save to local cache first
    final currentList = await _loadFromLocalCache();
    final updatedList = [newEntry, ...currentList];
    await _saveToLocalCache(updatedList);

    // Attempt writing to Supabase
    try {
      await _client.from('audit_logs').insert({
        'user_id': userId.isNotEmpty ? userId : null,
        'user_name': userName,
        'user_role': userRole,
        'action_type': actionType,
        'description': description,
        'target_id': targetId,
      });
    } catch (e) {
      debugPrint('AuditLogRepository: Supabase insert skipped ($e)');
    }
  }

  Future<List<AuditLogEntry>> _loadFromLocalCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonString = prefs.getString(_prefKey);
      if (jsonString != null && jsonString.isNotEmpty) {
        final List decoded = jsonDecode(jsonString);
        return decoded
            .map((item) => AuditLogEntry.fromMap(Map<String, dynamic>.from(item)))
            .toList();
      }
    } catch (e) {
      debugPrint('AuditLogRepository: error loading local cache: $e');
    }
    return [];
  }

  Future<void> _saveToLocalCache(List<AuditLogEntry> logs) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonString = jsonEncode(logs.map((e) => e.toMap()).toList());
      await prefs.setString(_prefKey, jsonString);
    } catch (e) {
      debugPrint('AuditLogRepository: error saving local cache: $e');
    }
  }
}

final auditLogRepositoryProvider = Provider<AuditLogRepository>((ref) {
  final client = ref.watch(supabaseClientProvider);
  return AuditLogRepository(client);
});

final auditLogsProvider = FutureProvider<List<AuditLogEntry>>((ref) async {
  final repo = ref.watch(auditLogRepositoryProvider);
  return await repo.getAuditLogs();
});
