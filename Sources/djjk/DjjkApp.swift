import SwiftUI
import AppKit
import DJCore

@main
struct DjjkApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var deckA = Deck(name: "A")
    @State private var library = Library()

    var body: some Scene {
        WindowGroup("djjk") {
            ContentView(deckA: deckA, library: library)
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
    let deckA: Deck
    let library: Library

    var body: some View {
        VStack(spacing: 8) {
            VStack(spacing: 4) {
                ZoomWaveformLane(deck: deckA, label: "덱 A", color: DeckColor.a)
                ZoomWaveformLane(deck: nil, label: "덱 B", color: DeckColor.b)
            }
            .frame(height: 130)

            HStack(alignment: .top, spacing: 8) {
                DeckView(label: "A", deck: deckA, color: DeckColor.a)
                MixerView().frame(width: 200)
                DeckView(label: "B", deck: nil, color: DeckColor.b)
            }
            .frame(height: 300)

            LibraryView(library: library, deckA: deckA)
                .frame(minHeight: 220)
        }
        .padding(10)
        .frame(minWidth: 1100, minHeight: 720)
        .background(Color(red: 0.10, green: 0.10, blue: 0.11))
        .preferredColorScheme(.dark)
    }
}
