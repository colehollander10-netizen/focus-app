#if !canImport(AppKit)
// Focus is a macOS app; on other platforms only FocusCore builds (for tests).
@main
enum FocusUnsupportedPlatform {
    static func main() {
        print("Focus requires macOS. Run `swift test` to exercise FocusCore.")
    }
}
#endif
