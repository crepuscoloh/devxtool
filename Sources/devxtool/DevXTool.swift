import Dependencies
import Foundation
import XKit
import XToolSupport

@_documentation(visibility: private)
@main
enum DevXToolMain {
    static func main() async throws {
        prepareDependencies { _ in
            // Uses default persistent storage from XKit/XUtils
        }
        try await XTool.run()
    }
}
