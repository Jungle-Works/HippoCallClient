//
//  VideoSdkStoryboard.swift
//  HippoCallClient
//

import UIKit

/// Resolves the bundle that actually contains the compiled `VideoSdk.storyboardc`.
///
/// Do NOT use `Bundle(identifier: "org.cocoapods.HippoCallClient")`: CocoaPods gives the
/// `HippoCallClient.bundle` resource bundle the same identifier as the framework, so the lookup
/// can return the resource bundle (which has no storyboard) and `UIStoryboard(name:bundle:)`
/// throws an uncaught NSInvalidArgumentException.
enum VideoSdkStoryboard {
    static let name = "VideoSdk"

    static let bundle: Bundle? = {
        let frameworkBundle = Bundle(for: MeetingViewController.self)
        var candidates: [Bundle] = [frameworkBundle]
        if let url = frameworkBundle.url(forResource: "HippoCallClient", withExtension: "bundle"),
           let resourceBundle = Bundle(url: url) {
            candidates.append(resourceBundle)
        }
        candidates.append(Bundle.main)
        return candidates.first { $0.path(forResource: name, ofType: "storyboardc") != nil }
    }()

    static func instantiate<T: UIViewController>(_ identifier: String, as type: T.Type = T.self) -> T? {
        guard let bundle = bundle else {
            print("HippoCallClient: \(name).storyboard not found in any bundle")
            return nil
        }
        return UIStoryboard(name: name, bundle: bundle).instantiateViewController(withIdentifier: identifier) as? T
    }
}
