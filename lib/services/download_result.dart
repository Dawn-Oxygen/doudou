/// 保存媒体的结果说明。
class DownloadResult {
  const DownloadResult({
    required this.location,
    this.openedExternally = false,
    this.savedToGallery = false,
  });

  /// 本地文件路径，或浏览器打开时的地址。
  final String location;

  /// Web 端没有本地文件系统，只能交给浏览器处理。
  final bool openedExternally;

  /// Android / iOS 上文件已写入系统相册（此时本地源文件已被清理）。
  final bool savedToGallery;
}
