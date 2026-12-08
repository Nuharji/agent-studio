// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Pavi",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Pavi", targets: ["Pavi"]),
    ],
    targets: [
        // Reine Logik ohne Kamera/Mikrofon: testbar.
        .target(name: "PaviCore"),
        .executableTarget(
            name: "Pavi",
            dependencies: ["PaviCore"],
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("Vision"),
                .linkedFramework("Speech"),
                .linkedFramework("Carbon"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(name: "PaviCoreTests", dependencies: ["PaviCore"]),
    ],
    swiftLanguageModes: [.v5]
)
