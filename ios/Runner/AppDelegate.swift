import Flutter
import UIKit
import BackgroundTasks
import Vision
import CoreImage
import Photos

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var photoTasks: PhotoTaskBridge?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PhotoTaskBridge") {
      photoTasks = PhotoTaskBridge(messenger: registrar.messenger())
    }
  }
}

// A user-started photo queue. No silent restart after termination.
private final class PhotoTaskBridge {
  private let channel: FlutterMethodChannel
  private var finite: UIBackgroundTaskIdentifier = .invalid
  private var continued: AnyObject?
  private var started = false
  private var total: Int64 = 1
  private var done: Int64 = 0
  private let identifier = (Bundle.main.bundleIdentifier ?? "diexu") + ".photoProcessing"

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "diexu/photo_tasks", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(nil); return }
      switch call.method {
      case "savePhoto":
        guard let data = call.arguments as? FlutterStandardTypedData,
          UIImage(data: data.data) != nil else {
          result(FlutterError(code: "invalid_photo", message: "无法读取图片", details: nil))
          return
        }
        let save = {
          PHPhotoLibrary.shared().performChanges({
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data.data, options: nil)
          }) { success, error in
            DispatchQueue.main.async {
              if success { result(nil) }
              else { result(FlutterError(code: "save_failed", message: error?.localizedDescription ?? "保存失败", details: nil)) }
            }
          }
        }
        let handle: (PHAuthorizationStatus) -> Void = { status in
          if status == .authorized || status == .limited { save() }
          else { DispatchQueue.main.async { result(FlutterError(code: "photo_permission", message: "请在系统设置中允许添加照片", details: nil)) } }
        }
        if #available(iOS 14, *) { PHPhotoLibrary.requestAuthorization(for: .addOnly, handler: handle) }
        else { PHPhotoLibrary.requestAuthorization(handle) }
      case "cutout":
        guard #available(iOS 17.0, *), let data = call.arguments as? FlutterStandardTypedData else {
          result(FlutterError(code: "local_unavailable", message: "本地抠图需要 iOS 17 或以上，可选择云端处理", details: nil))
          return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            guard let source = CIImage(data: data.data, options: [.applyOrientationProperty: true]) else {
              throw NSError(domain: "DiexuCutout", code: 3, userInfo: [NSLocalizedDescriptionKey: "无法读取照片，请更换图片"])
            }
            let scale = min(1.0, 2048.0 / max(source.extent.width, source.extent.height))
            let normalized = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let handler = VNImageRequestHandler(ciImage: normalized, options: [:])
            let request = VNGenerateForegroundInstanceMaskRequest()
            try handler.perform([request])
            guard let observation = request.results?.first, observation.allInstances.count == 1 else {
              throw NSError(domain: "DiexuCutout", code: 1, userInfo: [NSLocalizedDescriptionKey: "未找到单一衣物主体，请先裁剪照片或选择云端处理"])
            }
            let buffer = try observation.generateMaskedImage(ofInstances: observation.allInstances,
              from: handler, croppedToInstancesExtent: false)
            let image = CIImage(cvPixelBuffer: buffer)
            let context = CIContext(options: [.useSoftwareRenderer: true])
            guard let cg = context.createCGImage(image, from: image.extent),
              let png = UIImage(cgImage: cg).pngData() else {
              throw NSError(domain: "DiexuCutout", code: 2, userInfo: [NSLocalizedDescriptionKey: "无法生成透明图片，请重试"])
            }
            // A successful API call is not necessarily a useful cutout.
            // Reject opaque/empty output instead of reporting a false success.
            var sample = [UInt8](repeating: 0, count: 64 * 64 * 4)
            let useful = sample.withUnsafeMutableBytes { bytes -> Bool in
              guard let canvas = CGContext(data: bytes.baseAddress, width: 64, height: 64,
                bitsPerComponent: 8, bytesPerRow: 64 * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
              canvas.draw(cg, in: CGRect(x: 0, y: 0, width: 64, height: 64))
              let data = bytes.bindMemory(to: UInt8.self)
              var background = 0
              var foreground = 0
              for index in stride(from: 3, to: data.count, by: 4) {
                if data[index] < 16 { background += 1 }
                if data[index] > 128 { foreground += 1 }
              }
              return background >= 40 && foreground >= 20
            }
            guard useful else {
              throw NSError(domain: "DiexuCutout", code: 4, userInfo: [NSLocalizedDescriptionKey: "未能有效分离衣物背景，请裁剪后重试或使用云端处理"])
            }
            DispatchQueue.main.async { result(FlutterStandardTypedData(bytes: png)) }
          } catch {
            DispatchQueue.main.async { result(FlutterError(code: "local_failed", message: error.localizedDescription, details: nil)) }
          }
        }
      case "begin":
        self.end()
        self.started = true
        let values = call.arguments as? [String: Any]
        self.total = max(1, (values?["total"] as? NSNumber)?.int64Value ?? 1)
        self.done = 0
        if #available(iOS 26.0, *) {
          let request = BGContinuedProcessingTaskRequest(identifier: self.identifier,
            title: "衣物图片处理", subtitle: "准备处理")
          request.strategy = .fail
          do {
            try BGTaskScheduler.shared.submit(request)
            result("continued")
            return
          } catch { /* Fall back to a finite background grace period. */ }
        }
        self.finite = UIApplication.shared.beginBackgroundTask(withName: "衣物图片处理") { [weak self] in
          self?.expire()
        }
        result("limited")
      case "progress":
        let values = call.arguments as? [String: Any]
        self.done = (values?["done"] as? NSNumber)?.int64Value ?? self.done
        if #available(iOS 26.0, *), let task = self.continued as? BGContinuedProcessingTask {
          task.progress.completedUnitCount = self.done
          task.updateTitle("衣物图片处理", subtitle: "已完成 \(self.done)/\(self.total)")
        }
        result(nil)
      case "end": self.end(); result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
    if #available(iOS 26.0, *) {
      BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
        guard let self, self.started, let task = task as? BGContinuedProcessingTask else {
          task.setTaskCompleted(success: false)
          return
        }
        self.continued = task
        task.progress.totalUnitCount = self.total
        task.progress.completedUnitCount = self.done
        task.expirationHandler = { [weak self] in
          DispatchQueue.main.async { self?.expire() }
        }
      }
    }
  }
  private func expire() {
    channel.invokeMethod("expired", arguments: nil)
    end(success: false)
  }
  private func end(success: Bool = true) {
    started = false
    if #available(iOS 26.0, *) {
      (continued as? BGContinuedProcessingTask)?.setTaskCompleted(success: success)
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }
    continued = nil
    if finite != .invalid {
      UIApplication.shared.endBackgroundTask(finite)
      finite = .invalid
    }
  }
}
