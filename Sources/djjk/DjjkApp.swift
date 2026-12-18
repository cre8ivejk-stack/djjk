import SwiftUI
import AppKit
import DJCore

@main
struct DjjkApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var mixer: Mixer
    @State private var library: Library
    @State private var downloader = YouTubeDownloader()
    /// 구할 곡 메모(~/Library/Application Support/djjk/wishlist.json)
    @State private var wishList = WishList()
    /// 곡별 BPM·큐·핫큐·루프 저장소(~/Library/Application Support/djjk/tracks.json)
    private let memory: TrackMemory

    init() {
        let m = TrackMemory()
        memory = m
        _mixer = State(initialValue: Mixer(memory: m))
        _library = State(initialValue: Library(memory: m))
    }

    var body: some Scene {
        WindowGroup("djjk") {
            ContentView(mixer: mixer, library: library, downloader: downloader, wishList: wishList)
                .onAppear {
                    // 덱이 분석한 BPM(또는 ×2·÷2 로 고친 값)을 곡 목록에도 보인다
                    for deck in [mixer.deckA, mixer.deckB] {
                        deck.onBeatGridChanged = { [library] url, grid in library.record(grid, for: url) }
                    }
                    // 유튜브에서 받은 곡은 받은 곡 폴더에 들어오고, 곡 목록이 그 폴더를 지켜본다
                    downloader.onFinished = { [library] url in library.addFile(url) }
                    // 앱을 끌 때 돌던 받기를 멈추고 임시 파일을 지운다
                    NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                           object: nil, queue: .main) { [downloader, memory] _ in
                        MainActor.assumeIsolated {
                            downloader.cancelAll()
                            memory.flush()     // 아직 안 쓴 곡 정보를 바로 저장
                        }
                    }
                    library.setDownloadsFolder(downloader.folderURL)
                    library.restoreLastFolder()
                }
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
    let downloader: YouTubeDownloader
    let wishList: WishList

    var body: some View {
        VStack(spacing: 8) {
            VStack(spacing: 4) {
                ZoomWaveformLane(deck: mixer.deckA, label: "덱 A", color: DeckColor.a)
                ZoomWaveformLane(deck: mixer.deckB, label: "덱 B", color: DeckColor.b)
            }
            .frame(height: 130)

            HStack(alignment: .top, spacing: 8) {
                DeckView(label: "A", deck: mixer.deckA, mixer: mixer, color: DeckColor.a)
                MixerView(mixer: mixer).frame(width: 220)
                DeckView(label: "B", deck: mixer.deckB, mixer: mixer, color: DeckColor.b)
            }
            .frame(height: 350)

            LibraryView(library: library, mixer: mixer, downloader: downloader, wishList: wishList)
                .frame(minHeight: 220)
        }
        .padding(10)
        .frame(minWidth: 1100, minHeight: 750)
        .background(Color(red: 0.10, green: 0.10, blue: 0.11))
        .preferredColorScheme(.dark)
    }
}
