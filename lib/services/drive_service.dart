import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;
import 'dart:async';

class DriveService {

  // Get Drive API from raw auth headers — no GoogleSignInAccount needed
  drive.DriveApi getDriveApiFromHeaders(Map<String, String> headers) {
    final client = _AuthenticatedClient(headers);
    return drive.DriveApi(client);
  }

  // Upload a file using stored auth headers
  Future<String?> uploadFileWithHeaders({
    required Map<String, String> authHeaders,
    required String fileName,
    required String mimeType,
    required Stream<List<int>> fileStream,
    required int fileSize,
    Function(double)? onProgress,
  }) async {
    try {
      final api = getDriveApiFromHeaders(authHeaders);
      final driveFile = drive.File()..name = fileName;
      final media = drive.Media(
        _ProgressStream(stream: fileStream, total: fileSize, onProgress: onProgress),
        fileSize,
        contentType: mimeType,
      );
      final result = await api.files.create(driveFile, uploadMedia: media);
      return result.id;
    } catch (e) {
      print('Upload error: $e');
      return null;
    }
  }

  // Read index file using stored auth headers
  Future<drive.DriveApi?> getDriveApiForEmail(Map<String, String> headers) async {
    try {
      return getDriveApiFromHeaders(headers);
    } catch (e) {
      print('Drive API error: $e');
      return null;
    }
  }

  // Permanently delete a file from Drive
  Future<bool> deleteFile(String driveFileId, Map<String, String> headers) async {
    try {
      final api = getDriveApiFromHeaders(headers);
      await api.files.delete(driveFileId);
      return true;
    } catch (e) {
      print('Delete error: $e');
      return false;
    }
  }

  // Get the real storage quota (used + total bytes) for an account
  Future<Map<String, int>?> getStorageQuota(Map<String, String> headers) async {
    try {
      final api = getDriveApiFromHeaders(headers);
      final about = await api.about.get($fields: 'storageQuota');
      final quota = about.storageQuota;
      if (quota == null) return null;
      return {
        'used': int.tryParse(quota.usage ?? '0') ?? 0,
        'total': int.tryParse(quota.limit ?? '0') ?? 15 * 1024 * 1024 * 1024,
      };
    } catch (e) {
      print('Quota error: $e');
      return null;
    }
  }

  // List every image/video in this account's Drive, regardless of who uploaded it.
  // Requires drive.readonly scope. Paginated, capped at 2000 files for safety.
  Future<List<Map<String, dynamic>>> listMediaFiles(Map<String, String> headers) async {
    final results = <Map<String, dynamic>>[];
    try {
      final api = getDriveApiFromHeaders(headers);
      String? pageToken;
      do {
        final result = await api.files.list(
          q: "(mimeType contains 'image/' or mimeType contains 'video/') and trashed = false",
          spaces: 'drive',
          $fields: 'nextPageToken, files(id,name,mimeType,size,createdTime,imageMediaMetadata/time)',
          pageSize: 200,
          pageToken: pageToken,
        );
        for (final f in result.files ?? <drive.File>[]) {
          results.add({
            'id': f.id,
            'name': f.name,
            'mimeType': f.mimeType,
            'size': f.size,
            'createdTime': f.createdTime?.toIso8601String(),
            'takenAt': f.imageMediaMetadata?.time,
          });
        }
        pageToken = result.nextPageToken;
      } while (pageToken != null && results.length < 2000);
    } catch (e) {
      print('List media error: $e');
    }
    return results;
  }
}

class _AuthenticatedClient extends http.BaseClient {
  final Map<String, String> _headers;
  final http.Client _client = http.Client();

  _AuthenticatedClient(this._headers);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers.addAll(_headers);
    return _client.send(request);
  }
}

class _ProgressStream extends Stream<List<int>> {
  final Stream<List<int>> stream;
  final int total;
  final Function(double)? onProgress;
  int _sent = 0;

  _ProgressStream({required this.stream, required this.total, this.onProgress});

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return stream.listen(
      (chunk) {
        _sent += chunk.length;
        onProgress?.call(_sent / total);
        onData?.call(chunk);
      },
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}