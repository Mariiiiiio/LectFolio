import Foundation

extension Bundle {
    static let swiftMathResources: Bundle = {
        if let url = Bundle.main.url(forResource: "SwiftMath_SwiftMath", withExtension: "bundle"),
           let resources = Bundle(url: url) {
            return resources
        }
        return .module
    }()
}
