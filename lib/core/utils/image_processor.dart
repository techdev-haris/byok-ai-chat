import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/ai_chat_request.dart';

/// Result returned after compressing and persisting a picked image and its
/// square thumbnail into local app storage.
@immutable
class ProcessedImageResult {
  const ProcessedImageResult({
    required this.localPath,
    required this.thumbnailPath,
    required this.mimeType,
    required this.sizeBytes,
    required this.width,
    required this.height,
  });

  final String localPath;
  final String thumbnailPath;
  final String mimeType;
  final int sizeBytes;
  final int width;
  final int height;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is ProcessedImageResult &&
        other.localPath == localPath &&
        other.thumbnailPath == thumbnailPath &&
        other.mimeType == mimeType &&
        other.sizeBytes == sizeBytes &&
        other.width == width &&
        other.height == height;
  }

  @override
  int get hashCode => Object.hash(
        localPath,
        thumbnailPath,
        mimeType,
        sizeBytes,
        width,
        height,
      );

  @override
  String toString() {
    return 'ProcessedImageResult('
        'localPath: $localPath, '
        'thumbnailPath: $thumbnailPath, '
        'mimeType: $mimeType, '
        'sizeBytes: $sizeBytes, '
        'width: $width, '
        'height: $height'
        ')';
  }
}

/// Exception thrown when an image cannot be decoded, compressed, encoded,
/// or persisted to local storage.
class ImageProcessingException implements Exception {
  const ImageProcessingException(
    this.message, {
    this.cause,
  });

  final String message;
  final Object? cause;

  @override
  String toString() {
    if (cause == null) {
      return 'ImageProcessingException: $message';
    }
    return 'ImageProcessingException: $message (cause: $cause)';
  }
}

/// Compresses, thumbnails, persists, and Base64-encodes images for multimodal
/// AI chat attachments.
class ImageProcessor {
  const ImageProcessor({Uuid uuid = const Uuid()}) : _uuid = uuid;

  /// Default maximum width or height in pixels for compressed chat images.
  static const int defaultMaxDimension = 1536;

  /// Default initial JPEG encoding quality (0-100).
  static const int defaultJpegQuality = 82;

  /// Square edge length in pixels for generated thumbnails.
  static const int thumbnailSize = 240;

  /// Maximum allowed raw byte size before Base64 encoding (4 MB).
  static const int maxPayloadBytes = 4 * 1024 * 1024;

  static const String _chatImagesDirectoryName = 'chat_images';
  static const String _jpegMimeType = 'image/jpeg';

  final Uuid _uuid;

  /// Decodes [sourceFile], normalizes EXIF orientation, resizes to fit within
  /// [maxDimension], compresses to JPEG within [maxPayloadBytes], generates a
  /// square thumbnail, and saves both files under `<appDocumentsDir>/chat_images/`.
  Future<ProcessedImageResult> compressAndPersistImage(
    File sourceFile, {
    int maxDimension = defaultMaxDimension,
    int jpegQuality = defaultJpegQuality,
  }) async {
    if (maxDimension <= 0) {
      throw const ImageProcessingException(
        'maxDimension must be greater than zero.',
      );
    }

    if (!await sourceFile.exists()) {
      throw ImageProcessingException(
        'Source image file does not exist: ${sourceFile.path}',
      );
    }

    final Uint8List sourceBytes;
    try {
      sourceBytes = await sourceFile.readAsBytes();
    } catch (error) {
      throw ImageProcessingException(
        'Failed to read source image file.',
        cause: error,
      );
    }

    if (sourceBytes.isEmpty) {
      throw const ImageProcessingException('Source image file is empty.');
    }

    final _ProcessedImagePayload processed;
    try {
      processed = await compute<_ImageProcessParams, _ProcessedImagePayload>(
        _processImageInIsolate,
        _ImageProcessParams(
          sourceBytes: sourceBytes,
          maxDimension: maxDimension,
          jpegQuality: jpegQuality.clamp(10, 100),
          thumbnailSize: thumbnailSize,
          maxPayloadBytes: maxPayloadBytes,
        ),
      );
    } on ImageProcessingException {
      rethrow;
    } catch (error) {
      throw ImageProcessingException(
        'Failed to process image.',
        cause: error,
      );
    }

    try {
      final Directory documentsDir = await getApplicationDocumentsDirectory();
      final Directory imagesDir = Directory(
        p.join(documentsDir.path, _chatImagesDirectoryName),
      );
      if (!await imagesDir.exists()) {
        await imagesDir.create(recursive: true);
      }

      final String imageId = _uuid.v4();
      final String localPath = p.join(imagesDir.path, '$imageId.jpg');
      final String thumbnailPath = p.join(
        imagesDir.path,
        '${imageId}_thumb.jpg',
      );

      await File(localPath).writeAsBytes(processed.imageBytes, flush: true);
      await File(thumbnailPath).writeAsBytes(
        processed.thumbnailBytes,
        flush: true,
      );

      return ProcessedImageResult(
        localPath: localPath,
        thumbnailPath: thumbnailPath,
        mimeType: _jpegMimeType,
        sizeBytes: processed.imageBytes.lengthInBytes,
        width: processed.width,
        height: processed.height,
      );
    } catch (error) {
      throw ImageProcessingException(
        'Failed to persist processed image files.',
        cause: error,
      );
    }
  }

