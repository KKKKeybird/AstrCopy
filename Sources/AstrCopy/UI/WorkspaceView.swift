import SwiftUI

struct WorkspaceView: View {
    @Bindable var board: Workspace
    var body: some View {
        let session = board.current
        VStack(spacing: 0) {
            if let waiting = board.active.first(where: { $0.conflict != nil && $0 !== session }) {
                Button("处理同名冲突") { board.current = waiting }.padding(.top, 10)
            }
            if session.state == .draft {
                Form {
                    Section {
                        SourceList(session: session)
                        DestinationRow(session: session, board: board)
                    }
                    OptionsView(session: session)
                }
                .formStyle(.grouped)
                .id(session.id)
            } else {
                VStack(spacing: 16) {
                    if session.state == .finished, let job = session.pinned {
                        HStack {
                            Text(session.title).font(.title3.bold()).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button("按原设置新建", systemImage: "doc.on.doc") { board.repeatTask(session) }
                            Button("重新扫描", systemImage: "arrow.clockwise") { board.duplicate(job) }
                        }
                    }
                    LocationView(session: session, board: board)
                    StatusView(session: session, storage: board.storage)
                }
                .padding(20).id(session.id)
            }
            if let notice = session.notice {
                Label(notice, systemImage: "info.circle").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    .padding(.horizontal, 20).padding(.vertical, 6)
            }
            SessionFooter(board: board, session: session).id(session.id)
                .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
