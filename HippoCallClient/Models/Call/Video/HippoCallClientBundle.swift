//
//  VideoSdkStoryboard.swift
//  HippoCallClient
//

import UIKit

/// Finds the bundle that actually contains a given compiled storyboard or xib.
///
/// Do NOT use `Bundle(identifier: "org.cocoapods.HippoCallClient")`: CocoaPods gives the
/// `HippoCallClient.bundle` resource bundle the same identifier as the framework, so the lookup
/// can return the resource bundle, which lacks most storyboards/xibs. `UIStoryboard(name:bundle:)`
/// and `loadNibNamed` then throw an uncaught NSInvalidArgumentException / NSInternalInconsistencyException.
enum HippoCallClientBundle {
    private static let candidates: [Bundle] = {
        let frameworkBundle = Bundle(for: MeetingViewController.self)
        var bundles: [Bundle] = [frameworkBundle]
        if let url = frameworkBundle.url(forResource: "HippoCallClient", withExtension: "bundle"),
           let resourceBundle = Bundle(url: url) {
            bundles.append(resourceBundle)
        }
        bundles.append(Bundle.main)
        return bundles
    }()

    static func containing(_ name: String, ofType type: String) -> Bundle? {
        candidates.first { $0.path(forResource: name, ofType: type) != nil }
    }

    /// Image from whichever HippoCallClient bundle has it (framework asset catalog or resource bundle).
    static func image(named name: String) -> UIImage? {
        for bundle in candidates {
            if let image = UIImage(named: name, in: bundle, compatibleWith: nil) { return image }
        }
        return nil
    }

    static func color(named name: String) -> UIColor? {
        for bundle in candidates {
            if let color = UIColor(named: name, in: bundle, compatibleWith: nil) { return color }
        }
        return nil
    }

    /// Loads the first top-level object of `<name>.xib`, or nil when the nib cannot be found.
    static func loadNib<T>(_ name: String, owner: Any? = nil, as type: T.Type = T.self) -> T? {
        guard let bundle = containing(name, ofType: "nib") else {
            print("HippoCallClient: \(name).xib not found in any bundle")
            return nil
        }
        return bundle.loadNibNamed(name, owner: owner, options: nil)?.first as? T
    }
}

enum VideoSdkStoryboard {
    static let name = "VideoSdk"

    static func instantiate<T: UIViewController>(_ identifier: String, as type: T.Type = T.self) -> T? {
        guard let bundle = HippoCallClientBundle.containing(name, ofType: "storyboardc") else {
            print("HippoCallClient: \(name).storyboard not found in any bundle")
            return nil
        }
        return UIStoryboard(name: name, bundle: bundle).instantiateViewController(withIdentifier: identifier) as? T
    }
}
