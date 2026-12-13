import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../../../core/utils/fractional_index.dart';
import '../../local/database.dart';
import '../sync_models.dart';

/// Ação decidida para mesclagem de uma nota entre versão local e remota.
enum NoteMergeDecision {
  applyRemote,
  keepLocal,
  reviveWithRemoteEdits,
  keepRecoverableCopyAndApplyRemoteDelete,
}

class NoteMergeResult {
  const NoteMergeResult({
    required this.decision,
    this.conflict,
  });

  final NoteMergeDecision decision;
  final SyncConflictRecord? conflict;
}

/// Ação decidida para mesclagem de um bloco entre versão local e remota.
enum BlockMergeDecision {
  applyRemote,
  keepLocal,
  preserveEditOverDelete,
  preserveBothVersions,
}

class BlockMergeResult {
  const BlockMergeResult({
    required this.decision,
    this.winnerFromRemote = true,
    this.preservedBlock,
    this.preservedSourceIsLocal = false,
    this.conflict,
  });

  final BlockMergeDecision decision;
  final bool winnerFromRemote;

  /// Novo bloco criado quando houve edição simultânea no mesmo trecho.
  final Map<String, dynamic>? preservedBlock;

  /// Indica se os traços de desenho da cópia preservada vêm da versão local.
  final bool preservedSourceIsLocal;
  final SyncConflictRecord? conflict;
}

/// Resolvedor determinístico de conflitos offline-first:
/// - Blocos distintos editados offline: mesclados automaticamente.
/// - Mesmo bloco editado simultaneamente: preserva ambas as versões lado a lado.
/// - Exclusão vs. edição simultânea: mantém cópia recuperável sem perda de dados.
class SyncConflictResolver {
  const SyncConflictResolver();

  static const Uuid _uuid = Uuid();

  /// Resolve conflito em nível de nota (metadados e exclusão vs. edição).
  NoteMergeResult resolveNote({
    required NoteRow? local,
    required Map<String, dynamic> remote,
    required int lastSyncAtMs,
    required String localDeviceId,
  }) {
    if (local == null) {
      return const NoteMergeResult(decision: NoteMergeDecision.applyRemote);
    }

    final remoteUpdatedAt = (remote['updated_at'] as num?)?.toInt() ?? 0;
    final remoteDeletedAt = (remote['deleted_at'] as num?)?.toInt();
    final remoteDevice = remote['updated_by_device'] as String? ?? '';
    final remoteTitle = remote['title'] as String? ?? 'Sem título';

    if (remoteDevice == localDeviceId && local.updatedAt >= remoteUpdatedAt) {
      return const NoteMergeResult(decision: NoteMergeDecision.keepLocal);
    }

    final localChanged = lastSyncAtMs == 0
        ? local.updatedAt > 0
        : local.updatedAt > lastSyncAtMs;
    final remoteChanged = lastSyncAtMs == 0
        ? remoteUpdatedAt > 0
        : remoteUpdatedAt > lastSyncAtMs;

    if (!localChanged && remoteChanged) {
      return const NoteMergeResult(decision: NoteMergeDecision.applyRemote);
    }
    if (localChanged && !remoteChanged) {
      return const NoteMergeResult(decision: NoteMergeDecision.keepLocal);
    }
    if (!localChanged && !remoteChanged) {
      return NoteMergeResult(
        decision: remoteUpdatedAt > local.updatedAt
            ? NoteMergeDecision.applyRemote
            : NoteMergeDecision.keepLocal,
      );
    }

    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    // Exclusão vs. edição simultânea: preserva sempre uma cópia recuperável.
    if (remoteDeletedAt != null && local.deletedAt == null) {
      return NoteMergeResult(
        decision: NoteMergeDecision.keepRecoverableCopyAndApplyRemoteDelete,
        conflict: SyncConflictRecord(
          kind: SyncConflictKind.deleteVsEdit,
          entityId: local.id,
          summary:
              'Nota "${local.title}" excluída em outro dispositivo e editada aqui: cópia preservada.',
          resolvedAtMs: now,
        ),
      );
    }
    if (local.deletedAt != null && remoteDeletedAt == null) {
      return NoteMergeResult(
        decision: NoteMergeDecision.reviveWithRemoteEdits,
        conflict: SyncConflictRecord(
          kind: SyncConflictKind.deleteVsEdit,
          entityId: local.id,
          summary:
              'Nota "$remoteTitle" excluída aqui e editada em outro dispositivo: versão editada restaurada.',
          resolvedAtMs: now,
        ),
      );
    }

    // Ambas ativas ou ambas excluídas: aplica a mais recente e registra se o título divergiu.
    final remoteWins = _isRemoteNewer(
      localUpdatedAt: local.updatedAt,
      remoteUpdatedAt: remoteUpdatedAt,
      localDeviceId: localDeviceId,
      remoteDeviceId: remoteDevice,
    );
    final titleConflict = local.title != remoteTitle
        ? SyncConflictRecord(
            kind: SyncConflictKind.noteMetadataConcurrentEdit,
            entityId: local.id,
            summary:
                'Título alterado simultaneamente ("${local.title}" vs "$remoteTitle").',
            resolvedAtMs: now,
          )
        : null;

    return NoteMergeResult(
      decision: remoteWins
          ? NoteMergeDecision.applyRemote
          : NoteMergeDecision.keepLocal,
      conflict: titleConflict,
    );
  }

