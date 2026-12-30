import AVFoundation
import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func sceneWillEnterForeground(_ scene: UIScene) {
    super.sceneWillEnterForeground(scene)
    AppDelegate.configureAudioSession()
  }

  override func sceneWillResignActive(_ scene: UIScene) {
    AppDelegate.restoreBrightnessIfNeeded()
    super.sceneWillResignActive(scene)
  }
}
