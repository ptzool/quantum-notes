import SwiftUI

/// The macOS 27 SDK declares `@State` as a macro whose compiler plugin ships only with
/// full Xcode. This alias resolves to the plain property wrapper so the package also
/// builds with Command Line Tools alone.
typealias LocalState<Value> = State<Value>
