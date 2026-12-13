import SwiftUI
import UniformTypeIdentifiers
import ZIPFoundation

struct ManagedPack: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var fileName: String
    var kind: String
    var enabled: Bool = false
    var detail: String
}

@MainActor
final class PackStore: ObservableObject {
    @Published var packs: [ManagedPack] = [] {
        didSet { save() }
    }
    @Published var message: String?

    private let folder: URL
    private let indexURL: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        folder = docs.appendingPathComponent("ImportedPacks", isDirectory: true)
        indexURL = docs.appendingPathComponent("packs-index.json")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL),
           let decoded = try? JSONDecoder().decode([ManagedPack].self, from: data) {
            packs = decoded
        }
    }

    func importArchive(from source: URL) {
        let granted = source.startAccessingSecurityScopedResource()
        defer { if granted { source.stopAccessingSecurityScopedResource() } }

        do {
            let ext = source.pathExtension.lowercased()
            guard ["zip", "mcpack", "mcaddon"].contains(ext) else {
                throw ImportError.unsupported
            }

            let destination = uniqueDestination(for: source.lastPathComponent)
            try FileManager.default.copyItem(at: source, to: destination)

            let archive = try Archive(url: destination, accessMode: .read)
            let paths = archive.map { $0.path }
            let manifestEntry = archive.first { $0.path.lowercased().hasSuffix("manifest.json") }
            var packName = source.deletingPathExtension().lastPathComponent
            var detail = "\(paths.count) mục trong tệp"

            if let entry = manifestEntry {
                var manifestData = Data()
                _ = try archive.extract(entry) { manifestData.append($0) }
                if let json = try JSONSerialization.jsonObject(with: manifestData) as? [String: Any] {
                    if let header = json["header"] as? [String: Any],
                       let name = header["name"] as? String, !name.isEmpty {
                        packName = name
                    }
                    detail = "Có manifest.json · \(paths.count) mục"
                }
            }

            let lowerPaths = paths.map { $0.lowercased() }
            let looksBedrock = lowerPaths.contains { $0.hasSuffix("manifest.json") }
            let looksJava = lowerPaths.contains { $0.hasSuffix(".fsh") || $0.hasSuffix(".vsh") || $0.contains("shaders/") }
            let kind = looksBedrock ? "Bedrock pack" : (looksJava ? "Java shader/mod" : "ZIP chưa xác định")
            let pack = ManagedPack(name: packName, fileName: destination.lastPathComponent,
                                   kind: kind, detail: detail)
            packs.insert(pack, at: 0)
            message = "Đã nhập \(packName)"
        } catch {
            message = "Không nhập được tệp: \(error.localizedDescription)"
        }
    }

    func toggle(_ pack: ManagedPack) {
        guard let i = packs.firstIndex(where: { $0.id == pack.id }) else { return }
        packs[i].enabled.toggle()
    }

    func remove(_ pack: ManagedPack) {
        if let i = packs.firstIndex(where: { $0.id == pack.id }) {
            let file = folder.appendingPathComponent(packs[i].fileName)
            try? FileManager.default.removeItem(at: file)
            let exported = folder.appendingPathComponent(exportName(for: packs[i]))
            try? FileManager.default.removeItem(at: exported)
            packs.remove(at: i)
        }
    }

    func shareableURL(for pack: ManagedPack) throws -> URL {
        let source = folder.appendingPathComponent(pack.fileName)
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw ImportError.missingFile
        }
        let ext = source.pathExtension.lowercased()
        guard pack.kind == "Bedrock pack", ext == "zip" else { return source }

        // A Bedrock resource/behavior pack archive can be handed to Minecraft
        // using the .mcpack extension, provided its manifest is at archive root.
        let destination = folder.appendingPathComponent(exportName(for: pack))
        if !FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.copyItem(at: source, to: destination)
        }
        return destination
    }

    private func exportName(for pack: ManagedPack) -> String {
        let base = URL(fileURLWithPath: pack.fileName).deletingPathExtension().lastPathComponent
        return "\(base).mcpack"
    }

    private func uniqueDestination(for name: String) -> URL {
        var candidate = folder.appendingPathComponent(name)
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let base = URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent
            let ext = URL(fileURLWithPath: name).pathExtension
            candidate = folder.appendingPathComponent("\(base)-\(suffix).\(ext)")
            suffix += 1
        }
        return candidate
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(packs) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    enum ImportError: LocalizedError {
        case unsupported, missingFile
        var errorDescription: String? {
            switch self {
            case .unsupported: return "Chỉ hỗ trợ ZIP, MCPACK hoặc MCADDON."
            case .missingFile: return "Không tìm thấy tệp đã nhập."
            }
        }
    }
}

struct ContentView: View {
    @StateObject private var store = PackStore()
    @State private var showImporter = false
    @State private var selectedTab = 0
    @State private var shareURL: URL?
    @State private var shareError: String?

