import 'dart:async';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:uuid/uuid.dart';
import '../main.dart';
import '../services/auth_service.dart';
import '../services/background_upload_service.dart';
import '../models/account.dart';
import 'dart:io';

class UploadScreen extends StatefulWidget {
  final int refreshTick;
  final VoidCallback? onUploadComplete;

  const UploadScreen({
    super.key,
    this.refreshTick = 0,
    this.onUploadComplete,
  });

  @override
  State<UploadScreen> createState() => _UploadScreenState();
}

class _UploadScreenState extends State<UploadScreen> {
  final _auth = AuthService();
  final _picker = ImagePicker();
  final _uuid = const Uuid();

  List<DriveAccount> _storageAccounts = [];
  List<UploadQueueItem> _queue = [];
  bool _loadingAccounts = true;
  StreamSubscription? _queueSub;
  StreamSubscription? _progressSub;

  @override
  void initState() {
    super.initState();
    _loadAccounts();
    _loadPersistedQueue();
    _listenToService();
  }

  @override
  void didUpdateWidget(covariant UploadScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick) {
      _loadAccounts();
      _loadPersistedQueue();
    }
  }

  @override
  void dispose() {
    _queueSub?.cancel();
    _progressSub?.cancel();
    super.dispose();
  }

  Future<void> _loadAccounts() async {
    final accounts = await _auth.getStorageAccounts();
    if (!mounted) return;
    setState(() {
      _storageAccounts = accounts;
      _loadingAccounts = false;
    });
  }

  Future<void> _loadPersistedQueue() async {
    final queue = await BackgroundUploadService.loadQueue();
    if (!mounted) return;
    setState(() => _queue = queue);
  }

  void _listenToService() {
    final service = FlutterBackgroundService();
    _queueSub = service.on('queueUpdate').listen((event) {
      if (event == null || !mounted) return;
      final list = (event['queue'] as List)
          .map((e) => UploadQueueItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final hadDone = list.any((item) => item.status == 'done');
      setState(() => _queue = list);
      if (hadDone) {
        widget.onUploadComplete?.call();
      }
    });
    _progressSub = service.on('itemProgress').listen((event) {
      if (event == null || !mounted) return;
      final id = event['id'];
      final progress = (event['progress'] as num).toDouble();
      setState(() {
        final idx = _queue.indexWhere((q) => q.id == id);
        if (idx != -1) _queue[idx].progress = progress;
      });
    });
  }

  DriveAccount? _pickBestAccount() {
    if (_storageAccounts.isEmpty) return null;
    return _storageAccounts.reduce((a, b) => a.freeBytes > b.freeBytes ? a : b);
  }

  Future<void> _pickImages() async {
    final files = await _picker.pickMultiImage();
    if (files.isEmpty) return;
    final items = <UploadQueueItem>[];
    for (final f in files) {
      final size = await File(f.path).length();
      final target = _pickBestAccount();
      if (target == null) continue;
      items.add(UploadQueueItem(
        id: _uuid.v4(),
        path: f.path,
        fileName: f.name,
        fileSize: size,
        mimeType: _getMimeType(f.name),
        targetEmail: target.email,
      ));
    }
    if (items.isEmpty) {
      _showError('No storage accounts available.');
      return;
    }
    await BackgroundUploadService.enqueue(items);
    await _loadPersistedQueue();
  }

  Future<void> _pickVideo() async {
    final file = await _picker.pickVideo(source: ImageSource.gallery);
    if (file == null) return;
    final size = await File(file.path).length();
    final target = _pickBestAccount();
    if (target == null) {
      _showError('No storage accounts available.');
      return;
    }
    final item = UploadQueueItem(
      id: _uuid.v4(),
      path: file.path,
      fileName: file.name,
      fileSize: size,
      mimeType: 'video/mp4',
      targetEmail: target.email,
    );
    await BackgroundUploadService.enqueue([item]);
    await _loadPersistedQueue();
  }

  Future<void> _cancelItem(UploadQueueItem item) async {
    if (item.status != 'waiting') {
      _showError('Already uploading — can\'t cancel mid-upload yet.');
      return;
    }
    await BackgroundUploadService.cancelWaitingItem(item.id);
    await _loadPersistedQueue();
  }

  String _getMimeType(String fileName) {
    final ext = fileName.split('.').last.toLowerCase();
    const map = {
      'jpg': 'image/jpeg',
      'jpeg': 'image/jpeg',
      'png': 'image/png',
      'gif': 'image/gif',
      'mp4': 'video/mp4',
      'mov': 'video/quicktime',
      'mp3': 'audio/mpeg',
      'pdf': 'application/pdf',
      'zip': 'application/zip',
    };
    return map[ext] ?? 'application/octet-stream';
  }

  void _showError(String msg) {
    final c = context.colors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: TextStyle(color: c.textPrimary)),
        backgroundColor: c.surface,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final canPop = Navigator.canPop(context);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: canPop
          ? AppBar(
              backgroundColor: c.bg,
              title: Text(
                'Upload Files',
                style: TextStyle(
                  color: c.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              leading: IconButton(
                icon: Icon(Icons.arrow_back_ios, color: c.textSecondary),
                onPressed: () => Navigator.pop(context),
              ),
            )
          : null,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!canPop) ...[
                Text(
                  'Upload',
                  style: TextStyle(
                    color: c.textPrimary,
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Routed automatically to the drive with most free space',
                  style: TextStyle(color: c.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 20),
              ],
              if (!_loadingAccounts) _buildRoutingCard(),
              const SizedBox(height: 20),
              _buildPickerButtons(),
              const SizedBox(height: 10),
              Text(
                'Uploads continue even if you close the app',
                style: TextStyle(color: c.textDim, fontSize: 11),
              ),
              const SizedBox(height: 18),
              if (_queue.isNotEmpty) ...[
                Text(
                  'QUEUE',
                  style: TextStyle(
                    color: c.textDim,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.9,
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView.builder(
                    itemCount: _queue.length,
                    itemBuilder: (ctx, i) => _buildQueueItem(_queue[i]),
                  ),
                ),
              ] else
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.cloud_upload_outlined,
                          color: c.textDim,
                          size: 48,
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Nothing uploading yet',
                          style: TextStyle(color: c.textSecondary, fontSize: 15),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Pick photos or videos above',
                          style: TextStyle(color: c.textDim, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPickerButtons() {
    final c = context.colors;
    return Row(
      children: [
        Expanded(
          child: GestureDetector(
            onTap: _pickImages,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 24),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: c.border),
              ),
              child: Column(
                children: [
                  Icon(Icons.photo_library_outlined, color: c.accent, size: 28),
                  const SizedBox(height: 10),
                  Text(
                    'Photos',
                    style: TextStyle(
                      color: c.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'From gallery',
                    style: TextStyle(color: c.textSecondary, fontSize: 11),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: GestureDetector(
            onTap: _pickVideo,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 24),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: c.border),
              ),
              child: Column(
                children: [
                  Icon(
                    Icons.video_library_outlined,
                    color: c.accentSecondary,
                    size: 28,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Videos',
                    style: TextStyle(
                      color: c.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'From gallery',
                    style: TextStyle(color: c.textSecondary, fontSize: 11),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRoutingCard() {
    final c = context.colors;
    final best = _pickBestAccount();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.accent.withOpacity(0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.accent.withOpacity(0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'AUTO-ROUTING',
            style: TextStyle(
              color: c.accent,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.7,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: _storageAccounts.asMap().entries.map((e) {
              final isNext = e.value.email == best?.email;
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: isNext ? c.accent : c.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: isNext ? null : Border.all(color: c.border),
                ),
                child: Text(
                  'acc${e.key + 1} · ${_formatBytes(e.value.freeBytes)} free',
                  style: TextStyle(
                    color: isNext ? Colors.white : c.textSecondary,
                    fontSize: 11,
                    fontWeight: isNext ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildQueueItem(UploadQueueItem item) {
    final c = context.colors;
    Color statusColor;
    String statusText;
    switch (item.status) {
      case 'waiting':
        statusColor = c.textSecondary;
        statusText = 'Waiting…';
        break;
      case 'uploading':
        statusColor = c.accent;
        statusText = 'Uploading → ${item.targetEmail.split('@').first}';
        break;
      case 'done':
        statusColor = c.success;
        statusText = '✓ Uploaded to ${item.targetEmail.split('@').first}';
        break;
      case 'failed':
        statusColor = c.danger;
        statusText = 'Failed — try again';
        break;
      case 'cancelled':
        statusColor = c.textDim;
        statusText = 'Cancelled';
        break;
      default:
        statusColor = c.textSecondary;
        statusText = item.status;
    }

    final canCancel = item.status == 'waiting';

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: item.status == 'cancelled' ? c.border.withOpacity(0.4) : c.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.fileName,
                  style: TextStyle(
                    color: item.status == 'cancelled' ? c.textDim : c.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    decoration: item.status == 'cancelled'
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _formatBytes(item.fileSize),
                style: TextStyle(color: c.textSecondary, fontSize: 11),
              ),
              if (canCancel) ...[
                const SizedBox(width: 10),
                GestureDetector(
                  onTap: () => _cancelItem(item),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: c.dangerSurface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: c.dangerBorder),
                    ),
                    child: Text(
                      'Cancel',
                      style: TextStyle(
                        color: c.danger,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: item.status == 'cancelled' ? 0 : item.progress,
              backgroundColor: c.surfaceAlt,
              valueColor: AlwaysStoppedAnimation<Color>(
                item.status == 'done'
                    ? c.success
                    : item.status == 'cancelled'
                        ? c.textDim
                        : c.accent,
              ),
              minHeight: 3,
            ),
          ),
          const SizedBox(height: 6),
          Text(statusText, style: TextStyle(color: statusColor, fontSize: 11)),
        ],
      ),
    );
  }
}