  /// Resolve conflito em nível de bloco individual.
  BlockMergeResult resolveBlock({
    required NoteBlockRow? local,
    required Map<String, dynamic> remote,
    required int lastSyncAtMs,
    required String localDeviceId,
    required String? nextOrderKey,
  }) {
    if (local == null) {
      return const BlockMergeResult(decision: BlockMergeDecision.applyRemote);
    }

    final remoteUpdatedAt = (remote['updated_at'] as num?)?.toInt() ?? 0;
    final remoteDeletedAt = (remote['deleted_at'] as num?)?.toInt();
    final remoteDevice = remote['updated_by_device'] as String? ?? '';
    final remoteType = remote['type'] as String? ?? 'paragraph';
    final remoteContent = remote['content_json'] as String? ?? '{}';
    final remotePlain = remote['plain_text'] as String? ?? '';
    final remoteMediaId = remote['media_id'] as String?;
    final remoteOrderKey = remote['order_key'] as String? ?? local.orderKey;

    if (remoteDevice == localDeviceId && local.updatedAt >= remoteUpdatedAt) {
      return const BlockMergeResult(decision: BlockMergeDecision.keepLocal);
    }

    final localChanged = lastSyncAtMs == 0
        ? local.updatedAt > 0
        : local.updatedAt > lastSyncAtMs;
    final remoteChanged = lastSyncAtMs == 0
        ? remoteUpdatedAt > 0
        : remoteUpdatedAt > lastSyncAtMs;

    if (!localChanged && remoteChanged) {
      return const BlockMergeResult(decision: BlockMergeDecision.applyRemote);
    }
    if (localChanged && !remoteChanged) {
      return const BlockMergeResult(decision: BlockMergeDecision.keepLocal);
    }
    if (!localChanged && !remoteChanged) {
      return BlockMergeResult(
        decision: remoteUpdatedAt > local.updatedAt
            ? BlockMergeDecision.applyRemote
            : BlockMergeDecision.keepLocal,
      );
    }

    // Alterações idênticas nos dois dispositivos convergem sem criar cópia.
    if (local.type == remoteType &&
        local.contentJson == remoteContent &&
        local.mediaId == remoteMediaId &&
        local.deletedAt == remoteDeletedAt) {
      return BlockMergeResult(
        decision: remoteUpdatedAt > local.updatedAt
            ? BlockMergeDecision.applyRemote
            : BlockMergeDecision.keepLocal,
      );
    }

    final now = DateTime.now().toUtc().millisecondsSinceEpoch;

    // Exclusão vs. edição no mesmo bloco: mantém a versão ativa editada.
    if (local.deletedAt != null && remoteDeletedAt == null) {
      return BlockMergeResult(
        decision: BlockMergeDecision.preserveEditOverDelete,
        winnerFromRemote: true,
        conflict: SyncConflictRecord(
          kind: SyncConflictKind.deleteVsEdit,
          entityId: local.noteId,
          summary: 'Bloco removido localmente mas editado na nuvem: edição mantida.',
          resolvedAtMs: now,
        ),
      );
    }
    if (local.deletedAt == null && remoteDeletedAt != null) {
      return BlockMergeResult(
        decision: BlockMergeDecision.preserveEditOverDelete,
        winnerFromRemote: false,
        conflict: SyncConflictRecord(
          kind: SyncConflictKind.deleteVsEdit,
          entityId: local.noteId,
          summary: 'Bloco removido na nuvem mas editado localmente: edição mantida.',
          resolvedAtMs: now,
        ),
      );
    }

    // Ambos deletados: aplica o timestamp mais recente.
    if (local.deletedAt != null && remoteDeletedAt != null) {
      return BlockMergeResult(
        decision: remoteUpdatedAt >= local.updatedAt
            ? BlockMergeDecision.applyRemote
            : BlockMergeDecision.keepLocal,
      );
    }

    // Ambos editados simultaneamente no mesmo bloco: preserva ambas as versões.
    final remoteWins = _isRemoteNewer(
      localUpdatedAt: local.updatedAt,
      remoteUpdatedAt: remoteUpdatedAt,
      localDeviceId: localDeviceId,
      remoteDeviceId: remoteDevice,
    );

    final winnerOrderKey = remoteWins ? remoteOrderKey : local.orderKey;
    final siblingOrderKey = FractionalIndex.between(
      winnerOrderKey,
      nextOrderKey,
    );
    final siblingId = _uuid.v7();

    final losingType = remoteWins ? local.type : remoteType;
    final losingContent = remoteWins ? local.contentJson : remoteContent;
    final losingPlain = remoteWins ? local.plainText : remotePlain;
    final losingMediaId = remoteWins ? local.mediaId : remoteMediaId;
    final losingParent = remoteWins
        ? local.parentBlockId
        : remote['parent_block_id'] as String?;

    final (annotatedJson, annotatedPlain) = _annotatePreservedBlock(
      type: losingType,
      contentJson: losingContent,
      plainText: losingPlain,
    );

    return BlockMergeResult(
      decision: BlockMergeDecision.preserveBothVersions,
      winnerFromRemote: remoteWins,
      preservedSourceIsLocal: remoteWins,
      preservedBlock: {
        'id': siblingId,
        'note_id': local.noteId,
        'parent_block_id': losingParent,
        'type': losingType,
        'order_key': siblingOrderKey,
        'content_json': annotatedJson,
        'plain_text': annotatedPlain,
        'media_id': losingMediaId,
        'version': 1,
        'updated_at': now,
        'deleted_at': null,
      },
      conflict: SyncConflictRecord(
        kind: SyncConflictKind.sameBlockConcurrentEdit,
        entityId: local.noteId,
        summary:
            'Edição simultânea no mesmo bloco: ambas as versões foram mantidas na nota.',
        resolvedAtMs: now,
      ),
    );
  }

