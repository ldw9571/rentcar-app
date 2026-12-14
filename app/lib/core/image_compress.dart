import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';

/// 무료 플랜 용량(1GB)을 지키기 위한 업로드 전 압축 규칙 (설계서 "무료 플랜 안에서 운영하기")
class ImageCompressor {
  /// 차량 사진: 긴 변 1600px, WebP 품질 75 (장당 약 150KB)
  static Future<Uint8List> vehiclePhoto(Uint8List src) =>
      FlutterImageCompress.compressWithList(
        src,
        minWidth: 1600,
        minHeight: 1600,
        quality: 75,
        format: CompressFormat.webp,
      );

  /// 목록용 썸네일: 긴 변 400px (약 30KB)
  static Future<Uint8List> vehicleThumb(Uint8List src) =>
      FlutterImageCompress.compressWithList(
        src,
        minWidth: 400,
        minHeight: 400,
        quality: 70,
        format: CompressFormat.webp,
      );

  /// 고객 서명본: 긴 변 1600px JPEG. 장당 500KB를 넘으면 품질을 낮춰 다시 압축
  static Future<Uint8List> signedPage(Uint8List src, {int maxKb = 500}) async {
    var quality = 70;
    var out = await FlutterImageCompress.compressWithList(
      src,
      minWidth: 1600,
      minHeight: 1600,
      quality: quality,
      format: CompressFormat.jpeg,
    );
    while (out.lengthInBytes > maxKb * 1024 && quality > 30) {
      quality -= 15;
      out = await FlutterImageCompress.compressWithList(
        src,
        minWidth: 1400,
        minHeight: 1400,
        quality: quality,
        format: CompressFormat.jpeg,
      );
    }
    return out;
  }
}
