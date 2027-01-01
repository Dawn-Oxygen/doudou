/// Web / 桌面端没有系统相册，恒为不可用。
bool get gallerySaveSupported => false;

Future<bool> saveToGallery(String filePath, {required bool isVideo}) async =>
    false;
