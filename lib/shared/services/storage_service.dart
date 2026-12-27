import 'dart:typed_data';

import 'package:image/image.dart' as img;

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
    var contentType = _inferContentType(payload);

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

  String? _inferContentType(Uint8List bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return 'image/png';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    return null;
  }
}
