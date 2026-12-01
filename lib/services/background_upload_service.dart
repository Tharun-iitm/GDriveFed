import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:photo_manager/photo_manager.dart';
import 'drive_service.dart';
import 'index_service.dart';
import 'auth_service.dart';

const _queueStorageKey = 'upload_queue_v1';
const _autoBackupKey = 'auto_backup_enabled';
const _seenAssetsKey = 'auto_backup_seen_ids';
bool _isProcessing = false;
const _secureStorage = FlutterSecureStorage();

class UploadQueueItem {
  final String id;
  final String path;
  final String fileName;
  final int fileSize;
  final String mimeType;
  final String targetEmail;
  String status; // waiting, uploading, done, failed, cancelled
  double progress;

  UploadQueueItem({
    required this.id,
    required this.path,
    required this.fileName,
    required this.fileSize,
    required this.mimeType,
    required this.targetEmail,
    this.status = 'waiting',
    this.progress = 0,
  });

  Map<String, dynamic> toJson() => {
    'id': id, 'path': path, 'fileName': fileName, 'fileSize': fileSize,
    'mimeType': mimeType, 'targetEmail': targetEmail,
    'status': status, 'progress': progress,
  };

  factory UploadQueueItem.fromJson(Map<String, dynamic> j) => UploadQueueItem(
    id: j['id'], path: j['path'], fileName: j['fileName'],
    fileSize: j['fileSize'], mimeType: j['mimeType'],
    targetEmail: j['targetEmail'],
    status: j['status'] ?? 'waiting',
    progress: (j['progress'] ?? 0).toDouble(),
  );
}

Future<List<UploadQueueItem>> _loadQueue() async {
  final raw = await _secureStorage.read(key: _queueStorageKey);
  if (raw == null) return [];
  final list = jsonDecode(raw) as List;
  return list.map((e) => UploadQueueItem.fromJson(e)).toList();
}

Future<void> _saveQueue(List<UploadQueueItem> queue) async {
  final raw = jsonEncode(queue.map((e) => e.toJson()).toList());
  await _secureStorage.write(key: _queueStorageKey, value: raw);
}

// Scan the camera roll for files not yet queued, and enqueue them.
// Only acts if auto-backup is enabled. Assumes permission was already
// granted in the foreground when the user toggled it on.
Future<void> _runAutoBackupScan(AuthService auth) async {
  try {
    final enabledRaw = await _secureStorage.read(key: _autoBackupKey);
    if (enabledRaw != 'true') return;

    final permitted = await PhotoManager.requestPermissionExtend();
    if (!permitted.isAuth && !permitted.hasAccess) return;

    final paths = await PhotoManager.getAssetPathList(
      type: RequestType.common,
      onlyAll: true,
    );
    if (paths.isEmpty) return;

    final album = paths.first;
    final total = await album.assetCountAsync;
    final scanCount = total > 200 ? 200 : total;
    final assets = await album.getAssetListRange(start: 0, end: scanCount);

    final seenRaw = await _secureStorage.read(key: _seenAssetsKey);
    final seenIds = seenRaw != null
        ? Set<String>.from(jsonDecode(seenRaw))
        : <String>{};

    final storageAccounts = await auth.getStorageAccounts();
    if (storageAccounts.isEmpty) return;

    final newItems = <UploadQueueItem>[];
    for (final asset in assets) {
      if (seenIds.contains(asset.id)) continue;

      final file = await asset.file;
      if (file == null) {
        seenIds.add(asset.id);
        continue;
      }

      final size = await file.length();
      final target = storageAccounts.reduce((a, b) => a.freeBytes > b.freeBytes ? a : b);
      final mime = asset.type == AssetType.video ? 'video/mp4' : 'image/jpeg';

      newItems.add(UploadQueueItem(
        id: '${asset.id}_${DateTime.now().millisecondsSinceEpoch}',
        path: file.path,
        fileName: asset.title ?? '${asset.id}.jpg',
        fileSize: size,
        mimeType: mime,
        targetEmail: target.email,
      ));
      seenIds.add(asset.id);
    }

    if (newItems.isNotEmpty) {
      final queue = await _loadQueue();
      queue.addAll(newItems);
      await _saveQueue(queue);
    }

    await _secureStorage.write(key: _seenAssetsKey, value: jsonEncode(seenIds.toList()));
  } catch (e) {
    print('Auto-backup scan error: $e');
  }
}

