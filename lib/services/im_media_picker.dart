import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// 私信附件类型。
enum ImMediaKind { image, video }

/// 选择到的媒体文件。
class PickedImMedia {
  const PickedImMedia({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
}

typedef ImMediaPicker = Future<PickedImMedia?> Function(ImMediaKind kind);

/// 从系统文件选择器 / 浏览器文件输入选择一张图片或一段视频。
Future<PickedImMedia?> pickImMedia(ImMediaKind kind) async {
  final file = await FilePicker.pickFile(
    type: kind == ImMediaKind.image ? FileType.image : FileType.video,
  );
  if (file == null) return null;
  final bytes = await file.readAsBytes();
  if (bytes.isEmpty) return null;
  return PickedImMedia(name: file.name, bytes: bytes);
}
