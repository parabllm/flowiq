// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "FluidAudio", platforms: [.macOS(.v14)],
    products: [.library(name: "FluidAudio", targets: ["FluidAudio"])],
    targets: [
        .target(name: "FastClusterWrapper", path: "Sources/FastClusterWrapper", publicHeadersPath: "include", cxxSettings: [.unsafeFlags(["-w"])]),
        .target(name: "FluidAudio", dependencies: ["FastClusterWrapper"], path: "Sources/FluidAudio",
                exclude: ["VENDORED.md", "LICENSE", "fastcluster-LICENSE.md", "vbx-LICENSE.md"],
                swiftSettings: [.define("Diarizer"), .unsafeFlags(["-suppress-warnings"])]),
    ], cxxLanguageStandard: .cxx17)