// Top-level entry point — required for native background isolate re-entry.
@pragma('vm:entry-point')
void backgroundServiceOnStart(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();

  final drive = DriveService();
  final indexService = IndexService();
  final auth = AuthService();

  Future<void> processQueue() async {
    if (_isProcessing) return;
    _isProcessing = true;
    try {
      var queue = await _loadQueue();
      final pending = queue.where((q) => q.status == 'waiting').toList();
      var storageAccounts = await auth.getStorageAccounts();

      for (final item in pending) {
        queue = await _loadQueue();
        final stillThere = queue.firstWhere(
          (q) => q.id == item.id,
          orElse: () => item..status = 'cancelled',
        );
        if (stillThere.status != 'waiting') continue;

        stillThere.status = 'uploading';
        await _saveQueue(queue);
        service.invoke('queueUpdate', {'queue': queue.map((e) => e.toJson()).toList()});

        if (service is AndroidServiceInstance) {
          service.setForegroundNotificationInfo(
            title: 'Uploading to GDriveFed',
            content: '${stillThere.fileName} — 0%',
          );
        }

        try {
          final headers = await auth.getAuthHeaders(stillThere.targetEmail);
          final file = File(stillThere.path);

          if (headers == null || !await file.exists()) {
            stillThere.status = 'failed';
            await _saveQueue(queue);
            service.invoke('queueUpdate', {'queue': queue.map((e) => e.toJson()).toList()});
            continue;
          }

          final fileId = await drive.uploadFileWithHeaders(
            authHeaders: headers,
            fileName: stillThere.fileName,
            mimeType: stillThere.mimeType,
            fileStream: file.openRead(),
            fileSize: stillThere.fileSize,
            onProgress: (p) {
              stillThere.progress = p;
              if (service is AndroidServiceInstance) {
                service.setForegroundNotificationInfo(
                  title: 'Uploading to GDriveFed',
                  content: '${stillThere.fileName} — ${(p * 100).toInt()}%',
                );
              }
              service.invoke('itemProgress', {'id': stillThere.id, 'progress': p});
            },
          );

          if (fileId != null) {
            stillThere.status = 'done';
            stillThere.progress = 1.0;

            // Update local usage tracking so future routing decisions stay accurate
            final accIdx = storageAccounts.indexWhere((a) => a.email == stillThere.targetEmail);
            if (accIdx != -1) {
              storageAccounts[accIdx].usedBytes += stillThere.fileSize;
              await auth.saveStorageAccounts(storageAccounts);
            }

            final master = await auth.getMasterAccount();
            if (master != null) {
              final masterHeaders = await auth.getAuthHeaders(master.email);
              if (masterHeaders != null) {
                await indexService.addFileEntry(
                  masterHeaders: masterHeaders,
                  fileName: stillThere.fileName,
                  mimeType: stillThere.mimeType,
                  sizeBytes: stillThere.fileSize,
                  storedIn: stillThere.targetEmail,
                  driveFileId: fileId,
                );
              }
            }
          } else {
            stillThere.status = 'failed';
          }
        } catch (e) {
          stillThere.status = 'failed';
          print('Background upload error: $e');
        }

        await _saveQueue(queue);
        service.invoke('queueUpdate', {'queue': queue.map((e) => e.toJson()).toList()});
      }

      if (service is AndroidServiceInstance) {
        service.setForegroundNotificationInfo(
          title: 'GDriveFed',
          content: 'All uploads complete',
        );
      }
    } finally {
      _isProcessing = false;
    }
  }

  Future<void> scanAndProcess() async {
    await _runAutoBackupScan(auth);
    await processQueue();
  }

  service.on('wake').listen((event) => scanAndProcess());

  // Re-check for new camera files every 15 minutes while the service is alive
  Timer.periodic(const Duration(minutes: 15), (_) => scanAndProcess());

  await scanAndProcess();
}

class BackgroundUploadService {
  static Future<void> initialize() async {
    final service = FlutterBackgroundService();
    await service.configure(
      androidConfiguration: AndroidConfiguration(
        onStart: backgroundServiceOnStart,
        autoStart: false,
        isForegroundMode: true,
        notificationChannelId: 'gdrivefed_uploads',
        initialNotificationTitle: 'GDriveFed',
        initialNotificationContent: 'Preparing uploads…',
        foregroundServiceNotificationId: 888,
      ),
      iosConfiguration: IosConfiguration(),
    );
  }

  static Future<List<UploadQueueItem>> loadQueue() => _loadQueue();
  static Future<void> saveQueue(List<UploadQueueItem> queue) => _saveQueue(queue);

  static Future<void> cancelWaitingItem(String id) async {
    final queue = await _loadQueue();
    queue.removeWhere((q) => q.id == id && q.status == 'waiting');
    await _saveQueue(queue);
  }

  static Future<void> clearFinished() async {
    final queue = await _loadQueue();
    queue.removeWhere((q) => q.status == 'done' || q.status == 'failed' || q.status == 'cancelled');
    await _saveQueue(queue);
  }

  static Future<void> enqueue(List<UploadQueueItem> items) async {
    final existing = await _loadQueue();
    existing.addAll(items);
    await _saveQueue(existing);
    await _ensureServiceAwake();
  }

  static Future<void> _ensureServiceAwake() async {
    final service = FlutterBackgroundService();
    final running = await service.isRunning();
    if (!running) {
      await service.startService();
    } else {
      service.invoke('wake');
    }
  }

  // Force an immediate scan + queue-process cycle — useful for debugging
  static Future<void> wakeNow() => _ensureServiceAwake();

  // ── Auto-backup toggle ──

  static Future<bool> isAutoBackupEnabled() async {
    final raw = await _secureStorage.read(key: _autoBackupKey);
    return raw == 'true';
  }

  // Call this from the UI (foreground) so the permission dialog can show.
  // Returns true if successfully enabled.
  static Future<bool> setAutoBackupEnabled(bool enabled) async {
    if (enabled) {
      final permitted = await PhotoManager.requestPermissionExtend();
      if (!permitted.isAuth && !permitted.hasAccess) return false;
    }
    await _secureStorage.write(key: _autoBackupKey, value: enabled.toString());
    if (enabled) {
      await _ensureServiceAwake();
    }
    return true;
  }
}