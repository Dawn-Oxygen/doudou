import 'gallery_saver_stub.dart' if (dart.library.io) 'gallery_saver_io.dart'
as impl;

/// 平台相册可写性：仅 Android / iOS；Web 与桌面沿用文件下载目录。
bool get gallerySaveSupported => impl.gallerySaveSupported;

/// 把已下载的文件写入系统相册，返回是否成功；失败不抛异常。
Future<bool> saveToGallery(String filePath, {required bool isVideo}) =>
    impl.saveToGallery(filePath, isVideo: isVideo);

enum GalleryMediaType { image, video }

/// 按扩展名判断文件能否进相册；不支持返回 null（跳过相册写入）。
GalleryMediaType? galleryMediaType(String fileName) {
  final dot = fileName.lastIndexOf('.');
  final ext = dot < 0 ? '' : fileName.substring(dot + 1).toLowerCase();
  switch (ext) {
    case 'mp4':
    case 'mov':
    case 'm4v':
    case 'webm':
    case 'mkv':
      return GalleryMediaType.video;
    case 'jpg':
    case 'jpeg':
    case 'png':
    case 'webp':
    case 'heic':
      return GalleryMediaType.image;
    default:
      return null;
  }
}