  /// Reads the local image at [localPath], re-compressing it in a background
  /// isolate if it exceeds [maxPayloadBytes], and returns a Base64-encoded
  /// [AiImageAttachment].
  Future<AiImageAttachment> encodeFileToAttachment(
    String localPath, {
    String mimeType = _jpegMimeType,
    int maxDimension = defaultMaxDimension,
    int jpegQuality = defaultJpegQuality,
  }) async {
    if (maxDimension <= 0) {
      throw const ImageProcessingException(
        'maxDimension must be greater than zero.',
      );
    }

    final File file = File(localPath);
    if (!await file.exists()) {
      throw ImageProcessingException(
        'Image file does not exist: $localPath',
      );
    }

    Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (error) {
      throw ImageProcessingException(
        'Failed to read image file for attachment encoding.',
        cause: error,
      );
    }

    if (bytes.isEmpty) {
      throw ImageProcessingException('Image file is empty: $localPath');
    }

    String resolvedMimeType = mimeType;
    if (bytes.lengthInBytes > maxPayloadBytes) {
      try {
        bytes = await compute<_CompressBytesParams, Uint8List>(
          _compressBytesInIsolate,
          _CompressBytesParams(
            sourceBytes: bytes,
            maxDimension: maxDimension,
            jpegQuality: jpegQuality.clamp(10, 100),
            maxPayloadBytes: maxPayloadBytes,
          ),
        );
        resolvedMimeType = _jpegMimeType;
      } on ImageProcessingException {
        rethrow;
      } catch (error) {
        throw ImageProcessingException(
          'Failed to compress image before Base64 encoding.',
          cause: error,
        );
      }
    }

    return AiImageAttachment(
      mimeType: resolvedMimeType,
      base64Data: base64Encode(bytes),
    );
  }

  /// Safely removes persisted image and optional thumbnail files if they exist.
  Future<void> deleteLocalImageFiles({
    required String localPath,
    String? thumbnailPath,
  }) async {
    await _deleteFileIfExists(localPath);
    if (thumbnailPath != null &&
        thumbnailPath.isNotEmpty &&
        thumbnailPath != localPath) {
      await _deleteFileIfExists(thumbnailPath);
    }
  }

  Future<void> _deleteFileIfExists(String filePath) async {
    if (filePath.isEmpty) {
      return;
    }
    try {
      final File file = File(filePath);
      if (await file.exists()) {
        await file.delete();
      }
    } on FileSystemException {
      // Ignore concurrent deletion or missing-file races during cleanup.
    }
  }
}

/// Riverpod provider exposing the [ImageProcessor] utility.
final Provider<ImageProcessor> imageProcessorProvider =
    Provider<ImageProcessor>((ref) => const ImageProcessor());

class _ImageProcessParams {
  const _ImageProcessParams({
    required this.sourceBytes,
    required this.maxDimension,
    required this.jpegQuality,
    required this.thumbnailSize,
    required this.maxPayloadBytes,
  });

  final Uint8List sourceBytes;
  final int maxDimension;
  final int jpegQuality;
  final int thumbnailSize;
  final int maxPayloadBytes;
}

