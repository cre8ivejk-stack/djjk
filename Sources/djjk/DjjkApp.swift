import SwiftUI
import AppKit
import DJCore

@main
struct DjjkApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var mixer = Mixer()
    @State private var library = Library()

    var body: some Scene {
        WindowGroup("djjk") {
            ContentView(mixer: mixer, library: library)
                .onAppear { library.restoreLastFolder() }
        }
        .defaultSize(width: 1200, height: 800)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// A안 정석 3단: 위 확대 파형 두 줄 · 가운데 덱A-믹서-덱B · 아래 곡 목록
struct ContentView: View {
    let mixer: Mixer
    let library: Library

    var body: some View {
        VStack(spacing: 8) {
            VStack(spacing: 4) {
                ZoomWaveformLane(deck: mixer.deckA, label: "덱 A", color: DeckColor.a)
                ZoomWaveformLane(deck: mixer.deckB, label: "덱 B", color: DeckColor.b)
            }
            .frame(height: 130)

            HStack(alignment: .top, spacing: 8) {
                DeckView(label: "A", deck: mixer.deckA, color: DeckColor.a)
                MixerView(mixer: mixer).frame(width: 220)
                DeckView(label: "B", deck: mixer.deckB, color: DeckColor.b)
            }
            .frame(height: 320)

            LibraryView(library: library, mixer: mixer)
                .frame(minHeight: 220)
        }
        .padding(10)
        .frame(minWidth: 1100, minHeight: 720)
        .background(Color(red: 0.10, green: 0.10, blue: 0.11))
        .preferredColorScheme(.dark)
    }
}
