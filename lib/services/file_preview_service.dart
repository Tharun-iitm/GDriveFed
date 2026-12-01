import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:googleapis/drive/v3.dart' as drive;
import 'drive_service.dart';

class FilePreviewService {
  final _driveService = DriveService();

  Future<Uint8List?> getThumbnail(String driveFileId, Map<String, String> headers) async {
    try {
      final api = _driveService.getDriveApiFromHeaders(headers);
      final file = await api.files.get(
        driveFileId,
        $fields: 'thumbnailLink',
      ) as drive.File;

      final link = file.thumbnailLink;
      if (link == null) return null;

      final resp = await http.get(Uri.parse(link), headers: headers);
      if (resp.statusCode == 200) return resp.bodyBytes;
      return null;
    } catch (e) {
      print('Thumbnail fetch error: $e');
      return null;
    }
  }

  Future<Uint8List?> downloadFile(String driveFileId, Map<String, String> headers) async {
    try {
      final api = _driveService.getDriveApiFromHeaders(headers);
      final media = await api.files.get(
        driveFileId,
        downloadOptions: drive.DownloadOptions.fullMedia,
      ) as drive.Media;

      final bytes = <int>[];
      await for (final chunk in media.stream) {
        bytes.addAll(chunk);
      }
      return Uint8List.fromList(bytes);
    } catch (e) {
      print('Download error: $e');
      return null;
    }
  }
}