class _CompressBytesParams {
  const _CompressBytesParams({
    required this.sourceBytes,
    required this.maxDimension,
    required this.jpegQuality,
    required this.maxPayloadBytes,
  });

  final Uint8List sourceBytes;
  final int maxDimension;
  final int jpegQuality;
  final int maxPayloadBytes;
}

class _ProcessedImagePayload {
  const _ProcessedImagePayload({
    required this.imageBytes,
    required this.thumbnailBytes,
    required this.width,
    required this.height,
  });

  final Uint8List imageBytes;
  final Uint8List thumbnailBytes;
  final int width;
  final int height;
}

class _CompressedImageData {
  const _CompressedImageData({
    required this.bytes,
    required this.width,
    required this.height,
  });

  final Uint8List bytes;
  final int width;
  final int height;
}

_ProcessedImagePayload _processImageInIsolate(_ImageProcessParams params) {
  final img.Image? decoded = img.decodeImage(params.sourceBytes);
  if (decoded == null) {
    throw const ImageProcessingException('Unsupported or corrupted image.');
  }

  final img.Image oriented = img.bakeOrientation(decoded);
  final _CompressedImageData compressed = _resizeAndEncodeJpeg(
    oriented,
    maxDimension: params.maxDimension,
    initialQuality: params.jpegQuality,
    maxPayloadBytes: params.maxPayloadBytes,
  );

  final img.Image thumbnail = img.copyResizeCropSquare(
    oriented,
    size: params.thumbnailSize,
    interpolation: img.Interpolation.linear,
  );
  final Uint8List thumbnailBytes = Uint8List.fromList(
    img.encodeJpg(thumbnail, quality: 75),
  );

  return _ProcessedImagePayload(
    imageBytes: compressed.bytes,
    thumbnailBytes: thumbnailBytes,
    width: compressed.width,
    height: compressed.height,
  );
}

Uint8List _compressBytesInIsolate(_CompressBytesParams params) {
  final img.Image? decoded = img.decodeImage(params.sourceBytes);
  if (decoded == null) {
    throw const ImageProcessingException('Unsupported or corrupted image.');
  }

  final img.Image oriented = img.bakeOrientation(decoded);
  final _CompressedImageData compressed = _resizeAndEncodeJpeg(
    oriented,
    maxDimension: params.maxDimension,
    initialQuality: params.jpegQuality,
    maxPayloadBytes: params.maxPayloadBytes,
  );
  return compressed.bytes;
}

_CompressedImageData _resizeAndEncodeJpeg(
  img.Image oriented, {
  required int maxDimension,
  required int initialQuality,
  required int maxPayloadBytes,
}) {
  img.Image working = _resizeToMaxDimension(oriented, maxDimension);
  int quality = initialQuality.clamp(10, 100);
  Uint8List encoded = Uint8List.fromList(
    img.encodeJpg(working, quality: quality),
  );

  while (encoded.lengthInBytes > maxPayloadBytes && quality > 25) {
    quality = (quality - 15).clamp(25, 100);
    encoded = Uint8List.fromList(img.encodeJpg(working, quality: quality));
  }

  while (encoded.lengthInBytes > maxPayloadBytes) {
    final int longestSide =
        working.width >= working.height ? working.width : working.height;
    if (longestSide <= 320) {
      break;
    }
    final int nextMaxDimension = (longestSide * 0.75).round().clamp(
          320,
          longestSide - 1,
        );
    working = _resizeToMaxDimension(working, nextMaxDimension);
    encoded = Uint8List.fromList(img.encodeJpg(working, quality: 60));
  }

  if (encoded.lengthInBytes > maxPayloadBytes) {
    throw const ImageProcessingException(
      'Image exceeds maximum allowed payload size even after compression.',
    );
  }

  return _CompressedImageData(
    bytes: encoded,
    width: working.width,
    height: working.height,
  );
}

img.Image _resizeToMaxDimension(img.Image source, int maxDimension) {
  if (source.width <= maxDimension && source.height <= maxDimension) {
    return source;
  }

  if (source.width >= source.height) {
    return img.copyResize(
      source,
      width: maxDimension,
      interpolation: img.Interpolation.linear,
    );
  }

  return img.copyResize(
    source,
    height: maxDimension,
    interpolation: img.Interpolation.linear,
  );
}
