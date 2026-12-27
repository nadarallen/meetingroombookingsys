import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../../core/network/api_client.dart';

class StorageService {
  StorageService({required ApiClient apiClient}) : _apiClient = apiClient;

  static const int maxImageBytes = 2 * 1024 * 1024;

  final ApiClient _apiClient;

  Future<String> uploadRoomImage({
    required String roomId,
    required Uint8List bytes,
    required String fileName,
  }) async {
    var payload = bytes;
    var contentType = _inferContentType(fileName);

    if (payload.length > maxImageBytes || contentType == null) {
      payload = _shrinkToFit(payload);
      contentType = 'image/jpeg';
    }

    final response = await _apiClient.putBytes(
      '/rooms/$roomId/image',
      bytes: payload,
      contentType: contentType,
    );

    final imageUrl = response?['imageUrl'] as String?;
    if (imageUrl == null || imageUrl.isEmpty) {
      throw const FormatException('Server did not return an imageUrl.');
    }
    return imageUrl;
  }

  Uint8List _shrinkToFit(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw const FormatException('Unsupported or corrupt image.');
    }

    var current = decoded;
    for (var quality = 85; quality >= 40; quality -= 15) {
      final encoded =
          Uint8List.fromList(img.encodeJpg(current, quality: quality));
      if (encoded.length <= maxImageBytes) {
        return encoded;
      }
      current = img.copyResize(
        current,
        width: (current.width * 0.75).round(),
      );
    }

    final fallback = Uint8List.fromList(img.encodeJpg(current, quality: 35));
    if (fallback.length > maxImageBytes) {
      throw const FormatException(
          'Image exceeds 2 MB limit after compression.');
    }
    return fallback;
  }

  String? _inferContentType(String fileName) {
    final extension = p.extension(fileName).toLowerCase();
    switch (extension) {
      case '.png':
        return 'image/png';
      case '.jpg':
      case '.jpeg':
        return 'image/jpeg';
      case '.webp':
        return 'image/webp';
      default:
        return null;
    }
  }
}
