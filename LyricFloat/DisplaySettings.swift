import SwiftUI
import UIKit

struct DisplaySettings: Codable, Equatable {
    enum Layout: String, Codable { case immersive, classic }
    enum Size: String, Codable, CaseIterable {
        case compact, standard, large
        var scale: CGFloat {
            switch self {
            case .compact: 0.84
            case .standard: 1
            case .large: 1.2
            }
        }
    }
    enum Window: String, Codable { case theme, black, album }
    var layout: Layout = .immersive
    var size: Size = .standard
    var centered = false
    var albumColors = true
    var window: Window = .theme
    var lines = 2
    // Beta 1 stored the other settings without a PiP header preference.
    private var pipHeader: Bool?
    var showPipHeader: Bool {
        get { pipHeader ?? true }
        set { pipHeader = newValue }
    }

    // Optional storage keeps existing 2.0 preferences decodable.
    private var karaoke: Bool?
    var karaokeEnabled: Bool {
        get { karaoke ?? false }
        set { karaoke = newValue }
    }

    private static let key = "lyricFloat.display.v2"
    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONDecoder().decode(Self.self, from: data),
              (1...3).contains(saved.lines) else { return Self() }
        return saved
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}

struct DisplaySettingsView: View {
    @Binding var settings: DisplaySettings
    let theme: LyricTheme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Now playing") {
                    Picker("Layout", selection: $settings.layout) {
                        Text("Immersive").tag(DisplaySettings.Layout.immersive)
                        Text("Classic").tag(DisplaySettings.Layout.classic)
                    }
                    .pickerStyle(.segmented)
                    if settings.layout == .immersive {
                        Toggle("Album colors", isOn: $settings.albumColors)
                    }
                }
                Section("Lyrics") {
                    Picker("Text size", selection: $settings.size) {
                        Text("Compact").tag(DisplaySettings.Size.compact)
                        Text("Default").tag(DisplaySettings.Size.standard)
                        Text("Large").tag(DisplaySettings.Size.large)
                    }
                    .pickerStyle(.segmented)
                    Toggle("Karaoke mode", isOn: $settings.karaokeEnabled)
                    Toggle("Center lyrics", isOn: $settings.centered)
                }
                Section {
                    if settings.layout == .immersive {
                        Toggle("Show album art and song title", isOn: $settings.showPipHeader)
                    }
                    Picker("Background", selection: $settings.window) {
                        Text("Theme").tag(DisplaySettings.Window.theme)
                        Text("OLED black").tag(DisplaySettings.Window.black)
                        Text("Album tint").tag(DisplaySettings.Window.album)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Lyric lines")
                        Picker("Lyric lines", selection: $settings.lines) {
                            ForEach(1...3, id: \.self) { count in Text("\(count)").tag(count) }
                        }
                        .pickerStyle(.segmented)
                    }
                } header: {
                    Text("Floating window")
                } footer: {
                    Text("1 shows the current line. 2 adds the next line. 3 also shows the previous line.")
                }
            }
            .navigationTitle("Display")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .tint(theme.highlight)
        .preferredColorScheme(theme.colorScheme)
    }
}

// Sample the cover once per track. Only a small thumbnail travels in ActivityKit state.
struct AlbumArt {
    let image: UIImage
    let primary: UIColor
    let secondary: UIColor
    let thumbnail: Data?

    init(_ image: UIImage) {
        self.image = image
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: 40, height: 40)
        let cover = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        thumbnail = [0.55, 0.3, 0.1].lazy.compactMap { cover.jpegData(compressionQuality: $0) }
            .first { $0.count <= 1150 }
        var pixels = [UInt8](repeating: 0, count: 8 * 8 * 4)
        if let cg = cover.cgImage {
            pixels.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: 8, height: 8, bitsPerComponent: 8,
                                        bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                context?.draw(cg, in: CGRect(x: 0, y: 0, width: 8, height: 8))
            }
        }
        var hues = [CGFloat](repeating: 0, count: 24)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let pixel = UIColor(red: CGFloat(pixels[i]) / 255, green: CGFloat(pixels[i+1]) / 255,
                                blue: CGFloat(pixels[i+2]) / 255, alpha: 1)
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
            pixel.getHue(&h, saturation: &s, brightness: &b, alpha: nil)
            hues[Int(h * 24) % 24] += s * b
        }
        let first = hues.indices.max { hues[$0] < hues[$1] } ?? 0
        let separate = hues.indices.filter { (4...20).contains(abs($0 - first)) }
        let second = separate.max { hues[$0] < hues[$1] } ?? first
        primary = UIColor(hue: CGFloat(first) / 24, saturation: hues[first] > 0.1 ? 0.78 : 0, brightness: 0.92, alpha: 1)
        let accent = hues[second] > 0.1 ? second : (first + 4) % 24
        secondary = UIColor(hue: CGFloat(accent) / 24, saturation: hues[first] > 0.1 ? 0.72 : 0, brightness: 0.82, alpha: 1)
    }
}
