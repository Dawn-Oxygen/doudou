import Flutter
import UIKit
import Photos

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let galleryRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "GallerySaver"
    ) {
      GallerySaver.register(with: galleryRegistrar)
    }
  }
}

/// 把下载完成的图片 / 视频写入系统照片库（对应 Dart 端 doudou/gallery 通道）。
private final class GallerySaver: NSObject {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "doudou/gallery",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "save",
        let arguments = call.arguments as? [String: Any],
        let path = arguments["path"] as? String,
        let isVideo = arguments["isVideo"] as? Bool
      else {
        result(FlutterError(code: "invalid_args", message: "缺少 path/isVideo", details: nil))
        return
      }
      let fileURL = URL(fileURLWithPath: path)
      guard FileManager.default.fileExists(atPath: fileURL.path) else {
        result(FlutterError(code: "not_found", message: "文件不存在：\(path)", details: nil))
        return
      }
      save(fileURL: fileURL, isVideo: isVideo, result: result)
    }
  }

  private static func save(fileURL: URL, isVideo: Bool, result: @escaping FlutterResult) {
    let perform: () -> Void = {
      PHPhotoLibrary.shared().performChanges(
        {
          let request = PHAssetCreationRequest.forAsset()
          request.addResource(
            with: isVideo ? .video : .photo,
            fileURL: fileURL,
            options: nil
          )
        },
        completionHandler: { success, error in
          DispatchQueue.main.async {
            if success {
              result(true)
            } else {
              result(
                FlutterError(
                  code: "save_failed",
                  message: error?.localizedDescription ?? "保存到照片库失败",
                  details: nil
                )
              )
            }
          }
        }
      )
    }

    // addOnly 权限只需「添加到照片」，iOS 14 起可用；更早版本退回整体授权。
    if #available(iOS 14, *) {
      PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
        DispatchQueue.main.async {
          if status == .authorized || status == .limited {
            perform()
          } else {
            result(
              FlutterError(code: "denied", message: "照片添加权限被拒绝", details: nil)
            )
          }
        }
      }
    } else {
      PHPhotoLibrary.requestAuthorization { status in
        DispatchQueue.main.async {
          if status == .authorized {
            perform()
          } else {
            result(
              FlutterError(code: "denied", message: "照片权限被拒绝", details: nil)
            )
          }
        }
      }
    }
  }
}
