// swift-tools-version:5.9
// Interop check of pockterm's mosh client (pockterm/Mosh, symlinked in)
// against a real mosh-server, with SwiftTerm as the screen. Run ./run.sh.
// SwiftTerm is pinned to the version the app resolves (see Package.resolved
// in the Xcode project); move both together.
import PackageDescription
let package = Package(
    name: "mosh-interop", platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.20.0")],
    targets: [.executableTarget(name: "mosh-interop",
                                dependencies: [.product(name: "SwiftTerm", package: "SwiftTerm")])])
