import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  static var orientationMask: UIInterfaceOrientationMask = .allButUpsideDown
  private static var originalBrightness: CGFloat?
  private static var hasCustomBrightness = false

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    Self.configureAudioSession()
    registerAudioNotifications()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func applicationWillResignActive(_ application: UIApplication) {
    Self.restoreBrightnessIfNeeded()
    super.applicationWillResignActive(application)
  }

  override func applicationWillEnterForeground(_ application: UIApplication) {
    super.applicationWillEnterForeground(application)
    Self.configureAudioSession()
  }

  override func application(
    _ application: UIApplication,
    supportedInterfaceOrientationsFor window: UIWindow?
  ) -> UIInterfaceOrientationMask {
    return Self.orientationMask
  }

  /// 确保 iOS 侧边物理静音开关打开时看番剧依然正常出声，并支持锁屏/蓝牙音频
  static func configureAudioSession() {
    let session = AVAudioSession.sharedInstance()
    do {
      try session.setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay, .allowBluetoothA2DP])
      try session.setActive(true)
    } catch {
      NSLog("[SakuraTV] AVAudioSession config warning: \(error.localizedDescription)")
    }
  }

  static func restoreBrightnessIfNeeded() {
    guard hasCustomBrightness, let orig = originalBrightness else { return }
    DispatchQueue.main.async {
      UIScreen.main.brightness = orig
      hasCustomBrightness = false
      originalBrightness = nil
    }
  }

  private func registerAudioNotifications() {
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleAudioInterruption(_:)),
      name: AVAudioSession.interruptionNotification,
      object: AVAudioSession.sharedInstance()
    )
  }

  @objc private func handleAudioInterruption(_ notification: Notification) {
    guard
      let userInfo = notification.userInfo,
      let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
      let type = AVAudioSession.InterruptionType(rawValue: typeValue)
    else { return }
    if type == .ended {
      Self.configureAudioSession()
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SakuraMobileDeviceBridge") {
      let channel = FlutterMethodChannel(
        name: "com.sakuratv/mobile_device",
        binaryMessenger: registrar.messenger()
      )
      channel.setMethodCallHandler { call, result in
        switch call.method {
        case "setKeepScreenOn":
          let args = call.arguments as? [String: Any]
          let enabled = args?["enabled"] as? Bool ?? false
          DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = enabled
            result(nil)
          }

        case "getBrightness":
          DispatchQueue.main.async {
            result(Double(UIScreen.main.brightness))
          }

        case "setBrightness":
          let args = call.arguments as? [String: Any]
          let val = (args?["value"] as? NSNumber)?.doubleValue ?? 0.5
          let clamped = CGFloat(min(max(val, 0.01), 1.0))
          DispatchQueue.main.async {
            if !Self.hasCustomBrightness {
              Self.originalBrightness = UIScreen.main.brightness
              Self.hasCustomBrightness = true
            }
            UIScreen.main.brightness = clamped
            result(nil)
          }

        case "resetBrightness":
          Self.restoreBrightnessIfNeeded()
          result(nil)

        case "setOrientation":
          let args = call.arguments as? [String: Any]
          let mode = args?["mode"] as? String ?? "auto"
          DispatchQueue.main.async {
            Self.applyOrientation(mode: mode)
            result(nil)
          }

        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }

  private static func applyOrientation(mode: String) {
    let targetMask: UIInterfaceOrientationMask
    let fallbackOrientation: UIInterfaceOrientation
    switch mode {
    case "portrait":
      targetMask = .portrait
      fallbackOrientation = .portrait
    case "landscape":
      targetMask = .landscape
      fallbackOrientation = .landscapeRight
    default:
      targetMask = UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
      fallbackOrientation = .portrait
    }

    orientationMask = targetMask

    let activeScenes = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter {
        $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive
      }

    if #available(iOS 16.0, *) {
      for scene in activeScenes {
        scene.windows.forEach { window in
          window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        let geometryPrefs = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: targetMask)
        scene.requestGeometryUpdate(geometryPrefs) { error in
          NSLog("[SakuraTV] Orientation update note: \(error.localizedDescription)")
        }
      }
    } else {
      UIDevice.current.setValue(fallbackOrientation.rawValue, forKey: "orientation")
      UIViewController.attemptRotationToDeviceOrientation()
    }
  }
}
