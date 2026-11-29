import SwiftUI

// Workaround for Command Line Tools-only builds: on the macOS 26+ SDK,
// `@State`, `@Environment`, `@EnvironmentObject` and `@FocusState` are compiler
// macros whose implementation ships in the `SwiftUIMacros` plugin. Apple's
// Command Line Tools does not include that plugin, so those attributes fail to
// expand.
//
// The underlying property-wrapper structs still exist, and a typealias lets
// the same attribute syntax resolve to the wrapper instead of the macro:
//
//     @UState var n = 0        // == @State via the State property wrapper
//
// When building with a toolchain that ships the plugin (Xcode), remove this
// file and rename the `U`-prefixed attributes back to their SwiftUI names.
typealias UState = State
typealias UEnvironment = Environment
typealias UEnvironmentObject = EnvironmentObject
typealias UFocusState = FocusState
