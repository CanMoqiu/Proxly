import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var fileExportSession: FileExportSession?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "proxly/ipa_share",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "shareIpa" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let self, let path = call.arguments as? String else {
        result(FlutterError(code: "share_unavailable", message: nil, details: nil))
        return
      }
      self.shareIpa(at: path, result: result)
    }

    let exportChannel = FlutterMethodChannel(
      name: "proxly/file_export",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    exportChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "saveFile" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let self, let arguments = call.arguments as? [String: Any],
            let name = arguments["name"] as? String,
            let bytes = arguments["bytes"] as? FlutterStandardTypedData
      else {
        result(FlutterError(code: "export_unavailable", message: nil, details: nil))
        return
      }
      self.exportFile(named: name, bytes: bytes.data, result: result)
    }
  }

  private func exportFile(named name: String, bytes: Data, result: @escaping FlutterResult) {
    guard !name.isEmpty, name != ".", name != "..",
          !name.contains("/"), !name.contains("\\"), !name.contains("\0"),
          fileExportSession == nil, let presenter = activePresenter()
    else {
      result(FlutterError(code: "export_unavailable", message: nil, details: nil))
      return
    }

    let manager = FileManager.default
    let staging = manager.temporaryDirectory.appendingPathComponent("proxly-export-" + UUID().uuidString,
                                                                   isDirectory: true)
    let file = staging.appendingPathComponent(name, isDirectory: false)
    do {
      try manager.createDirectory(at: staging, withIntermediateDirectories: false)
      try bytes.write(to: file, options: .atomic)
    } catch {
      try? manager.removeItem(at: staging)
      result(FlutterError(code: "export_failed", message: nil, details: nil))
      return
    }

    let session = FileExportSession(staging: staging) { [weak self] saved in
      self?.fileExportSession = nil
      result(saved)
    }
    fileExportSession = session
    let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
    picker.delegate = session
    presenter.present(picker, animated: true)
    picker.presentationController?.delegate = session
  }

  private func shareIpa(at path: String, result: @escaping FlutterResult) {
    let file = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
    let downloads = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
      .first?.appendingPathComponent("Downloads", isDirectory: true)
      .standardizedFileURL.resolvingSymlinksInPath()
    guard file.pathExtension.lowercased() == "ipa",
          file.deletingLastPathComponent().path == downloads?.path,
          (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    else {
      result(FlutterError(code: "ipa_unavailable", message: nil, details: nil))
      return
    }

    guard let presenter = activePresenter(), let sourceView = presenter.viewIfLoaded
    else {
      result(FlutterError(code: "share_unavailable", message: nil, details: nil))
      return
    }

    let activity = UIActivityViewController(activityItems: [file], applicationActivities: nil)
    if let popover = activity.popoverPresentationController {
      popover.sourceView = sourceView
      popover.sourceRect = CGRect(x: sourceView.bounds.midX, y: sourceView.bounds.midY,
                                  width: 1, height: 1)
      popover.permittedArrowDirections = []
    }
    activity.completionWithItemsHandler = { _, _, _, error in
      if error == nil {
        result(nil)
      } else {
        result(FlutterError(code: "share_failed", message: nil, details: nil))
      }
    }
    presenter.present(activity, animated: true)
  }

  private func activePresenter() -> UIViewController? {
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }?.keyWindow
    guard var presenter = window?.rootViewController else { return nil }
    while let presented = presenter.presentedViewController {
      presenter = presented
    }
    guard !presenter.isBeingDismissed, presenter.viewIfLoaded?.window != nil else { return nil }
    return presenter
  }
}

private final class FileExportSession: NSObject, UIDocumentPickerDelegate,
                                       UIAdaptivePresentationControllerDelegate {
  private let staging: URL
  private var completion: ((Bool) -> Void)?

  init(staging: URL, completion: @escaping (Bool) -> Void) {
    self.staging = staging
    self.completion = completion
    super.init()
  }

  func documentPicker(_ controller: UIDocumentPickerViewController,
                      didPickDocumentsAt urls: [URL]) {
    finish(saved: !urls.isEmpty)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish(saved: false)
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    finish(saved: false)
  }

  private func finish(saved: Bool) {
    guard let completion else { return }
    self.completion = nil
    try? FileManager.default.removeItem(at: staging)
    completion(saved)
  }
}
