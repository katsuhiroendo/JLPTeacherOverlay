import Testing
@testable import OverlayCore

@Test func versionIsSet() { #expect(!OverlayCore.version.isEmpty) }