    var body: some View {
        ZStack {
            Color(red: 0.055, green: 0.075, blue: 0.10).ignoresSafeArea()
            VStack(spacing: 0) {
                header
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        hero
                        HStack {
                            Text("THƯ VIỆN CỦA BẠN")
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.58))
                            Spacer()
                            Text("\(store.packs.count) PACK")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.cyan)
                        }
                        if store.packs.isEmpty {
                            emptyState
                        } else {
                            ForEach(store.packs) { pack in
                                packRow(pack)
                            }
                        }
                        compatibilityNote
                    }
                    .padding(18)
                }
                bottomBar
            }
        }
        .preferredColorScheme(.dark)
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.zip, UTType(filenameExtension: "mcpack") ?? .data,
                                             UTType(filenameExtension: "mcaddon") ?? .data],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                urls.forEach { store.importArchive(from: $0) }
            case .failure(let error):
                store.message = error.localizedDescription
            }
        }
        .alert("Magic Loader", isPresented: Binding(
            get: { store.message != nil || shareError != nil },
            set: { if !$0 { store.message = nil; shareError = nil } }
        )) {
            Button("OK", role: .cancel) { store.message = nil; shareError = nil }
        } message: {
            Text(store.message ?? shareError ?? "")
        }
        .sheet(isPresented: Binding(
            get: { shareURL != nil },
            set: { if !$0 { shareURL = nil } }
        )) {
            if let url = shareURL {
                ShareSheetView(url: url)
                    .presentationDetents([.medium, .large])
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Color.cyan.opacity(0.18))
                Image(systemName: "cube.transparent.fill").font(.system(size: 22, weight: .bold)).foregroundStyle(.cyan)
            }.frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 1) {
                Text("MAGIC LOADER").font(.system(size: 18, weight: .black, design: .rounded)).foregroundStyle(.white)
                Text("iOS PORT · BUILD 0.1").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(.cyan)
            }
            Spacer()
            Image(systemName: "gearshape.fill").font(.system(size: 19)).foregroundStyle(.white.opacity(0.7))
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(Color.white.opacity(0.035))
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("YOUR GAME.\nYOUR RULES.")
                .font(.system(size: 29, weight: .black, design: .rounded))
                .foregroundStyle(.white)
            Text("Nhập và quản lý pack Minecraft từ một nơi.")
                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.68))
            Button { showImporter = true } label: {
                Label("NHẬP ZIP / MCPACK", systemImage: "square.and.arrow.down.fill")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(LinearGradient(colors: [.cyan, Color.blue], startPoint: .leading, endPoint: .trailing))
                    .foregroundStyle(.black).clipShape(RoundedRectangle(cornerRadius: 13))
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(LinearGradient(colors: [Color(red: 0.08, green: 0.22, blue: 0.29), Color(red: 0.08, green: 0.12, blue: 0.19)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "sparkles").font(.system(size: 70)).foregroundStyle(.cyan.opacity(0.10)).padding(18)
                }
        )
    }

    private func packRow(_ pack: ManagedPack) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 12).fill(Color.cyan.opacity(0.12))
                .frame(width: 44, height: 44)
                .overlay(Image(systemName: pack.kind.contains("Bedrock") ? "shippingbox.fill" : "cube.fill").foregroundStyle(.cyan))
            VStack(alignment: .leading, spacing: 4) {
                Text(pack.name).font(.system(size: 14, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                Text("\(pack.kind) · \(pack.detail)").font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: Binding(
                get: { store.packs.first(where: { $0.id == pack.id })?.enabled ?? false },
                set: { _ in store.toggle(pack) }
            )).labelsHidden().tint(.cyan).scaleEffect(0.82)
            Button {
                do { shareURL = try store.shareableURL(for: pack) }
                catch { shareError = error.localizedDescription }
            } label: {
                Image(systemName: "square.and.arrow.up").foregroundStyle(.cyan).padding(5)
            }
            Menu {
                Button("Xóa khỏi thư viện", role: .destructive) { store.remove(pack) }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(.white.opacity(0.65)).padding(5)
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 15))
    }

    private var emptyState: some View {
        VStack(spacing: 9) {
            Image(systemName: "tray").font(.system(size: 32)).foregroundStyle(.cyan.opacity(0.8))
            Text("Chưa có pack nào").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
            Text("Nhấn nút phía trên để chọn ZIP, MCPACK hoặc MCADDON.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 30)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 15))
    }

    private var compatibilityNote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("LƯU Ý TƯƠNG THÍCH", systemImage: "info.circle.fill")
                .font(.system(size: 11, weight: .bold)).foregroundStyle(.orange)
            Text("Công tắc hiện lưu trạng thái trong thư viện của app. Nó chưa bật/tắt pack trực tiếp trong Minecraft. ZIP Java/Iris/OptiFine không chạy trên Bedrock iOS; pack Bedrock cần manifest.json hợp lệ.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.58))
        }
        .padding(13).background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 13))
    }

    private var bottomBar: some View {
        HStack {
            tab("square.grid.2x2.fill", "PACK", active: true)
            Spacer()
            tab("slider.horizontal.3", "ĐỒ HỌA", active: false)
            Spacer()
            tab("gearshape", "CÀI ĐẶT", active: false)
        }
        .padding(.horizontal, 34).padding(.vertical, 13)
        .background(Color.black.opacity(0.28))
    }

    private func tab(_ icon: String, _ title: String, active: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold))
            Text(title).font(.system(size: 9, weight: .bold))
        }.foregroundStyle(active ? Color.cyan : Color.white.opacity(0.38))
    }
}


private struct ShareSheetView: View {
    let url: URL
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "arrow.up.doc.fill").font(.system(size: 30)).foregroundStyle(.cyan)
            Text("Chia sẻ pack sang Minecraft").font(.system(size: 17, weight: .bold))
            Text("Chọn Minecraft trong bảng chia sẻ iOS nếu ứng dụng xuất hiện. Nếu không thấy, iOS/Minecraft có thể không hỗ trợ nhập trực tiếp loại tệp này trên thiết bị.")
                .font(.system(size: 12)).multilineTextAlignment(.center).foregroundStyle(.secondary)
            ShareLink(item: url) {
                Label("MỞ BẢNG CHIA SẺ", systemImage: "square.and.arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .frame(maxWidth: .infinity).padding(14)
                    .background(Color.cyan, in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(.black)
            }
            .padding(.top, 4)
        }
        .padding(24)
    }
}