  /// Resolve conflito simples por timestamp (matérias e tags).
  bool shouldApplyRemoteEntity({
    required int? localUpdatedAt,
    required int remoteUpdatedAt,
    required String localDeviceId,
    required String remoteDeviceId,
  }) {
    if (localUpdatedAt == null) return true;
    if (remoteDeviceId == localDeviceId && localUpdatedAt >= remoteUpdatedAt) {
      return false;
    }
    return _isRemoteNewer(
      localUpdatedAt: localUpdatedAt,
      remoteUpdatedAt: remoteUpdatedAt,
      localDeviceId: localDeviceId,
      remoteDeviceId: remoteDeviceId,
    );
  }

  bool _isRemoteNewer({
    required int localUpdatedAt,
    required int remoteUpdatedAt,
    required String localDeviceId,
    required String remoteDeviceId,
  }) {
    if (remoteUpdatedAt != localUpdatedAt) {
      return remoteUpdatedAt > localUpdatedAt;
    }
    return remoteDeviceId.compareTo(localDeviceId) > 0;
  }

  (String, String) _annotatePreservedBlock({
    required String type,
    required String contentJson,
    required String plainText,
  }) {
    const tagPrefix = '[Conflito preservado] ';
    try {
      final decoded = jsonDecode(contentJson);
      if (decoded is! Map<String, dynamic>) {
        return (contentJson, plainText);
      }
      if (type == 'code') {
        final code = decoded['code'] as String? ?? plainText;
        final updatedCode = code.startsWith('// [Conflito preservado]')
            ? code
            : '// [Conflito preservado]\n$code';
        return (
          jsonEncode({...decoded, 'code': updatedCode}),
          updatedCode,
        );
      }
      if (decoded['delta'] is List) {
        final delta = List<dynamic>.from(decoded['delta'] as List);
        final alreadyMarked = plainText.startsWith(tagPrefix);
        if (!alreadyMarked) {
          delta.insert(0, {
            'insert': tagPrefix,
            'attributes': {'italic': true},
          });
        }
        return (
          jsonEncode({...decoded, 'delta': delta}),
          alreadyMarked ? plainText : '$tagPrefix$plainText',
        );
      }
      return (contentJson, plainText);
    } catch (_) {
      return (contentJson, plainText);
    }
  }
}
