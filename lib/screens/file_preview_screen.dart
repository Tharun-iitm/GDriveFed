import 'dart:typed_data';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:gal/gal.dart';
import '../main.dart';
import '../services/index_service.dart';
import '../services/file_preview_service.dart';
import '../services/auth_service.dart';
import '../services/drive_service.dart';

class FilePreviewScreen extends StatefulWidget {
  final FileEntry file;
  const FilePreviewScreen({super.key, required this.file});

  @override
  State<FilePreviewScreen> createState() => _FilePreviewScreenState();
}

class _FilePreviewScreenState extends State<FilePreviewScreen> {
  final _auth = AuthService();
  final _preview = FilePreviewService();
  final _drive = DriveService();
  final _index = IndexService();
  bool _deleting = false;

  Uint8List? _imageBytes;
  bool _loadingImage = false;
  bool _downloading = false;

  @override
  void initState() {
    super.initState();
    if (widget.file.isImage) _loadFullImage();
  }

  Future<void> _loadFullImage() async {
    setState(() => _loadingImage = true);
    final headers = await _auth.getAuthHeaders(widget.file.storedIn);
    if (headers == null) {
      setState(() => _loadingImage = false);
      return;
    }
    final bytes = await _preview.downloadFile(widget.file.driveFileId, headers);
    if (!mounted) return;
    setState(() {
      _imageBytes = bytes;
      _loadingImage = false;
    });
  }

  Future<void> _confirmDelete() async {
    final c = context.colors;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: c.border),
        ),
        title: Text('Delete this file?', style: TextStyle(color: c.textPrimary)),
        content: Text(
          'This permanently deletes "${widget.file.name}" from ${widget.file.storedIn}. This cannot be undone.',
          style: TextStyle(color: c.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: c.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Delete', style: TextStyle(color: c.danger)),
          ),
        ],
      ),
    );
    if (confirm == true) await _deleteFile();
  }

  Future<void> _deleteFile() async {
    setState(() => _deleting = true);
    try {
      final storageHeaders = await _auth.getAuthHeaders(widget.file.storedIn);
      if (storageHeaders == null) {
        _showError('Could not authenticate to delete.');
        setState(() => _deleting = false);
        return;
      }
      final deleted = await _drive.deleteFile(widget.file.driveFileId, storageHeaders);
      if (!deleted) {
        _showError('Delete failed — file may already be removed.');
      }

      final master = await _auth.getMasterAccount();
      if (master != null) {
        final masterHeaders = await _auth.getAuthHeaders(master.email);
        if (masterHeaders != null) {
          await _index.removeFileEntry(
            masterHeaders: masterHeaders,
            fileEntryId: widget.file.id,
          );
        }
      }

      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      setState(() => _deleting = false);
      _showError('Delete failed: $e');
    }
  }

  Future<void> _downloadAndShare() async {
    setState(() => _downloading = true);
    try {
      Uint8List? bytes = _imageBytes;
      if (bytes == null) {
        final headers = await _auth.getAuthHeaders(widget.file.storedIn);
        if (headers == null) {
          _showError('Could not authenticate to download.');
          setState(() => _downloading = false);
          return;
        }
        bytes = await _preview.downloadFile(widget.file.driveFileId, headers);
      }
      if (bytes == null) {
        _showError('Download failed.');
        setState(() => _downloading = false);
        return;
      }

      final dir = await getTemporaryDirectory();
      final path = '${dir.path}/${widget.file.name}';
      final localFile = File(path);
      await localFile.writeAsBytes(bytes);

      if (widget.file.isImage) {
        await Gal.putImage(path, album: 'GDriveFed');
        if (!mounted) return;
        setState(() => _downloading = false);
        _showSuccess('Saved to gallery');
      } else if (widget.file.isVideo) {
        await Gal.putVideo(path, album: 'GDriveFed');
        if (!mounted) return;
        setState(() => _downloading = false);
        _showSuccess('Saved to gallery');
      } else {
        if (!mounted) return;
        setState(() => _downloading = false);
        await Share.shareXFiles([XFile(path)], text: widget.file.name);
      }
    } catch (e) {
      setState(() => _downloading = false);
      _showError('Download failed: $e');
    }
  }

  void _showSuccess(String msg) {
    final c = context.colors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(color: Colors.white)),
        backgroundColor: c.success,
        behavior: SnackBarBehavior.floating,
      ),
    );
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
    final file = widget.file;
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.bg,
        title: Text(
          file.name,
          style: TextStyle(
            color: c.textPrimary,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
          overflow: TextOverflow.ellipsis,
        ),
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios, color: c.textSecondary),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: _deleting
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: c.danger,
                    ),
                  )
                : Icon(Icons.delete_outline, color: c.danger),
            onPressed: _deleting ? null : _confirmDelete,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: file.isImage
                    ? (_loadingImage
                        ? CircularProgressIndicator(color: c.accent)
                        : _imageBytes != null
                            ? InteractiveViewer(
                                child: Image.memory(
                                  _imageBytes!,
                                  fit: BoxFit.contain,
                                ),
                              )
                            : Icon(
                                Icons.broken_image_outlined,
                                color: c.textDim,
                                size: 64,
                              ))
                    : Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              file.isVideo
                                  ? Icons.play_circle_outline
                                  : file.isAudio
                                      ? Icons.audiotrack_outlined
                                      : Icons.insert_drive_file_outlined,
                              color: c.textSecondary,
                              size: 72,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              file.name,
                              style: TextStyle(
                                color: c.textPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Preview not available — download to view',
                              style: TextStyle(
                                color: c.textSecondary,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
            ),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: c.surface,
                border: Border(top: BorderSide(color: c.border)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _formatBytes(file.sizeBytes),
                          style: TextStyle(
                            color: c.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Stored in ${file.storedIn.split('@').first}',
                          style: TextStyle(color: c.textSecondary, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  GestureDetector(
                    onTap: _downloading ? null : _downloadAndShare,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: c.accent,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: _downloading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.download_outlined,
                                  color: Colors.white,
                                  size: 18,
                                ),
                                SizedBox(width: 8),
                                Text(
                                  'Download',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}