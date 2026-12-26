import SwiftUI
import UniformTypeIdentifiers

/// Read only the file URLs offered by Finder. Keep a pending-drop count so
/// the Start action cannot race the asynchronous provider callbacks.
struct DropReceivers: ViewModifier {
    let session: Session
    let destination: Bool
    @State private var highlighted = false

    func body(content: Content) -> some View {
        content
            .contentShape(.rect)
            .overlay {
                if highlighted && session.state == .draft {
                    RoundedRectangle(cornerRadius: 10).fill(.tint.opacity(0.1)).stroke(.tint, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [UTType.fileURL], isTargeted: $highlighted) { providers in
                session.receive(providers, asTarget: destination)
            }
    }
}

extension Session {
    @discardableResult
    func receive(_ providers: [NSItemProvider], asTarget: Bool) -> Bool {
        guard state == .draft, !providers.isEmpty else { return false }
        if asTarget, providers.count != 1 {
            notice = "请只拖入一个目标文件夹。"
            return false
        }
        let token = UUID()
        if asTarget { lastTargetDrop = token }
        pendingDrop += 1
        Task { @MainActor in
            defer { pendingDrop -= 1 }
            var urls: [URL] = []
            for provider in providers {
                let data: Data? = await withCheckedContinuation { continuation in
                    provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                        continuation.resume(returning: data)
                    }
                }
                guard !asTarget || lastTargetDrop == token, state == .draft else { return }
                guard let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else {
                    notice = "无法识别拖放内容，请从 Finder 拖入本地或已挂载的文件。"
                    return
                }
                urls.append(url)
            }
            if asTarget { chooseTarget(urls) } else { append(urls) }
        }
        return true
    }
}
