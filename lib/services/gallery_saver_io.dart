import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 与 MainActivity.kt / AppDelegate.swift 中注册的通道名保持一致。
@visibleForTesting
const MethodChannel galleryChannel = MethodChannel('doudou/gallery');

/// 平台是否支持写入系统相册（仅 Android / iOS）。
bool get gallerySaveSupported => Platform.isAndroid || Platform.isIOS;

/// 保存到系统相册；仅 Android / iOS 生效，其他平台恒为 false。
Future<bool> saveToGallery(String filePath, {required bool isVideo}) {
  if (!gallerySaveSupported) return Future.value(false);
  return saveToGalleryViaChannel(filePath, isVideo: isVideo);
}

/// 直接调平台通道，不做平台判断，便于测试桩替换。
@visibleForTesting
Future<bool> saveToGalleryViaChannel(
  String filePath, {
  required bool isVideo,
}) async {
  try {
    final ok = await galleryChannel.invokeMethod<bool>('save', <String, dynamic>{
      'path': filePath,
      'isVideo': isVideo,
    });
    return ok ?? false;
  } on MissingPluginException {
    // 平台未注册通道（桌面端 / 测试环境）：静默跳过。
    return false;
  } on PlatformException {
    // 权限被拒或写入失败：保留原文件，UI 沿用普通文件保存的提示。
    return false;
  }
}
