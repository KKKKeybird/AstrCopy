import SwiftUI

struct VerificationPicker: View {
    let title: String
    @Binding var selection: Verification

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(Verification.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
        }
        .help(selection.detail)
    }
}
