
import SwiftUI
import Combine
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
        let docs = FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        )[0]

        folder = docs.appendingPathComponent(
            "ImportedPacks",
            isDirectory: true
        )
        indexURL = docs.appendingPathComponent("packs-index.json")

        try? FileManager.default.createDirectory(
            at: folder,
            withIntermediateDirectories: true
        )

        if let data = try? Data(contentsOf: indexURL),
           let decoded = try? JSONDecoder().decode(
                [ManagedPack].self,
                from: data
           ) {
            packs = decoded
        }
    }

    func importArchive(from source: URL) {
        let granted = source.startAccessingSecurityScopedResource()
        defer {
            if granted {
                source.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let ext = source.pathExtension.lowercased()

            guard ["zip", "mcpack", "mcaddon"].contains(ext) else {
                throw ImportError.unsupported
            }

            let destination = uniqueDestination(
                for: source.lastPathComponent
            )

            try FileManager.default.copyItem(
                at: source,
                to: destination
            )

            let archive = try Archive(
                url: destination,
                accessMode: .read
            )

            let paths = archive.map { $0.path }
            let manifest = archive.first {
                $0.path.lowercased().hasSuffix("manifest.json")
            }

            var packName = source.deletingPathExtension().lastPathComponent
            var detail = "\(paths.count) mục trong tệp"

            if let entry = manifest {
                var data = Data()
                _ = try archive.extract(entry) {
                    data.append($0)
                }

                if let json = try JSONSerialization.jsonObject(
                    with: data
                ) as? [String: Any],
                   let header = json["header"] as? [String: Any],
                   let name = header["name"] as? String,
                   !name.isEmpty {
                    packName = name
                }

                detail = "Có manifest.json · \(paths.count) mục"
            }

            let lowerPaths = paths.map { $0.lowercased() }
            let looksBedrock = lowerPaths.contains {
                $0.hasSuffix("manifest.json")
            }

            let looksJava = lowerPaths.contains {
                $0.hasSuffix(".fsh") ||
                $0.hasSuffix(".vsh") ||
                $0.contains("shaders/")
            }

            let kind = looksBedrock
                ? "Bedrock pack"
                : (looksJava ? "Java shader/mod" : "ZIP chưa xác định")

            let pack = ManagedPack(
                name: packName,
                fileName: destination.lastPathComponent,
                kind: kind,
                detail: detail
            )

            packs.insert(pack, at: 0)
            message = "Đã nhập \(packName)"

        } catch {
            message = "Không nhập được tệp: \(error.localizedDescription)"
        }
    }

    func toggle(_ pack: ManagedPack) {
        guard let index = packs.firstIndex(
            where: { $0.id == pack.id }
        ) else { return }

        packs[index].enabled.toggle()
    }

    func remove(_ pack: ManagedPack) {
        guard let index = packs.firstIndex(
            where: { $0.id == pack.id }
        ) else { return }

        let file = folder.appendingPathComponent(
            packs[index].fileName
        )

        try? FileManager.default.removeItem(at: file)
        packs.remove(at: index)
    }

    func shareableURL(for pack: ManagedPack) throws -> URL {
        let source = folder.appendingPathComponent(pack.fileName)

        guard FileManager.default.fileExists(atPath: source.path) else {
            throw ImportError.missingFile
        }

        let ext = source.pathExtension.lowercased()

        guard pack.kind == "Bedrock pack", ext == "zip" else {
            return source
        }

        let base = source.deletingPathExtension().lastPathComponent
        let destination = folder.appendingPathComponent(
            "\(base).mcpack"
        )

        if !FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.copyItem(
                at: source,
                to: destination
            )
        }

        return destination
    }

    private func uniqueDestination(for name: String) -> URL {
        var candidate = folder.appendingPathComponent(name)
        var suffix = 2

        while FileManager.default.fileExists(atPath: candidate.path) {
            let base = URL(fileURLWithPath: name)
                .deletingPathExtension().lastPathComponent
            let ext = URL(fileURLWithPath: name).pathExtension

            candidate = folder.appendingPathComponent(
                "\(base)-\(suffix).\(ext)"
            )
            suffix += 1
        }

        return candidate
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(packs) else {
            return
        }

        try? data.write(to: indexURL, options: .atomic)
    }

    enum ImportError: LocalizedError {
        case unsupported
        case missingFile

        var errorDescription: String? {
            switch self {
            case .unsupported:
                return "Chỉ hỗ trợ ZIP, MCPACK hoặc MCADDON."
            case .missingFile:
                return "Không tìm thấy tệp đã nhập."
            }
        }
    }
}

