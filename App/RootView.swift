import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: Binding(get: { model.section }, set: { if let section = $0 { model.section = section } })) {
                Label("Live", systemImage: "waveform").tag(AppModel.Section.live)
                Label("Library", systemImage: "books.vertical").tag(AppModel.Section.library)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 260)
        } detail: {
            switch model.section {
            case .live: LiveView()
            case .library: LibraryView()
            }
        }
        .tint(.recall)
        .fileImporter(isPresented: $model.isChoosingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): model.chooseFolder(url)
            case .failure(let error): model.problem = error.localizedDescription
            }
        }
        .fileDialogMessage("Choose the folder that holds your textbooks")
        .alert("Something Went Wrong", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
        } message: { Text(model.problem ?? "") }
    }
}

extension Color {
    static let recall = Color(light: .init(red: 0.24, green: 0.25, blue: 0.78, alpha: 1), dark: .init(red: 0.58, green: 0.62, blue: 1, alpha: 1))

    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light })
    }
}

extension ShapeStyle where Self == Color {
    static var recall: Color { Color.recall }
}

/// The Recall "R". Matches the app icon.
struct RecallMark: View {
    var body: some View {
        GeometryReader { proxy in
            let unit = min(proxy.size.width, proxy.size.height) / 100
            Path { path in
                path.move(to: CGPoint(x: 31, y: 80))
                path.addLine(to: CGPoint(x: 31, y: 20))
                path.addLine(to: CGPoint(x: 52, y: 20))
                path.addArc(center: CGPoint(x: 52, y: 37), radius: 17, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
                path.addLine(to: CGPoint(x: 31, y: 54))
                path.move(to: CGPoint(x: 47, y: 54))
                path.addLine(to: CGPoint(x: 69, y: 80))
            }
            .applying(CGAffineTransform(scaleX: unit, y: unit))
            .stroke(style: StrokeStyle(lineWidth: 13 * unit, lineCap: .round, lineJoin: .round))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
