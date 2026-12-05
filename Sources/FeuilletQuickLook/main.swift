import Foundation

// Une extension n'a pas de `main` à elle : NSExtensionMain prend la main, lit l'Info.plist
// et instancie PreviewProvider à la demande du Finder.
@_silgen_name("NSExtensionMain")
private func NSExtensionMain(_ argc: Int32, _ argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32

exit(NSExtensionMain(CommandLine.argc, CommandLine.unsafeArgv))
