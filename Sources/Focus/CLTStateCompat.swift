#if canImport(AppKit)
import SwiftUI

// Command Line Tools compatibility.
//
// Starting with the macOS 27 SDK, SwiftUI's `@State` attribute is a compiler macro
// (`#externalMacro(module: "SwiftUIMacros", ...)`). The macro plugin ships only with full
// Xcode, so with the Command Line Tools alone every `@State` fails with
// "plugin for module 'SwiftUIMacros' not found".
//
// The original `State` property-wrapper *struct* still exists in SwiftUICore, so the views
// declare it directly as a stored property (`private var _x = SwiftUICore.State(...)`) plus
// a computed `x` that reads/writes `wrappedValue`. That is exactly what the compiler used to
// synthesize for `@State private var x`, so behavior is unchanged. `binding` stands in for
// the `$x` projection.

extension SwiftUICore.State {
    var binding: SwiftUICore.Binding<Value> { projectedValue }
}
#endif
