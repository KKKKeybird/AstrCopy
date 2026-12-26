import SwiftUI
import UniformTypeIdentifiers

// File-URL data only. Never request the contents of a dropped file.
struct DropReceivers: ViewModifier {
    let session: Session
    let destination: Bool
    @State private var highlighted = false
    @State private var generation = UUID()

    func body(content: Content) -> some View {
        content
            .contentShape(.rect)
            .overlay {
                if highlighted && session.state == .draft {
                    RoundedRectangle(cornerRadius: 10).fill(.tint.opacity(0.1)).stroke(.tint, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [UTType.fileURL], isTargeted: $highlighted, perform: accept)
    }

    private func accept(_ providers: [NSItemProvider]) -> Bool {
        guard session.state == .draft, !providers.isEmpty else { return false }
        if destination, providers.count != 1 {
            session.notice = "请只拖入一个目标文件夹。"
            return false
        }
        let token = UUID()
        generation = token
        session.pendingDrop += 1
        Task { @MainActor in
            defer { session.pendingDrop -= 1 }
            var urls: [URL] = []
            for provider in providers {
                let data: Data? = await withCheckedContinuation { continuation in
                    provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                        continuation.resume(returning: data)
                    }
                }
                guard generation == token, session.state == .draft else { return }
                guard let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else {
                    session.notice = "无法识别拖放内容，请从 Finder 拖入本地或已挂载的文件。"
                    return
                }
                urls.append(url)
            }
            if destination { session.chooseTarget(urls) }
            else { session.append(urls) }
        }
        return true
    }
}
