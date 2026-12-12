import Flutter
import UIKit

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

    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }?.keyWindow
    guard var presenter = window?.rootViewController else {
      result(FlutterError(code: "share_unavailable", message: nil, details: nil))
      return
    }
    while let presented = presenter.presentedViewController {
      presenter = presented
    }
    guard !presenter.isBeingDismissed,
          let sourceView = presenter.viewIfLoaded, sourceView.window != nil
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
}
