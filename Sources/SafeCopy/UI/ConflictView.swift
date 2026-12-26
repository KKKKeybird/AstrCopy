import SwiftUI

struct ConflictView: View {
    @Bindable var session: Session
    let conflict: Conflict
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("目标已存在「\(conflict.name)」").font(.headline).lineLimit(1).truncationMode(.middle)
            if !conflict.folder {
                Text("来源  " + describe(conflict.source) + "     目标  " + describe(conflict.target)).font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Toggle("应用到本任务其余同类冲突", isOn: $session.applyToRest)
                Spacer()
                Button("跳过") { session.resolve(.skip) }
                if conflict.canMerge { Button("合并目录") { session.resolve(.merge) } }
                if conflict.canReplace {
                    Menu("覆盖") {
                        ForEach(Transfer.Collision.files.filter(\.replaces), id: \.self) { choice in
                            Button(choice.rawValue) { session.resolve(choice) }
                        }
                    }
                    .fixedSize()
                }
                Button("保留两份") { session.resolve(.keep) }.buttonStyle(.borderedProminent)
            }
            if conflict.canReplace {
                Text(session.keepPrevious ? "覆盖后会在同目录保留旧版。" : "已关闭旧版备份，覆盖后无法还原。").font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12).panelBackground()
    }
    private func describe(_ stamp: Fingerprint) -> String {
        Display.bytes(stamp.size) + " · "
            + Date(timeIntervalSince1970: Double(stamp.seconds)).formatted(date: .abbreviated, time: .shortened)
    }
}