struct ContentView: View {
    @StateObject private var store = PackStore()
    @State private var showImporter = false
    @State private var shareURL: URL?
    @State private var shareError: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color(red: 0.055, green: 0.075, blue: 0.10)
                    .ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        hero

                        HStack {
                            Text("THƯ VIỆN CỦA BẠN")
                                .font(.caption.bold())
                            Spacer()
                            Text("\(store.packs.count) PACK")
                                .foregroundStyle(.cyan)
                        }

                        if store.packs.isEmpty {
                            ContentUnavailableView(
                                "Chưa có pack nào",
                                systemImage: "shippingbox",
                                description: Text("Nhập ZIP, MCPACK hoặc MCADDON để bắt đầu.")
                            )
                        } else {
                            ForEach(store.packs) { pack in
                                packRow(pack)
                            }
                        }

                        compatibilityNote
                    }
                    .padding()
                }
            }
            .navigationTitle("MAGIC LOADER")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showImporter = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [
                .zip,
                UTType(filenameExtension: "mcpack") ?? .data,
                UTType(filenameExtension: "mcaddon") ?? .data
            ],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                urls.forEach { store.importArchive(from: $0) }
            case .failure(let error):
                store.message = error.localizedDescription
            }
        }
        .alert(
            "Magic Loader",
            isPresented: Binding(
                get: {
                    store.message != nil || shareError != nil
                },
                set: {
                    if !$0 {
                        store.message = nil
                        shareError = nil
                    }
                }
            )
        ) {
            Button("OK", role: .cancel) {
                store.message = nil
                shareError = nil
            }
        } message: {
            Text(store.message ?? shareError ?? "")
        }
        .sheet(item: Binding(
            get: {
                shareURL.map { ShareItem(url: $0) }
            },
            set: {
                shareURL = $0?.url
            }
        )) { item in
            ShareSheetView(url: item.url)
                .presentationDetents([.medium, .large])
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("YOUR GAME.\nYOUR RULES.")
                .font(.system(size: 29, weight: .black, design: .rounded))

            Text("Nhập và quản lý pack Minecraft từ một nơi.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.7))

            Button {
                showImporter = true
            } label: {
                Label("NHẬP ZIP / MCPACK", systemImage: "square.and.arrow.down.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(.cyan.gradient)
                    .foregroundStyle(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 13))
            }
        }
        .padding()
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.22, blue: 0.29),
                    Color(red: 0.08, green: 0.12, blue: 0.19)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 20)
        )
    }

    private func packRow(_ pack: ManagedPack) -> some View {
        HStack(spacing: 12) {
            Image(systemName: pack.kind.contains("Bedrock")
                  ? "shippingbox.fill" : "cube.fill")
                .foregroundStyle(.cyan)
                .font(.title2)

            VStack(alignment: .leading, spacing: 4) {
                Text(pack.name)
                    .font(.headline)
                    .lineLimit(1)

                Text("\(pack.kind) · \(pack.detail)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Toggle(
                "",
                isOn: Binding(
                    get: {
                        store.packs.first {
                            $0.id == pack.id
                        }?.enabled ?? false
                    },
                    set: { _ in store.toggle(pack) }
                )
            )
            .labelsHidden()
            .tint(.cyan)

            Button {
                do {
                    shareURL = try store.shareableURL(for: pack)
                } catch {
                    shareError = error.localizedDescription
                }
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .foregroundStyle(.cyan)
            }

            Button(role: .destructive) {
                store.remove(pack)
            } label: {
                Image(systemName: "trash")
            }
        }
        .padding()
        .background(
            Color.white.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 15)
        )
    }

    private var compatibilityNote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("LƯU Ý TƯƠNG THÍCH", systemImage: "info.circle.fill")
                .font(.caption.bold())
                .foregroundStyle(.orange)

            Text("Công tắc chỉ lưu trạng thái trong app, chưa bật/tắt pack trực tiếp trong Minecraft. Shader Java không chạy trên Bedrock iOS.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
    }
}

private struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ShareSheetView: View {
    let url: URL

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "arrow.up.doc.fill")
                .font(.largeTitle)
                .foregroundStyle(.cyan)

            Text("Chia sẻ pack sang Minecraft")
                .font(.headline)

            ShareLink(item: url) {
                Label("MỞ BẢNG CHIA SẺ", systemImage: "square.and.arrow.up")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(.cyan, in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(.black)
            }
        }
        .padding(24)
    }
}
