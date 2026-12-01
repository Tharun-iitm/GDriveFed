import 'dart:convert';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:uuid/uuid.dart';
import 'drive_service.dart';

class FileEntry {
  final String id;
  final String name;
  final String mimeType;
  final int sizeBytes;
  final String uploadedAt;
  final String folder;
  final String storedIn;
  final String driveFileId;
  // EXIF capture date, format "YYYY:MM:DD HH:MM:SS" — null if unavailable
  // (videos and photos without EXIF data don't have this from Drive's API).
  final String? takenAt;

  FileEntry({
    required this.id,
    required this.name,
    required this.mimeType,
    required this.sizeBytes,
    required this.uploadedAt,
    required this.folder,
    required this.storedIn,
    required this.driveFileId,
    this.takenAt,
  });

  // Parsed upload date (ISO 8601 from Drive's createdTime)
  DateTime get uploadedDateTime =>
      DateTime.tryParse(uploadedAt) ?? DateTime.fromMillisecondsSinceEpoch(0);

  // Parsed capture date (EXIF format "YYYY:MM:DD HH:MM:SS") — falls back
  // to upload date when there's no EXIF data (e.g. videos, screenshots).
  DateTime get takenDateTime => _parseExifDate(takenAt) ?? uploadedDateTime;

  static DateTime? _parseExifDate(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final parts = raw.split(' ');
      if (parts.length != 2) return null;
      final d = parts[0].split(':');
      final t = parts[1].split(':');
      if (d.length != 3 || t.length != 3) return null;
      return DateTime(
        int.parse(d[0]), int.parse(d[1]), int.parse(d[2]),
        int.parse(t[0]), int.parse(t[1]), int.parse(t[2]),
      );
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> toJson() => {
    'id': id, 'name': name, 'mimeType': mimeType,
    'sizeBytes': sizeBytes, 'uploadedAt': uploadedAt,
    'folder': folder, 'storedIn': storedIn, 'driveFileId': driveFileId,
    'takenAt': takenAt,
  };

  factory FileEntry.fromJson(Map<String, dynamic> j) => FileEntry(
    id: j['id'], name: j['name'],
    mimeType: j['mimeType'] ?? '',
    sizeBytes: j['sizeBytes'] ?? 0,
    uploadedAt: j['uploadedAt'] ?? '',
    folder: j['folder'] ?? '/',
    storedIn: j['storedIn'],
    driveFileId: j['driveFileId'],
    takenAt: j['takenAt'],
  );

  bool get isImage => mimeType.startsWith('image/');
  bool get isVideo => mimeType.startsWith('video/');
  bool get isAudio => mimeType.startsWith('audio/');
  bool get isDocument => !isImage && !isVideo && !isAudio;
  String get extension => name.contains('.') ? name.split('.').last.toUpperCase() : '?';
}

class IndexService {
  static const _indexFileName = 'gdrivefed_index.json';
  final _driveService = DriveService();
  final _uuid = const Uuid();

  // Add entry using master's stored auth headers
  Future<void> addFileEntry({
    required Map<String, String> masterHeaders,
    required String fileName,
    required String mimeType,
    required int sizeBytes,
    required String storedIn,
    required String driveFileId,
    String folder = '/',
  }) async {
    final entries = await readIndex(masterHeaders);
    entries.add(FileEntry(
      id: _uuid.v4(),
      name: fileName,
      mimeType: mimeType,
      sizeBytes: sizeBytes,
      uploadedAt: DateTime.now().toIso8601String(),
      folder: folder,
      storedIn: storedIn,
      driveFileId: driveFileId,
    ));
    await _writeIndex(masterHeaders, entries);
  }

  // Read index using master's stored auth headers
  Future<List<FileEntry>> readIndex(Map<String, String> masterHeaders) async {
    try {
      final api = _driveService.getDriveApiFromHeaders(masterHeaders);

      final result = await api.files.list(
        spaces: 'appDataFolder',
        q: "name='$_indexFileName' and trashed=false",
        $fields: 'files(id,name)',
      );

      if (result.files == null || result.files!.isEmpty) return [];

      final fileId = result.files!.first.id!;
      final media = await api.files.get(
        fileId,
        downloadOptions: drive.DownloadOptions.fullMedia,
      ) as drive.Media;

      final bytes = <int>[];
      await for (final chunk in media.stream) {
        bytes.addAll(chunk);
      }

      final json = jsonDecode(utf8.decode(bytes)) as List;
      return json.map((e) => FileEntry.fromJson(e)).toList();
    } catch (e) {
      print('Read index error: $e');
      return [];
    }
  }

  Future<void> _writeIndex(
    Map<String, String> masterHeaders,
    List<FileEntry> entries,
  ) async {
    try {
      final api = _driveService.getDriveApiFromHeaders(masterHeaders);
      final content = jsonEncode(entries.map((e) => e.toJson()).toList());
      final bytes = utf8.encode(content);
      final media = drive.Media(
        Stream.value(bytes), bytes.length,
        contentType: 'application/json',
      );

      final result = await api.files.list(
        spaces: 'appDataFolder',
        q: "name='$_indexFileName' and trashed=false",
        $fields: 'files(id)',
      );

      if (result.files != null && result.files!.isNotEmpty) {
        await api.files.update(
          drive.File(), result.files!.first.id!,
          uploadMedia: media,
        );
      } else {
        final file = drive.File()
          ..name = _indexFileName
          ..parents = ['appDataFolder'];
        await api.files.create(file, uploadMedia: media);
      }
    } catch (e) {
      print('Write index error: $e');
    }
  }

  // Remove one entry from the index (does not touch the actual Drive file)
  Future<void> removeFileEntry({
    required Map<String, String> masterHeaders,
    required String fileEntryId,
  }) async {
    final entries = await readIndex(masterHeaders);
    entries.removeWhere((e) => e.id == fileEntryId);
    await _writeIndex(masterHeaders, entries);
  }

  // Remove multiple entries in a single read/write — use for bulk delete
  Future<void> removeFileEntries({
    required Map<String, String> masterHeaders,
    required Set<String> fileEntryIds,
  }) async {
    final entries = await readIndex(masterHeaders);
    entries.removeWhere((e) => fileEntryIds.contains(e.id));
    await _writeIndex(masterHeaders, entries);
  }
}