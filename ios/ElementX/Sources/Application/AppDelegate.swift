//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import GsecCallDiagnostics
import GSecCoreUI
import SwiftUI

enum AppDelegateCallback {
    case registeredNotifications(deviceToken: Data)
    case failedToRegisteredNotifications(error: Error)
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    let callbacks = PassthroughSubject<AppDelegateCallback, Never>()
    var orientationLock = UIInterfaceOrientationMask.all
    
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        // Add a SceneDelegate to the SwiftUI scene so that we can connect up the WindowManager.
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
    
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        NSTextAttachment.registerViewProviderClass(PillAttachmentViewProvider.self, forFileType: InfoPlistReader.main.pillsUTType)
        // GSEC (R-2701-IOS F): “Call diagnostics” — was the app started in the background (e.g. for a call)? Written on
        // a utility queue. The call manager's PushKit registry already exists here (AppCoordinator, Application.init).
        GsecCallDiag.record(.app, .appLaunch, [CallDiagnosticsKey.appState: Self.gsecDescribe(application.applicationState),
                                               CallDiagnosticsKey.launchReasons: launchOptions.map { $0.keys.map(\.rawValue).sorted().joined(separator: ",") } ?? "none",
                                               CallDiagnosticsKey.build: "\(InfoPlistReader.main.bundleShortVersionString) (\(InfoPlistReader.main.bundleVersion))"])
        // GSEC (LORA-PHASE2): LoRa in the background (spec §11.1). The central with state restoration exists before
        // didFinishLaunching returns (iOS relaunches gsec for the board), then the session opens the last account's
        // LoRa database and reconnects; messages are stored and notified before any UI exists.
        let loraSession = GSecCore.session
        GSecCoreBLETransport.shared.activateAtLaunch(hasRememberedDevice: loraSession.rememberedDeviceID != nil,
                                                     launchedForBluetooth: launchOptions?[.bluetoothCentrals] != nil)
        loraSession.start()
        return true
    }
    
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        callbacks.send(.registeredNotifications(deviceToken: deviceToken))
    }
    
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        callbacks.send(.failedToRegisteredNotifications(error: error))
    }
    
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        orientationLock
    }
    
    /// GSEC (R-2701-IOS F)
    private static func gsecDescribe(_ state: UIApplication.State) -> String {
        switch state {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "background"
        @unknown default: "unknown"
        }
    }
}
