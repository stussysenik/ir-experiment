// The app bundle's entry point (§M9.a).
//
// This file exists because of one fact about App Intents: they are not messages delivered to a
// running process, they are *types the OS looks up inside an app bundle's main executable*. So
// the main executable has to be the Swift binary that carries the generated intents — which
// means the Nim shell (window, webview, generator, store watcher) stops owning `main` and gets
// entered from here instead.
//
// It is deliberately the whole file. Everything this app does still lives in the Nim shell and
// in the *generated* MealShamerIntents.swift; nothing about the app's behaviour is authored here,
// because anything authored here would be a thing that was not a function of the IR document.

import AppIntents

/// `ir_shell_main` is exported by `src/shell/lib.nim` into `libirshell.a`. `@_silgen_name` binds
/// it directly, which keeps the bundle building with plain `swiftc` and no bridging header —
/// the same reason M8 reached its runtime by `dlopen` rather than by a header (§8.c).
@_silgen_name("ir_shell_main")
func irShellMain()

@main
struct MealShamerApp {
    static func main() {
        irShellMain() // runs NimMain(), then the shell's window loop; does not return
    }
}
